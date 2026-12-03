/// Chat transport contract, HTTP plumbing and error mapping shared by the
/// network transports. [NetworkTransport.postJson] is the only network POST
/// and always runs the privacy guard first. Request bodies and keys are never
/// logged.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'privacy_guard.dart';

typedef JsonMap = Map<String, Object?>;

/// Deep copy of decoded JSON (maps, lists, scalars).
Object? jsonClone(Object? v) => switch (v) {
  Map() => <String, Object?>{for (final e in v.entries) e.key.toString(): jsonClone(e.value)},
  List() => [for (final x in v) jsonClone(x)],
  _ => v,
};

class AiException implements Exception {
  const AiException(this.code, this.message);
  final String code;
  final String message;

  /// Text shown verbatim in the chat.
  String get userMessage => switch (code) {
    'api_key_missing' => 'Add your API key in Settings, or switch to on-device only.',
    'invalid_api_key' || 'unauthorized' || 'authentication_error' => 'The API key was rejected. Check it in Settings.',
    'quota_exhausted' ||
    'insufficient_quota' ||
    'rate_limited' ||
    'rate_limit_exceeded' => 'The AI service quota is used up for now. Try again later or switch to on-device only.',
    'refused' => 'The model declined this request. Try different wording.',
    'custom_endpoint_missing' => "Add the provider's API address in Settings.",
    'network' => 'No connection to the AI service. On-device editing still works.',
    'model_timeout' => 'The AI service did not answer in time. Try again.',
    'privacy_violation' => 'Blocked by the privacy guard: only text may leave the device.',
    'paid_model_not_allowed' => 'OpenRouter here uses free models only.',
    'empty_response' => 'The model returned an empty reply. Try again.',
    'invalid_response' => 'The AI service returned an unreadable response.',
    'model_unavailable' => 'That model is not available. Choose another one in Settings.',
    'upstream_unavailable' => 'The AI service is having problems right now. Try again later.',
    _ => message,
  };

  /// Errors raised before anything is sent because the service is not set up.
  static const setupCodes = {'api_key_missing', 'custom_endpoint_missing'};

  /// Errors after which the turn finishes on the device.
  static const retryableCodes = {'network', 'model_timeout', 'model_unavailable', 'empty_response', 'upstream_unavailable', 'rate_limited', 'invalid_response'};

  @override
  String toString() => 'AiException($code)';
}

/// Thrown when the user stops a turn.
class AiCancelled implements Exception {
  const AiCancelled();
}

/// Cooperative cancellation for one assistant turn.
class CancelToken {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
    _listeners.clear();
  }

  /// Registers [listener]; returns a function that removes it.
  void Function() onCancel(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void throwIfCancelled() {
    if (_cancelled) throw const AiCancelled();
  }
}

class ChatReply {
  const ChatReply(this.message, this.model);

  /// OpenAI-format assistant message (`content`, optional `tool_calls`).
  final JsonMap message;
  final String model;
}

/// One way of answering a round: a network model or the on-device planner.
abstract class ChatTransport {
  String get displayName;
  bool get isNetwork;

  /// [messages] and [tools] are OpenAI chat-completions shaped. Throws
  /// [AiException] or [AiCancelled].
  Future<ChatReply> complete(List<JsonMap> messages, List<JsonMap> tools, String model, {CancelToken? cancel});
}

class HttpResult {
  const HttpResult(this.status, this.body);
  final int status;
  final String body;
}

/// The single network seam (tests use a fake; no network in tests).
abstract class HttpPoster {
  /// Throws `AiException('network'|'model_timeout')` or [AiCancelled].
  Future<HttpResult> post(Uri url, {required Map<String, String> headers, required String body, required Duration timeout, CancelToken? cancel});
}

/// [HttpPoster] over `dart:io` [HttpClient]; a fresh client per request so a
/// cancel or timeout can force-close it.
class IoHttpPoster implements HttpPoster {
  IoHttpPoster({HttpClient Function()? clientFactory}) : _factory = clientFactory ?? HttpClient.new;
  final HttpClient Function() _factory;

  @override
  Future<HttpResult> post(Uri url, {required Map<String, String> headers, required String body, required Duration timeout, CancelToken? cancel}) async {
    cancel?.throwIfCancelled();
    final client = _factory()..connectionTimeout = timeout;
    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      client.close(force: true);
    });
    final remove = cancel?.onCancel(() => client.close(force: true));
    try {
      final req = await client.postUrl(url);
      req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      headers.forEach(req.headers.set);
      req.add(utf8.encode(body));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      if (timedOut) throw const AiException('model_timeout', 'The model did not answer in time.');
      return HttpResult(resp.statusCode, text);
    } on AiException {
      rethrow;
    } catch (e) {
      if (cancel?.isCancelled ?? false) throw const AiCancelled();
      if (timedOut) throw const AiException('model_timeout', 'The model did not answer in time.');
      throw AiException('network', 'Network error: ${e.runtimeType}');
    } finally {
      timer.cancel();
      remove?.call();
      client.close(force: true);
    }
  }
}

/// Base for network transports.
abstract class NetworkTransport implements ChatTransport {
  NetworkTransport(this.poster);
  final HttpPoster poster;

  @override
  bool get isNetwork => true;

  /// Guards, posts and decodes one JSON request.
  Future<JsonMap> postJson(
    String url,
    JsonMap body,
    Map<String, String> headers,
    Duration timeout, {
    CancelToken? cancel,
    bool typedBlocks = false,
    Set<Object>? opaque,
  }) async {
    try {
      PrivacyGuard.assertTextOnly(body, typedBlocks: typedBlocks, opaque: opaque);
    } on PrivacyViolation catch (e) {
      throw AiException('privacy_violation', e.message);
    }
    cancel?.throwIfCancelled();
    final resp = await poster.post(Uri.parse(url), headers: headers, body: jsonEncode(body), timeout: timeout, cancel: cancel);
    cancel?.throwIfCancelled();
    JsonMap? json;
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) json = decoded.cast<String, Object?>();
    } catch (_) {
      // Non-JSON error page.
    }
    if (resp.status < 200 || resp.status > 299) throw mapHttpError(resp.status, json, resp.body);
    return json ?? (throw const AiException('invalid_response', 'The AI service returned an unreadable response.'));
  }

  /// HTTP status + error JSON → [AiException].
  static AiException mapHttpError(int status, JsonMap? json, String raw) {
    final err = json?['error'];
    String? code;
    String? message;
    if (err is Map) {
      code = (err['code'] ?? err['type'])?.toString();
      message = err['message']?.toString();
    } else if (err is String) {
      message = err;
    }
    message ??= raw.length > 200 ? raw.substring(0, 200) : raw;
    if (message.length > 300) message = message.substring(0, 300);
    if (status == 429 && (code == 'insufficient_quota' || code == 'quota_exhausted')) return AiException('quota_exhausted', message);
    final byStatus = switch (status) {
      401 => 'invalid_api_key',
      402 => 'quota_exhausted',
      403 || 404 => 'model_unavailable',
      408 => 'model_timeout',
      413 => 'payload_too_large',
      429 => 'rate_limited',
      >= 500 => 'upstream_unavailable',
      _ => null,
    };
    if (byStatus != null) return AiException(byStatus, message);
    if (code != null && code.isNotEmpty && int.tryParse(code) == null) return AiException(code, message);
    return AiException('invalid_request', message);
  }
}
