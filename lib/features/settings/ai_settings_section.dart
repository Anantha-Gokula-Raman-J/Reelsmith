import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../core/ai/ai.dart';
import '../../ui/widgets.dart';
import '../assistant/ai_context_view.dart' show aiPrivacyNote;

/// Settings → "AI assistant": provider radio cards, the selected provider's
/// key (secure storage; never shown again), model, base URL (Other provider),
/// "Never use online AI" and a connection test.
class AiSettingsSection extends StatefulWidget {
  const AiSettingsSection({super.key});

  @override
  State<AiSettingsSection> createState() => _AiSettingsSectionState();
}

class _AiSettingsSectionState extends State<AiSettingsSection> {
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _url = TextEditingController();
  final _cardKey = GlobalKey();
  final _hasKey = <AiMode, bool>{};
  AiMode? _detected;
  String? _keyMessage;
  bool _keyError = false;
  String? _modelError;
  String? _urlError;
  bool _testing = false;
  AiConnectionResult? _test;
  CancelToken? _testCancel;
  AiMode? _shownMode;

  @override
  void initState() {
    super.initState();
    _refreshKeys();
    final c = AppScope.read(context);
    _url.text = c.settings.aiCustomBaseUrl;
    if (c.takeAiSettingsReveal()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _cardKey.currentContext;
        if (ctx != null && ctx.mounted) Scrollable.ensureVisible(ctx, duration: Motion.of(ctx, Motion.medium), curve: Motion.ease);
      });
    }
  }

  @override
  void dispose() {
    _testCancel?.cancel();
    _key.dispose();
    _model.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _refreshKeys() async {
    final ai = AppScope.ai(context);
    for (final p in AiProviders.all) {
      if (!p.needsKey) continue;
      final has = await ai.hasKey(p.mode);
      if (!mounted) return;
      setState(() => _hasKey[p.mode] = has);
    }
  }

  void _select(AiMode mode) {
    final c = AppScope.read(context);
    if (c.settings.aiMode == mode) return;
    c.updateSettings(c.settings.copyWith(aiMode: mode));
    setState(() {
      _key.clear();
      _detected = null;
      _keyMessage = null;
      _modelError = null;
      _test = null;
    });
  }

  void _onKeyChanged(String v, AiMode mode) {
    final d = AiProviders.detect(v);
    final other = d != null && d != mode ? d : null;
    if (other != _detected || _keyMessage != null) {
      setState(() {
        _detected = other;
        _keyMessage = null;
      });
    }
  }

  Future<void> _saveKey(AiMode mode) async {
    final ai = AppScope.ai(context);
    final ok = await ai.saveKey(mode, _key.text);
    if (!mounted) return;
    setState(() {
      _keyError = !ok;
      _keyMessage = ok ? 'Key saved in secure storage.' : 'Could not save that key. Paste the whole key without spaces.';
      if (ok) {
        _key.clear();
        _detected = null;
        _hasKey[mode] = true;
        _test = null;
      }
    });
  }

  /// The pasted key looks like another provider's: switch there and save it.
  Future<void> _useDetected() async {
    final d = _detected;
    if (d == null) return;
    final c = AppScope.read(context);
    final text = _key.text;
    c.updateSettings(c.settings.copyWith(aiMode: d));
    _key.text = text;
    await _saveKey(d);
  }

  Future<void> _removeKey(AiMode mode) async {
    final ok = await AppScope.ai(context).removeKey(mode);
    if (!mounted) return;
    setState(() {
      _keyError = !ok;
      _keyMessage = ok ? 'Key removed.' : 'Could not remove the key.';
      if (ok) _hasKey[mode] = false;
      _test = null;
    });
  }

  void _useModel(AiProviderInfo p, String id) {
    final c = AppScope.read(context);
    final m = id.trim();
    if (!AiProviders.allows(p, m)) {
      setState(() => _modelError = p.freeOnly ? 'Use a free model ID (ending in ":free").' : 'Enter a model ID without spaces (up to 120 characters).');
      return;
    }
    c.updateSettings(c.settings.withAiModel(p.mode, m));
    setState(() {
      _modelError = null;
      _model.text = m;
      _test = null;
    });
  }

  void _saveUrl() {
    final c = AppScope.read(context);
    final u = _url.text.trim();
    if (u.isNotEmpty && AiProviders.chatEndpoint(u) == null) {
      setState(() => _urlError = 'Use an https:// address (http only for this computer).');
      return;
    }
    c.updateSettings(c.settings.copyWith(aiCustomBaseUrl: u));
    setState(() {
      _urlError = null;
      _test = null;
    });
  }

  Future<void> _runTest() async {
    final c = AppScope.read(context);
    final ai = AppScope.ai(context);
    final cancel = _testCancel = CancelToken();
    setState(() {
      _testing = true;
      _test = null;
    });
    final r = await ai.testConnection(c.settings, cancel: cancel);
    if (!mounted || cancel != _testCancel) return;
    setState(() {
      _testing = false;
      _test = r;
      _testCancel = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final ai = AppScope.ai(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final s = c.settings;
    final mode = s.aiMode;
    final p = AiProviders.forMode(mode);
    if (_shownMode != mode) {
      _shownMode = mode;
      _model.text = s.aiModelFor(mode);
      _modelError = null;
    }
    final muted = t.textTheme.bodySmall?.copyWith(color: k.textSecondary);
    final compact = isCompact(context);
    // A field with its button: side by side on desktop, stacked on phones.
    Widget withAction(Widget field, Widget action, {bool center = false}) => compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field,
              const SizedBox(height: Space.s2),
              Align(alignment: Alignment.centerLeft, child: action),
            ],
          )
        : Row(
            crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              Expanded(child: field),
              const SizedBox(width: Space.s2),
              action,
            ],
          );
    final hasKey = _hasKey[mode] ?? false;

    final detail = <Widget>[];
    if (mode == AiMode.offline) {
      detail.add(
        Text(
          'Understands common edits: trim, speed, rotate, flip, crop to 9:16 or square, resolution, frame rate, mute, volume, '
          'and exports (video, GIF, snapshot, audio). Nothing goes online.',
          style: muted,
        ),
      );
    } else {
      detail.addAll([
        Text(p.name, style: t.textTheme.titleSmall),
        const SizedBox(height: Space.s1),
        Text(switch (mode) {
          AiMode.openrouter => 'Create a free key at ${p.keyPage}. Only free models are used.',
          AiMode.custom =>
            'Any service with an OpenAI-compatible chat API. Enter its base address (it usually ends in /v1), a key if it needs one, and a model ID.',
          _ => 'Create a key at ${p.keyPage}. Requests are billed to your ${p.name} account.',
        }, style: muted),
        const SizedBox(height: Space.s4),
        if (p.needsBaseUrl) ...[
          Field(
            label: 'API address',
            child: withAction(
              TextField(
                key: const ValueKey('aiBaseUrl'),
                controller: _url,
                autocorrect: false,
                enableSuggestions: false,
                style: t.textTheme.bodyMedium,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(hintText: 'https://api.example.com/v1', errorText: _urlError),
                onSubmitted: (_) => _saveUrl(),
              ),
              OutlinedButton(key: const ValueKey('aiSaveUrl'), onPressed: _saveUrl, child: const Text('Save address')),
            ),
          ),
          const SizedBox(height: Space.s4),
        ],
        Field(
          label: mode == AiMode.custom ? 'API key (if the service needs one)' : 'API key',
          child: TextField(
            key: const ValueKey('aiKeyField'),
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            style: t.textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: hasKey ? 'Paste a new key to replace the saved one' : (p.keyPrefix.isEmpty ? 'Paste your key' : '${p.keyPrefix}…'),
            ),
            onChanged: (v) => _onKeyChanged(v, mode),
            onSubmitted: (_) => _saveKey(mode),
          ),
        ),
        if (_detected != null) ...[
          const SizedBox(height: Space.s2),
          Container(
            key: const ValueKey('aiDetectBox'),
            padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s2, Space.s2),
            decoration: BoxDecoration(color: k.accentTint, borderRadius: Radii.elementAll),
            child: withAction(
              Text('This looks like a ${AiProviders.forMode(_detected!).name} key.', style: t.textTheme.bodySmall?.copyWith(color: k.textPrimary)),
              TextButton(
                key: const ValueKey('aiUseDetected'),
                onPressed: _useDetected,
                style: TextButton.styleFrom(foregroundColor: k.textAccent),
                child: Text('Use it for ${AiProviders.forMode(_detected!).name}'),
              ),
              center: true,
            ),
          ),
        ],
        const SizedBox(height: Space.s3),
        Wrap(
          spacing: Space.s2,
          runSpacing: Space.s2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Tonal accent: Settings has no filled primary (hierarchy rule).
            FilledButton.tonal(
              key: const ValueKey('aiSaveKey'),
              onPressed: () => _saveKey(mode),
              style: FilledButton.styleFrom(backgroundColor: k.accentTint, foregroundColor: k.textAccent),
              child: const Text('Save key'),
            ),
            if (hasKey) OutlinedButton(key: const ValueKey('aiRemoveKey'), onPressed: () => _removeKey(mode), child: const Text('Remove key')),
          ],
        ),
        const SizedBox(height: Space.s2),
        Row(
          children: [
            if (hasKey) ...[
              const StatusChip(key: ValueKey('aiKeySaved'), label: 'Key saved', tone: Tone.success, icon: Icons.check_rounded),
              const SizedBox(width: Space.s2),
            ],
            Expanded(
              child: Text(
                _keyMessage ?? (hasKey ? 'Stored in this device\'s secure storage. It is never shown again.' : 'No key saved yet.'),
                key: const ValueKey('aiKeyState'),
                style: t.textTheme.bodySmall?.copyWith(color: _keyError ? k.textError : k.textSecondary),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.s5),
        Text('Model', style: t.textTheme.titleSmall),
        const SizedBox(height: Space.s2),
        if (p.suggestedModels.isNotEmpty) ...[
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final m in p.suggestedModels)
                ChoiceChip(key: ValueKey('aiModel:${m.id}'), label: Text(m.label), selected: s.aiModelFor(mode) == m.id, onSelected: (_) => _useModel(p, m.id)),
            ],
          ),
          const SizedBox(height: Space.s3),
        ],
        withAction(
          TextField(
            key: const ValueKey('aiModelField'),
            controller: _model,
            autocorrect: false,
            enableSuggestions: false,
            style: t.textTheme.bodyMedium,
            decoration: InputDecoration(hintText: 'Model ID', errorText: _modelError),
            onSubmitted: (v) => _useModel(p, v),
          ),
          OutlinedButton(key: const ValueKey('aiUseModel'), onPressed: () => _useModel(p, _model.text), child: const Text('Use model')),
        ),
        const SizedBox(height: Space.s1),
        Text(p.freeOnly ? 'Pick one above or type any free model ID.' : 'Pick one above or type any model ID your account can use.', style: muted),
      ]);
    }

    detail.addAll([
      const SizedBox(height: Space.s4),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const ValueKey('aiTest'),
          onPressed: _testing ? null : _runTest,
          icon: _testing
              ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: k.accent))
              : const Icon(Icons.wifi_tethering_rounded, size: 18),
          label: Text(_testing ? 'Testing…' : 'Test connection'),
        ),
      ),
      if (_test != null) ...[
        const SizedBox(height: Space.s2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_test!.ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 18, color: _test!.ok ? k.textSuccess : k.textError),
            const SizedBox(width: Space.s2),
            Expanded(
              child: Text(
                _test!.message,
                key: const ValueKey('aiTestResult'),
                style: t.textTheme.bodySmall?.copyWith(color: _test!.ok ? k.textSuccess : k.textError),
              ),
            ),
          ],
        ),
      ],
    ]);

    return SectionCard(
      key: _cardKey,
      title: 'AI assistant',
      icon: Icons.auto_awesome_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Choose who answers your requests in the editor. Bring your own key, or keep everything on this device.', style: muted),
          const SizedBox(height: Space.s3),
          for (final info in AiProviders.all)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: _ProviderCard(
                info: info,
                selected: info.mode == mode,
                keySaved: info.needsKey && (_hasKey[info.mode] ?? false),
                onTap: () => _select(info.mode),
              ),
            ),
          if (s.aiLocalOnly && mode != AiMode.offline)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: Text('Online AI is turned off below, so the on-device assistant answers.', style: t.textTheme.bodySmall?.copyWith(color: k.textWarning)),
            ),
          const SizedBox(height: Space.s2),
          Container(
            padding: const EdgeInsets.all(Space.s4),
            decoration: BoxDecoration(
              color: k.muted,
              borderRadius: Radii.containerAll,
              border: Border.all(color: k.border),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: detail),
          ),
          const SizedBox(height: Space.s3),
          SwitchListTile(
            key: const ValueKey('aiLocalOnly'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Never use online AI'),
            subtitle: const Text('Turns off every network request. The on-device assistant handles all requests.'),
            value: s.aiLocalOnly,
            onChanged: (v) {
              c.updateSettings(s.copyWith(aiLocalOnly: v));
              setState(() => _test = null);
            },
          ),
          const SizedBox(height: Space.s1),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, size: 16, color: k.textSuccess),
              const SizedBox(width: Space.s2),
              Expanded(
                child: Text(aiPrivacyNote, style: t.textTheme.bodySmall?.copyWith(color: k.textPrimary)),
              ),
            ],
          ),
          // Keep the effective label visible so the choice is unambiguous.
          const SizedBox(height: Space.s1),
          Padding(
            padding: const EdgeInsets.only(left: 24),
            child: Text('Editor uses: ${ai.modelLabel(s)}', key: const ValueKey('aiEffective'), style: muted),
          ),
        ],
      ),
    );
  }
}

/// A selectable provider row: radio dot, name, tagline and a "Key saved" badge.
class _ProviderCard extends StatelessWidget {
  const _ProviderCard({required this.info, required this.selected, required this.keySaved, required this.onTap});
  final AiProviderInfo info;
  final bool selected;
  final bool keySaved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final t = Theme.of(context);
    final d = Motion.of(context, Motion.fast);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: info.name,
      excludeSemantics: false,
      child: Material(
        color: selected ? k.accentTint.withValues(alpha: k.dark ? .45 : .55) : k.card,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.containerAll,
          side: BorderSide(color: selected ? k.focusRing : k.border, width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('aiProvider:${info.mode.name}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s3, vertical: Space.s3),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: d,
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? k.accent : k.borderEmphasized, width: selected ? 5 : 1.5),
                  ),
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.name,
                        style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: k.textPrimary),
                      ),
                      Text(info.tagline, style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary)),
                    ],
                  ),
                ),
                if (keySaved) ...[const SizedBox(width: Space.s2), const StatusChip(label: 'Key saved', tone: Tone.success)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
