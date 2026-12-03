/// AI services the user can connect with their own key, plus the on-device
/// planner. Only text about the clip is ever sent to any of them.
library;

/// Which assistant backend is selected in Settings.
enum AiMode { offline, openai, anthropic, gemini, openrouter, custom }

/// How a provider is called on the wire.
enum AiProtocol { none, openAiChat, anthropicMessages }

class AiModelInfo {
  const AiModelInfo(this.id, this.label);
  final String id;
  final String label;

  /// OpenRouter free model ids end with `:free` (or are `openrouter/free`).
  static bool looksFree(String model) => model.endsWith(':free') || model == 'openrouter/free';
}

class AiProviderInfo {
  const AiProviderInfo({
    required this.mode,
    required this.name,
    required this.tagline,
    required this.protocol,
    this.endpoint = '',
    this.keyPrefix = '',
    this.keyPage = '',
    this.defaultModel = '',
    this.suggestedModels = const [],
    this.freeOnly = false,
    this.needsKey = true,
    this.needsBaseUrl = false,
  });

  final AiMode mode;
  final String name;
  final String tagline;
  final AiProtocol protocol;
  final String endpoint;
  final String keyPrefix;

  /// Where the user creates a key (shown as text, no scheme).
  final String keyPage;
  final String defaultModel;
  final List<AiModelInfo> suggestedModels;
  final bool freeOnly;
  final bool needsKey;
  final bool needsBaseUrl;

  bool get isNetwork => protocol != AiProtocol.none;
}

abstract final class AiProviders {
  static const anthropicVersion = '2023-06-01';
  static const offlineModel = 'offline-planner';

  static const offline = AiProviderInfo(
    mode: AiMode.offline,
    name: 'On-device only',
    tagline: 'Works offline. Understands common edits.',
    protocol: AiProtocol.none,
    defaultModel: offlineModel,
    needsKey: false,
  );

  static const openai = AiProviderInfo(
    mode: AiMode.openai,
    name: 'OpenAI',
    tagline: 'ChatGPT models with your OpenAI API key.',
    protocol: AiProtocol.openAiChat,
    endpoint: 'https://api.openai.com/v1/chat/completions',
    keyPrefix: 'sk-',
    keyPage: 'platform.openai.com/api-keys',
    defaultModel: 'gpt-5-mini',
    suggestedModels: [AiModelInfo('gpt-5-mini', 'GPT-5 mini'), AiModelInfo('gpt-5', 'GPT-5'), AiModelInfo('gpt-4.1-mini', 'GPT-4.1 mini')],
  );

  static const anthropic = AiProviderInfo(
    mode: AiMode.anthropic,
    name: 'Anthropic',
    tagline: 'Claude models with your Anthropic API key.',
    protocol: AiProtocol.anthropicMessages,
    endpoint: 'https://api.anthropic.com/v1/messages',
    keyPrefix: 'sk-ant-',
    keyPage: 'console.anthropic.com/settings/keys',
    defaultModel: 'claude-opus-5-5',
    suggestedModels: [
      AiModelInfo('claude-opus-5-5', 'Claude Opus 5.5'),
      AiModelInfo('claude-sonnet-5-5', 'Claude Sonnet 5.5'),
      AiModelInfo('claude-haiku-5-5', 'Claude Haiku 5.5'),
    ],
  );

  static const gemini = AiProviderInfo(
    mode: AiMode.gemini,
    name: 'Google Gemini',
    tagline: 'Gemini models with your Google AI Studio key.',
    protocol: AiProtocol.openAiChat,
    endpoint: 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    keyPrefix: 'AIza',
    keyPage: 'aistudio.google.com/apikey',
    defaultModel: 'gemini-2.5-flash',
    suggestedModels: [AiModelInfo('gemini-2.5-flash', 'Gemini 2.5 Flash'), AiModelInfo('gemini-2.5-pro', 'Gemini 2.5 Pro')],
  );

  static const openrouter = AiProviderInfo(
    mode: AiMode.openrouter,
    name: 'OpenRouter',
    tagline: 'Free models from many labs with one key.',
    protocol: AiProtocol.openAiChat,
    endpoint: 'https://openrouter.ai/api/v1/chat/completions',
    keyPrefix: 'sk-or-',
    keyPage: 'openrouter.ai/keys',
    defaultModel: 'deepseek/deepseek-chat-v3.1:free',
    suggestedModels: [
      AiModelInfo('deepseek/deepseek-chat-v3.1:free', 'DeepSeek V3.1 (free)'),
      AiModelInfo('meta-llama/llama-3.3-70b-instruct:free', 'Llama 3.3 70B (free)'),
      AiModelInfo('qwen/qwen3-coder:free', 'Qwen3 Coder (free)'),
      AiModelInfo('openrouter/free', 'Any free model'),
    ],
    freeOnly: true,
  );

  static const custom = AiProviderInfo(
    mode: AiMode.custom,
    name: 'Other provider',
    tagline: 'Any OpenAI-compatible API: Groq, Mistral, DeepSeek, Ollama and more.',
    protocol: AiProtocol.openAiChat,
    needsBaseUrl: true,
  );

  /// Display order in Settings: the services most people hold a key for come first.
  static const all = [openai, anthropic, gemini, openrouter, custom, offline];

  static AiProviderInfo forMode(AiMode mode) => all.firstWhere((p) => p.mode == mode);

  /// Guesses the provider from a pasted key's prefix; null when it cannot tell.
  static AiMode? detect(String? key) {
    final k = key?.trim() ?? '';
    if (k.startsWith('sk-ant-')) return AiMode.anthropic;
    if (k.startsWith('sk-or-')) return AiMode.openrouter;
    if (k.startsWith('AIza')) return AiMode.gemini;
    if (k.startsWith('sk-')) return AiMode.openai;
    return null;
  }

  /// A model id is allowed for [p]: non-empty, ≤ 120 chars, no whitespace,
  /// and free-only for OpenRouter.
  static bool allows(AiProviderInfo p, String? model) {
    if (model == null || model.isEmpty || model.length > 120) return false;
    if (RegExp(r'\s').hasMatch(model)) return false;
    return !p.freeOnly || AiModelInfo.looksFree(model);
  }

  /// Normalises a custom base URL to its chat-completions endpoint
  /// (`https://api.groq.com/openai/v1` → `.../chat/completions`). Null when
  /// it is not https (plain http is allowed only to this machine/emulator host).
  static String? chatEndpoint(String? baseUrl) {
    var u = baseUrl?.trim() ?? '';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.isEmpty) return null;
    final uri = Uri.tryParse(u);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && !(scheme == 'http' && isLocalHost(uri.host))) return null;
    return u.toLowerCase().endsWith('/chat/completions') ? u : '$u/chat/completions';
  }

  /// Plain http is allowed only to this machine or the Android emulator host.
  static bool isLocalHost(String host) => const {'localhost', '127.0.0.1', '10.0.2.2', '[::1]', '::1'}.contains(host.toLowerCase());
}
