/// One place the UI builds the assistant from: settings + secret store →
/// transport for the chosen service, model label, key management and a
/// connection test.
library;

import 'assistant_service.dart';
import 'direct_transports.dart';
import 'editor_host.dart';
import 'offline_planner.dart';
import 'providers.dart';
import 'secret_store.dart';
import 'transport.dart';
import '../settings/app_settings.dart';

class AiConnectionResult {
  const AiConnectionResult(this.ok, this.message);
  final bool ok;
  final String message;
}

class AiServices {
  AiServices({required this.secrets, HttpPoster? poster}) : poster = poster ?? IoHttpPoster();

  final SecretStore secrets;
  final HttpPoster poster;

  AiProviderInfo providerFor(AppSettings s) => AiProviders.forMode(s.aiEffectiveMode);

  String modelFor(AppSettings s) => s.aiModelFor(s.aiEffectiveMode);

  /// `"{model} · {provider}"`, or "On-device only".
  String modelLabel(AppSettings s) {
    final p = providerFor(s);
    return p.mode == AiMode.offline ? p.name : '${modelFor(s)} · ${p.name}';
  }

  /// Transport for the effective mode. Keys are read from the store on each request.
  ChatTransport transportFor(AppSettings s) {
    final mode = s.aiEffectiveMode;
    final p = AiProviders.forMode(mode);
    Future<String?> key() => readKey(mode);
    return switch (mode) {
      AiMode.offline => OfflinePlanner(),
      AiMode.anthropic => AnthropicTransport(poster, apiKey: key),
      AiMode.custom => OpenAiCompatibleTransport(
        poster,
        providerName: _customName(s.aiCustomBaseUrl),
        endpoint: AiProviders.chatEndpoint(s.aiCustomBaseUrl),
        apiKey: key,
        // Local servers (Ollama, LM Studio) usually need no key.
        keyRequired: !_isLocal(s.aiCustomBaseUrl),
      ),
      _ => OpenAiCompatibleTransport(
        poster,
        providerName: p.name,
        endpoint: p.endpoint,
        apiKey: key,
        freeOnly: p.freeOnly,
        extraHeaders: mode == AiMode.openrouter ? const {'X-Title': 'Reelsmith'} : const {},
      ),
    };
  }

  static bool _isLocal(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri != null && AiProviders.isLocalHost(uri.host);
  }

  static String _customName(String baseUrl) {
    final host = Uri.tryParse(baseUrl.trim())?.host ?? '';
    return host.isEmpty ? AiProviders.custom.name : host;
  }

  /// A new assistant bound to [host]; reads the settings at every turn.
  AssistantService createAssistant(AiEditorHost host, AppSettings Function() settings) =>
      AssistantService(host: host, transport: () => transportFor(settings()), model: () => modelFor(settings()));

  // Keys --------------------------------------------------------------------

  Future<String?> readKey(AiMode mode) async {
    final k = await secrets.read(SecretStore.apiKeyName(mode));
    return k == null || k.trim().isEmpty ? null : k.trim();
  }

  Future<bool> hasKey(AiMode mode) async => await readKey(mode) != null;

  /// Stores a trimmed key; false for an empty key or a storage failure.
  Future<bool> saveKey(AiMode mode, String key) async {
    final k = key.trim();
    if (k.isEmpty || mode == AiMode.offline || RegExp(r'\s').hasMatch(k)) return false;
    return secrets.write(SecretStore.apiKeyName(mode), k);
  }

  Future<bool> removeKey(AiMode mode) => secrets.delete(SecretStore.apiKeyName(mode));

  /// True when the effective service can be used right now (key/base URL present).
  Future<bool> isReady(AppSettings s) async {
    final p = providerFor(s);
    if (p.mode == AiMode.offline) return true;
    if (p.needsBaseUrl && AiProviders.chatEndpoint(s.aiCustomBaseUrl) == null) return false;
    if (p.mode == AiMode.custom && _isLocal(s.aiCustomBaseUrl)) return true;
    return hasKey(p.mode);
  }

  /// One tiny round without tools.
  Future<AiConnectionResult> testConnection(AppSettings s, {CancelToken? cancel}) async {
    final p = providerFor(s);
    if (p.mode == AiMode.offline) return const AiConnectionResult(true, 'The on-device assistant is always available. Nothing is sent.');
    try {
      final reply = await transportFor(s).complete(
        const [
          {'role': 'system', 'content': 'Connection test from a video editor. Reply with the single word OK.'},
          {'role': 'user', 'content': 'Reply with OK.'},
        ],
        const [],
        modelFor(s),
        cancel: cancel,
      );
      return AiConnectionResult(true, 'Connected to ${p.name} (${reply.model}).');
    } on AiException catch (e) {
      return AiConnectionResult(false, e.userMessage);
    } on AiCancelled {
      return const AiConnectionResult(false, 'Cancelled.');
    } catch (_) {
      return const AiConnectionResult(false, 'The connection test failed.');
    }
  }
}
