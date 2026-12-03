/// Network transports called with the user's own key: any OpenAI-compatible
/// chat-completions API (OpenAI, Gemini, OpenRouter, custom) and Claude via
/// the native Anthropic Messages API. Text only, through
/// [NetworkTransport.postJson].
library;

import 'dart:convert';

import 'providers.dart';
import 'transport.dart';

typedef KeyReader = Future<String?> Function();

bool _isBlank(Object? v) => v == null || v.toString().trim().isEmpty;

bool _hasToolCalls(JsonMap msg) => msg['tool_calls'] is List && (msg['tool_calls'] as List).isNotEmpty;

class OpenAiCompatibleTransport extends NetworkTransport {
  OpenAiCompatibleTransport(
    super.poster, {
    required this.providerName,
    required this.endpoint,
    required this.apiKey,
    this.keyRequired = true,
    this.freeOnly = false,
    this.extraHeaders = const {},
    this.timeout = const Duration(seconds: 90),
  });

  final String providerName;
  final String? endpoint;
  final KeyReader apiKey;
  final bool keyRequired;
  final bool freeOnly;
  final Map<String, String> extraHeaders;
  final Duration timeout;

  @override
  String get displayName => providerName;

  @override
  Future<ChatReply> complete(List<JsonMap> messages, List<JsonMap> tools, String model, {CancelToken? cancel}) async {
    final url = endpoint;
    if (url == null || url.trim().isEmpty) throw AiException('custom_endpoint_missing', 'No API address is set for $providerName.');
    if (model.trim().isEmpty) throw const AiException('invalid_request', 'Choose a model in Settings.');
    if (freeOnly && !AiModelInfo.looksFree(model)) throw AiException('paid_model_not_allowed', "'$model' is not a free model.");
    final key = await apiKey();
    if (keyRequired && _isBlank(key)) throw AiException('api_key_missing', 'No $providerName API key is set.');

    // No temperature: reasoning models (GPT-5 family) accept only the default.
    final body = <String, Object?>{'model': model, 'messages': jsonClone(messages)};
    if (tools.isNotEmpty) {
      body['tools'] = jsonClone(tools);
      body['tool_choice'] = 'auto';
    }
    final headers = <String, String>{...extraHeaders, if (!_isBlank(key)) 'Authorization': 'Bearer ${key!.trim()}'};
    final json = await postJson(url, body, headers, timeout, cancel: cancel);
    final choices = json['choices'];
    final first = choices is List && choices.isNotEmpty ? choices.first : null;
    final msg = first is Map && first['message'] is Map ? (first['message'] as Map).cast<String, Object?>() : null;
    if (msg == null || (_isBlank(msg['content']) && !_hasToolCalls(msg))) throw const AiException('empty_response', 'The model returned an empty reply.');
    final used = _isBlank(json['model']) ? model : json['model'].toString();
    return ChatReply(msg, used);
  }
}

/// Claude through the Anthropic Messages API. Converts the OpenAI-format
/// history (system, user, assistant tool_calls, tool results) to content
/// blocks and back. Thinking blocks returned by the API are kept in memory
/// and sent back unchanged with their turn; the privacy guard skips only
/// those exact block objects (by identity).
class AnthropicTransport extends NetworkTransport {
  AnthropicTransport(super.poster, {required this.apiKey, this.timeout = const Duration(seconds: 120)});

  static const maxTokens = 16000;
  final KeyReader apiKey;
  final Duration timeout;

  /// Raw assistant content of earlier replies, keyed by turn.
  final _raw = <String, List<Object?>>{};

  @override
  String get displayName => 'Claude via Anthropic';

  static String safeId(Object? id) {
    final s = id?.toString() ?? '';
    return s.isEmpty ? 'call' : s.replaceAll(RegExp('[^a-zA-Z0-9_-]'), '_');
  }

  /// Models that take the server-side refusal fallback.
  static bool supportsFallbacks(String model) =>
      model == 'claude-opus-5-5' || model == 'claude-sonnet-5-5' || model == 'claude-opus-5' || model.startsWith('claude-fable-5');

  @override
  Future<ChatReply> complete(List<JsonMap> messages, List<JsonMap> tools, String model, {CancelToken? cancel}) async {
    final key = await apiKey();
    if (_isBlank(key)) throw const AiException('api_key_missing', 'No Anthropic API key is set.');
    final opaque = Set<Object>.identity();
    final (system, converted) = convert(messages, opaque);
    final body = <String, Object?>{'model': model, 'max_tokens': maxTokens, 'messages': converted};
    if (system.isNotEmpty) body['system'] = system;
    if (tools.isNotEmpty) body['tools'] = convertTools(tools);
    final headers = <String, String>{'x-api-key': key!.trim(), 'anthropic-version': AiProviders.anthropicVersion};
    if (supportsFallbacks(model)) {
      body['fallbacks'] = 'default';
      headers['anthropic-beta'] = 'server-side-fallback-2026-07-01';
    }
    final json = await postJson(AiProviders.anthropic.endpoint, body, headers, timeout, cancel: cancel, typedBlocks: true, opaque: opaque);
    if (json['stop_reason'] == 'refusal') throw const AiException('refused', 'The model declined this request.');
    final content = json['content'];
    if (content is! List) throw const AiException('invalid_response', 'The reply has no content.');
    final msg = toOpenAiMessage(content);
    if (_isBlank(msg['content']) && !_hasToolCalls(msg)) throw const AiException('empty_response', 'The model returned an empty reply.');
    _remember(msg, content);
    final used = _isBlank(json['model']) ? model : json['model'].toString();
    return ChatReply(msg, used);
  }

  static String? _turnKey(JsonMap assistant) {
    final calls = assistant['tool_calls'];
    if (calls is List && calls.isNotEmpty) return 'tool:${safeId((calls.first as Map?)?['id'])}';
    final text = assistant['content']?.toString().trim() ?? '';
    return text.isEmpty ? null : 'text:$text';
  }

  void _remember(JsonMap msg, List<Object?> content) {
    final hasThinking = content.any((b) => b is Map && (b['type'] == 'thinking' || b['type'] == 'redacted_thinking'));
    if (!hasThinking) return;
    final k = _turnKey(msg);
    if (k == null) return;
    _raw[k] = jsonClone(content) as List<Object?>;
    if (_raw.length > 64) _raw.remove(_raw.keys.first);
  }

  /// Messages API response blocks → one OpenAI-format assistant message.
  static JsonMap toOpenAiMessage(List<Object?> content) {
    final text = content.whereType<Map>().where((b) => b['type'] == 'text').map((b) => b['text']?.toString() ?? '').join('\n').trim();
    final calls = [
      for (final b in content.whereType<Map>().where((b) => b['type'] == 'tool_use'))
        <String, Object?>{
          'id': b['id']?.toString(),
          'type': 'function',
          'function': {'name': b['name']?.toString(), 'arguments': jsonEncode(b['input'] ?? const <String, Object?>{})},
        },
    ];
    return {'role': 'assistant', 'content': text, if (calls.isNotEmpty) 'tool_calls': calls};
  }

  /// OpenAI tool definitions → Messages API tools.
  static List<JsonMap> convertTools(List<JsonMap> tools) => [
    for (final t in tools)
      if (t['function'] is Map)
        {
          'name': (t['function'] as Map)['name']?.toString(),
          'description': (t['function'] as Map)['description']?.toString() ?? '',
          'input_schema': jsonClone((t['function'] as Map)['parameters']) ?? {'type': 'object'},
        },
  ];

  /// OpenAI-format conversation → (system text, Messages API messages).
  /// Consecutive tool results become one user message.
  (String, List<JsonMap>) convert(List<JsonMap> messages, Set<Object> opaque) {
    final system = <String>[];
    final result = <JsonMap>[];
    List<JsonMap>? pending;

    void flush() {
      if (pending == null) return;
      result.add({'role': 'user', 'content': pending});
      pending = null;
    }

    for (final m in messages) {
      final role = m['role']?.toString();
      final text = m['content']?.toString() ?? '';
      switch (role) {
        case 'system':
          system.add(text);
        case 'tool':
          (pending ??= []).add({'type': 'tool_result', 'tool_use_id': safeId(m['tool_call_id']), 'content': text});
        case 'assistant':
          flush();
          result.add({'role': 'assistant', 'content': _assistantBlocks(m, opaque)});
        default:
          flush();
          result.add({'role': 'user', 'content': text.isEmpty ? '(empty)' : text});
      }
    }
    flush();
    return (system.join('\n\n'), result);
  }

  List<Object?> _assistantBlocks(JsonMap m, Set<Object> opaque) {
    final k = _turnKey(m);
    final raw = k == null ? null : _raw[k];
    if (raw != null) {
      final copy = jsonClone(raw) as List<Object?>;
      for (final b in copy) {
        if (b is Map && (b['type'] == 'thinking' || b['type'] == 'redacted_thinking')) opaque.add(b);
      }
      return copy;
    }
    final blocks = <Object?>[];
    final text = m['content']?.toString() ?? '';
    if (text.trim().isNotEmpty) blocks.add({'type': 'text', 'text': text});
    final calls = m['tool_calls'];
    if (calls is List) {
      for (final c in calls.whereType<Map>()) {
        final fn = c['function'] is Map ? c['function'] as Map : const {};
        Object? input;
        try {
          final args = fn['arguments'];
          input = args is Map ? args : jsonDecode(args?.toString() ?? '{}');
        } catch (_) {
          input = null;
        }
        blocks.add({'type': 'tool_use', 'id': safeId(c['id']), 'name': fn['name']?.toString(), 'input': input is Map ? input : <String, Object?>{}});
      }
    }
    if (blocks.isEmpty) blocks.add({'type': 'text', 'text': 'Done.'});
    return blocks;
  }
}
