import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../core/ai/ai.dart';
import '../../ui/widgets.dart';
import 'ai_context_view.dart';

/// Suggestions on the start screen; each one is understood by the
/// on-device planner too, so they work without any AI service.
const assistantSuggestions = ['Trim to the first 15 seconds', 'Make it vertical for Reels', 'Speed up 2×', 'Mute and export as MP4', 'Make a GIF'];

/// The editor's AI tool: header (status, model, "What the AI sees"), setup
/// banner, start screen or conversation, review bar and the pill composer.
/// The composer is this tool's primary action (no other filled button).
class AssistantPanel extends StatefulWidget {
  const AssistantPanel({super.key, required this.service, required this.editSummary});

  final AssistantService service;

  /// One line describing the current edit (shown in the review bar).
  final String editSummary;

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel> {
  /// Below this the panel scrolls as a whole.
  static const minHeight = 240.0;

  final _input = TextEditingController();
  final _inputFocus = FocusNode(debugLabel: 'assistantComposer');
  final _scroll = ScrollController();
  int _seen = 0;
  Object? _readyFor;
  bool? _ready;

  @override
  void initState() {
    super.initState();
    _seen = widget.service.entries.length;
    widget.service.addListener(_onService);
    _inputFocus.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(AssistantPanel old) {
    super.didUpdateWidget(old);
    if (old.service != widget.service) {
      old.service.removeListener(_onService);
      widget.service.addListener(_onService);
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_onService);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onService() {
    if (!mounted) return;
    setState(() {});
    final n = widget.service.entries.length;
    if (n != _seen) {
      _seen = n;
      // Keep the newest entry in view.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.of(context, Motion.fast), curve: Motion.ease);
      });
    }
  }

  /// Re-checks "is the chosen service set up" whenever the settings change.
  void _checkReady() {
    final c = AppScope.of(context);
    final s = c.settings;
    if (identical(s, _readyFor)) return;
    _readyFor = s;
    AppScope.ai(context).isReady(s).then((r) {
      if (mounted && identical(_readyFor, s)) setState(() => _ready = r);
    });
  }

  void _send([String? text]) {
    final s = widget.service;
    final value = (text ?? _input.text).trim();
    if (value.isEmpty || s.running) return;
    _input.clear();
    s.send(value);
  }

  @override
  Widget build(BuildContext context) {
    _checkReady();
    final c = AppScope.of(context);
    final ai = AppScope.ai(context);
    final k = AppTokens.of(context);
    final t = Theme.of(context);
    final s = widget.service;
    final settings = c.settings;
    final provider = ai.providerFor(settings);
    final offline = provider.mode == AiMode.offline;
    final ready = _ready ?? true;
    final compact = isCompact(context);
    final hPad = compact ? Space.s3 : Space.s4;
    final entries = s.entries;

    final status = StatusDot(key: const ValueKey('aiStatusDot'), tone: offline ? Tone.neutral : (ready ? Tone.success : Tone.warning), size: 7);
    final modelLabel = Text(
      ai.modelLabel(settings),
      key: const ValueKey('aiModelLabel'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary),
    );
    final title = Text(
      'Assistant',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (compact ? t.textTheme.titleSmall : t.textTheme.titleMedium)?.copyWith(fontWeight: FontWeight.w600),
    );
    final seeButton = TextButton(
      key: const ValueKey('aiWhatSees'),
      onPressed: () => showAiContext(context, s),
      style: TextButton.styleFrom(
        foregroundColor: k.textAccent,
        visualDensity: compact ? VisualDensity.compact : null,
        padding: const EdgeInsets.symmetric(horizontal: Space.s2),
      ),
      child: const Text('What the AI sees', maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    // Phone: one row (title, status, model, link) so the conversation keeps the room.
    final header = Padding(
      padding: EdgeInsets.fromLTRB(hPad, compact ? Space.s1 : Space.s3, Space.s2, compact ? 0 : Space.s2),
      child: compact
          ? Row(
              children: [
                Flexible(flex: 3, child: title),
                const SizedBox(width: Space.s2),
                status,
                const SizedBox(width: Space.s1 + 2),
                Flexible(flex: 4, child: modelLabel),
                const Spacer(),
                Flexible(flex: 6, child: seeButton),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          status,
                          const SizedBox(width: Space.s2),
                          Flexible(child: modelLabel),
                        ],
                      ),
                    ],
                  ),
                ),
                seeButton,
              ],
            ),
    );

    final banner = !offline && !ready
        ? Container(
            key: const ValueKey('aiSetupBanner'),
            margin: EdgeInsets.fromLTRB(hPad, 0, hPad, Space.s2),
            padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s2, Space.s2),
            decoration: BoxDecoration(color: k.accentTint, borderRadius: Radii.containerAll),
            child: Row(
              children: [
                Icon(Icons.key_rounded, size: 18, color: k.textAccent),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: Text(
                    provider.needsBaseUrl
                        ? "Add your provider's API address in Settings. The on-device assistant answers until then."
                        : 'Add your ${provider.name} API key to use it. The on-device assistant answers until then.',
                    style: t.textTheme.bodySmall?.copyWith(color: k.textPrimary),
                  ),
                ),
                const SizedBox(width: Space.s2),
                OutlinedButton(
                  key: const ValueKey('aiAddKey'),
                  onPressed: c.openAiSettings,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: k.textAccent,
                    side: BorderSide(color: k.accent),
                  ),
                  child: Text(provider.needsBaseUrl ? 'Set up' : 'Add key'),
                ),
              ],
            ),
          )
        : const SizedBox.shrink();

    final body = entries.isEmpty
        ? _StartScreen(padding: hPad, enabled: !s.running, onPick: _send)
        : ListView.builder(
            key: const ValueKey('aiMessages'),
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(hPad, Space.s1, hPad, Space.s2),
            itemCount: entries.length + (s.running ? 1 : 0),
            itemBuilder: (context, i) => i == entries.length ? const _Working() : _EntryView(entry: entries[i]),
          );

    final dense = compact ? VisualDensity.compact : null;
    final review = s.hasPendingReview && !s.running
        ? Container(
            key: const ValueKey('aiReviewBar'),
            margin: EdgeInsets.fromLTRB(hPad, 0, hPad, Space.s2),
            padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s2, Space.s2),
            decoration: BoxDecoration(
              color: k.accentTint,
              borderRadius: Radii.containerAll,
              border: Border.all(color: k.accent),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Keep the AI changes?',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: k.textPrimary),
                      ),
                      Text(
                        widget.editSummary,
                        key: const ValueKey('aiEditSummary'),
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s2),
                TextButton(
                  key: const ValueKey('aiReject'),
                  onPressed: s.rejectReview,
                  style: TextButton.styleFrom(
                    visualDensity: dense,
                    padding: const EdgeInsets.symmetric(horizontal: Space.s3),
                  ),
                  child: const Text('Reject'),
                ),
                const SizedBox(width: Space.s1),
                PressScale(
                  child: FilledButton(
                    key: const ValueKey('aiAccept'),
                    onPressed: s.acceptReview,
                    style: FilledButton.styleFrom(
                      visualDensity: dense,
                      padding: const EdgeInsets.symmetric(horizontal: Space.s4),
                    ),
                    child: const Text('Accept'),
                  ),
                ),
              ],
            ),
          )
        : const SizedBox.shrink();

    final composer = Padding(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, compact ? Space.s2 : Space.s4),
      child: Container(
        key: const ValueKey('aiComposer'),
        padding: const EdgeInsets.fromLTRB(Space.s4, Space.s1, Space.s1, Space.s1),
        decoration: BoxDecoration(
          color: k.raised,
          borderRadius: Radii.pill,
          border: Border.all(color: _inputFocus.hasFocus ? k.focusRing : k.borderEmphasized, width: _inputFocus.hasFocus ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: 'Message',
                child: TextField(
                  key: const ValueKey('aiInput'),
                  controller: _input,
                  focusNode: _inputFocus,
                  enabled: !s.running,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) {
                    _send();
                    // Desktop: keep typing after Enter.
                    if (!compact) _inputFocus.requestFocus();
                  },
                  minLines: 1,
                  maxLines: 1,
                  inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                  style: t.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: 'Describe an edit…',
                    hintStyle: t.textTheme.bodyMedium?.copyWith(color: k.textSecondary),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: Space.s3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: Space.s1),
            if (s.running)
              IconButton.outlined(key: const ValueKey('aiStop'), tooltip: 'Stop', onPressed: s.cancel, icon: const Icon(Icons.stop_rounded))
            else
              PressScale(
                child: IconButton.filled(
                  key: const ValueKey('aiSend'),
                  tooltip: 'Send',
                  onPressed: () => _send(),
                  style: IconButton.styleFrom(backgroundColor: k.accent, foregroundColor: k.onAccent, shape: const CircleBorder()),
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
              ),
          ],
        ),
      ),
    );

    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        banner,
        Expanded(child: body),
        review,
        composer,
      ],
    );
    // Very short slots (a phone tab mid-transition, a tiny window): keep a
    // minimum height and let it scroll instead of overflowing.
    return LayoutBuilder(
      builder: (context, box) => box.maxHeight >= minHeight
          ? panel
          : SingleChildScrollView(
              child: SizedBox(height: minHeight, child: panel),
            ),
    );
  }
}

class _StartScreen extends StatelessWidget {
  const _StartScreen({required this.padding, required this.enabled, required this.onPick});
  final double padding;
  final bool enabled;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return SingleChildScrollView(
      key: const ValueKey('aiStart'),
      padding: EdgeInsets.fromLTRB(padding, Space.s2, padding, Space.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(icon: Icons.auto_awesome_rounded, size: 32),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Text('What should change?', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Text(
            'Describe it in your own words. Each step runs on this device, and you keep or reject the result.',
            style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary),
          ),
          const SizedBox(height: Space.s3),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final s in assistantSuggestions) ActionChip(key: ValueKey('aiChip:$s'), label: Text(s), onPressed: enabled ? () => onPick(s) : null),
            ],
          ),
        ],
      ),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working();
  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final t = Theme.of(context);
    return Padding(
      key: const ValueKey('aiWorking'),
      padding: const EdgeInsets.symmetric(vertical: Space.s2),
      child: Row(
        children: [
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: k.accent)),
          const SizedBox(width: Space.s2),
          Text('Working…', style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary)),
        ],
      ),
    );
  }
}

/// One conversation entry: user / assistant bubble, compact step card,
/// error bubble or a quiet info line.
class _EntryView extends StatelessWidget {
  const _EntryView({required this.entry});
  final AiChatEntry entry;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final t = Theme.of(context);
    final e = entry;
    const big = Radius.circular(18);
    const small = Radius.circular(4);
    Widget bubble({required Color color, required Color fg, required BorderRadius radius, required bool end, Border? border, Widget? leading}) => Padding(
      padding: EdgeInsets.only(left: end ? Space.s8 : 0, right: end ? 0 : Space.s6, top: Space.s1, bottom: Space.s1),
      child: Align(
        alignment: end ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2, vertical: Space.s2 + 2),
          decoration: BoxDecoration(color: color, borderRadius: radius, border: border),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (leading != null) ...[leading, const SizedBox(width: Space.s2)],
              Flexible(
                child: Text(e.text, style: t.textTheme.bodyMedium?.copyWith(color: fg)),
              ),
            ],
          ),
        ),
      ),
    );

    switch (e.kind) {
      case AiEntryKind.user:
        return KeyedSubtree(
          key: const ValueKey('aiUserBubble'),
          child: bubble(
            color: k.accent,
            fg: k.onAccent,
            radius: const BorderRadius.only(topLeft: big, topRight: big, bottomLeft: big, bottomRight: small),
            end: true,
          ),
        );
      case AiEntryKind.assistant:
        return KeyedSubtree(
          key: const ValueKey('aiAssistantBubble'),
          child: bubble(
            color: k.raised,
            fg: k.textPrimary,
            border: Border.all(color: k.border),
            radius: const BorderRadius.only(topLeft: big, topRight: big, bottomLeft: small, bottomRight: big),
            end: false,
          ),
        );
      case AiEntryKind.error:
        return KeyedSubtree(
          key: const ValueKey('aiErrorBubble'),
          child: bubble(
            color: k.errorMuted,
            fg: k.textError,
            radius: Radii.containerAll,
            end: false,
            leading: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.error_outline_rounded, size: 18, color: k.textError),
            ),
          ),
        );
      case AiEntryKind.info:
        return Padding(
          key: const ValueKey('aiInfo'),
          padding: const EdgeInsets.symmetric(vertical: Space.s1),
          child: Text(
            e.text,
            textAlign: TextAlign.center,
            style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary),
          ),
        );
      case AiEntryKind.step:
        final model = e.tool == 'model';
        final icon = model ? Icons.swap_horiz_rounded : (e.ok ? Icons.check_rounded : Icons.close_rounded);
        final color = model ? k.textSecondary : (e.ok ? k.textSuccess : k.textError);
        return Padding(
          key: ValueKey(e.ok ? 'aiStepOk' : 'aiStepFail'),
          padding: const EdgeInsets.fromLTRB(Space.s3, 2, Space.s3, 2),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Space.s3, vertical: Space.s2 - 2),
            decoration: BoxDecoration(
              borderRadius: Radii.elementAll,
              border: Border.all(color: e.ok || model ? k.border : k.error.withValues(alpha: .45)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: model ? 'Note' : (e.ok ? 'Done' : 'Failed'),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(icon, size: 15, color: color),
                  ),
                ),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: Text(e.text, style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary)),
                ),
              ],
            ),
          ),
        );
    }
  }
}
