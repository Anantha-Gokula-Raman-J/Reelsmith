import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../core/ai/ai.dart';
import '../../core/jobs/job.dart';
import '../../core/models/edit_spec.dart';
import '../../core/models/options.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';
import '../assistant/assistant_panel.dart';
import '../convert/convert_options_panel.dart';
import '../library/library_page.dart' show mediaSummary;
import 'crop_overlay.dart';
import 'preview_player.dart';
import 'trim_timeline.dart';

/// Tools in the editor's side panel (one tab each).
enum EditorTool {
  ai('AI', Icons.auto_awesome_rounded),
  adjust('Adjust', Icons.tune_rounded),
  export('Export', Icons.movie_creation_outlined),
  gif('GIF', Icons.gif_box_outlined),
  snapshot('Snapshot', Icons.photo_camera_outlined),
  audio('Audio', Icons.music_note_outlined);

  const EditorTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class EditorPage extends StatelessWidget {
  const EditorPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final item = c.editorItem;
    if (item == null || !item.usable) {
      final candidates = c.items.where((i) => i.usable && i.info!.hasVideo).toList();
      return EmptyState(
        icon: Icons.content_cut_rounded,
        title: 'Nothing open in the editor',
        message: candidates.isEmpty
            ? 'Add a video on the Media page, then open it here to trim, crop, make GIFs and capture snapshots.'
            : 'Pick a video to trim, crop, make a GIF or capture snapshots.',
        action: candidates.isEmpty
            ? FilledButton.icon(onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.video_library_outlined), label: const Text('Go to Media'))
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
                child: Card(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      for (final i in candidates)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.movie_outlined),
                          title: Text(i.name, overflow: TextOverflow.ellipsis),
                          subtitle: Text(formatClock(i.info!.duration)),
                          onTap: () => c.openInEditor(i),
                        ),
                    ],
                  ),
                ),
              ),
      );
    }
    return EditorView(key: ValueKey(item.path), item: item);
  }
}

/// The editor for one media item. Owns the preview player and the edit
/// state; exports go through [AppController] into the job queue.
class EditorView extends StatefulWidget {
  const EditorView({super.key, required this.item});
  final LibraryItem item;

  @override
  State<EditorView> createState() => EditorViewState();
}

class EditorViewState extends State<EditorView> with SingleTickerProviderStateMixin implements AiEditorHost {
  /// Active tool tab (the assistant first).
  late final TabController toolTabs = TabController(length: tools.length, vsync: this)..addListener(_onToolTab);
  EditorTool _tool = tools.first;

  void _onToolTab() {
    final tool = tools[toolTabs.index];
    if (tool != _tool && mounted) setState(() => _tool = tool);
  }

  late final PreviewPlayer _player;
  final _subs = <StreamSubscription<Object?>>[];
  final position = ValueNotifier<Duration>(Duration.zero);
  final _focus = FocusNode(debugLabel: 'editor');

  late Duration duration;
  Duration start = Duration.zero;
  late Duration end;
  bool playing = false;
  bool loopSelection = true;
  bool previewMuted = false;

  EditSpec edit = EditSpec.empty;
  bool cropEnabled = false;
  double? cropAspect;
  CropRect? crop;
  bool snapshotApplyEdits = true;
  double frameEverySeconds = 1;
  List<String?> thumbs = const [];

  int get srcW => widget.item.info!.displaySize?.$1 ?? 1920;
  int get srcH => widget.item.info!.displaySize?.$2 ?? 1080;
  double get fps => widget.item.info!.video?.fps ?? 30;
  Duration get frameDuration => Duration(microseconds: (1e6 / (fps > 0 ? fps : 30)).round());

  bool get isTrimmed => !TrimRange(start, end).coversAll(duration);

  /// The edit applied on export (trim + crop folded in).
  EditSpec get exportEdit =>
      edit.copyWith(trim: isTrimmed ? TrimRange(start, end) : null, clearTrim: !isTrimmed, crop: cropEnabled ? crop : null, clearCrop: !cropEnabled);

  @override
  void initState() {
    super.initState();
    final info = widget.item.info!;
    duration = info.duration;
    end = duration;
    if (info.video?.interlaced ?? false) edit = edit.copyWith(deinterlace: true);
    _player = AppScope.players(context)();
    _subs.add(_player.positionStream.listen(_onPosition));
    _subs.add(_player.playingStream.listen((p) => mounted ? setState(() => playing = p) : null));
    _subs.add(
      _player.durationStream.listen((d) {
        // Trust ffprobe's duration; only fill it if probe had none.
        if (duration == Duration.zero && d > Duration.zero && mounted) {
          setState(() {
            duration = d;
            end = d;
          });
        }
      }),
    );
    unawaited(_player.open(widget.item.path));
    _loadThumbs();
    _controller = AppScope.read(context);
    assistant = AppScope.ai(context).createAssistant(this, () => _controller.settings);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  Future<void> _loadThumbs() async {
    final engine = AppScope.read(context).engine;
    if (engine == null || duration <= Duration.zero) return;
    final list = await engine.filmstrip(widget.item.path, duration, 14);
    if (mounted) setState(() => thumbs = list);
  }

  void _onPosition(Duration p) {
    position.value = p;
    if (loopSelection && playing && isTrimmed && p >= end) {
      unawaited(_player.seek(start));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(_player.dispose());
    toolTabs.dispose();
    // Stop a running turn; dispose once it has unwound (it notifies on exit).
    final a = assistant;
    if (a.running) {
      a.cancel();
      void done() {
        if (a.running) return;
        a.removeListener(done);
        scheduleMicrotask(a.dispose);
      }

      a.addListener(done);
    } else {
      a.dispose();
    }
    position.dispose();
    _focus.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------------------
  // Assistant (AiEditorHost): text-only clip state + validated actions
  // --------------------------------------------------------------------------

  /// One assistant per open clip; disposed with the view.
  late final AssistantService assistant;
  late final AppController _controller;

  @override
  AiClipState get state {
    final info = widget.item.info!;
    return AiClipState(
      caps: _controller.caps,
      duration: duration,
      width: srcW,
      height: srcH,
      fps: fps,
      hasAudio: info.hasAudio,
      rotation: info.video?.rotation ?? 0,
      videoCodec: info.video?.codec,
      audioCodec: info.hasAudio ? info.audioStreams.first.codec : null,
      edit: exportEdit,
      playhead: position.value,
      sourceName: widget.item.name,
    );
  }

  /// Applies a whole edit from the assistant: trim → handles, crop → overlay,
  /// the rest → [edit] (preview rotation/flip, Adjust controls).
  @override
  void applyEdit(EditSpec e) {
    if (!mounted) return;
    setState(() {
      final tr = e.trim;
      start = tr == null ? Duration.zero : clampDuration(tr.start, Duration.zero, duration);
      end = tr == null ? duration : clampDuration(tr.end, start, duration);
      final c = e.crop;
      cropEnabled = c != null;
      if (c != null) {
        crop = c;
        cropAspect = _knownAspect(c);
      } else {
        cropAspect = null;
      }
      edit = e.copyWith(clearTrim: true, clearCrop: true);
    });
  }

  static const _aspects = <double>[16 / 9, 9 / 16, 1, 4 / 3, 4 / 5, 21 / 9];

  /// The crop chip matching [c]'s ratio (so the Adjust tab shows it), else free.
  static double? _knownAspect(CropRect c) {
    final r = c.width / c.height;
    for (final a in _aspects) {
      if ((r - a).abs() / a < 0.01) return a;
    }
    return null;
  }

  /// Throws the queue's message when a job could not even start (shown as a failed step).
  Job _checked(Job job) {
    if (job.status.isFinished && job.status != JobStatus.done) throw StateError(job.message);
    return job;
  }

  void _assertExportable() {
    if (!mounted) throw StateError('The editor was closed.');
    final errs = validationErrors;
    if (errs.isNotEmpty) throw StateError(errs.first);
  }

  static String _lowerFirst(String s) => s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);

  @override
  String exportVideo(OutputContainer container, QualityMode quality) {
    _assertExportable();
    final options = _controller.caps.sanitize(_controller.settings.convert.copyWith(container: container, quality: quality)).normalized();
    _checked(_controller.convert([widget.item], edit: exportEdit, options: options).first);
    return 'Added to the queue: ${container.label}, ${_lowerFirst(quality.label)}';
  }

  @override
  String exportGif({int? fps, int? width}) {
    _assertExportable();
    final g = _controller.settings.gif.copyWith(fps: fps, width: width);
    _checked(_controller.animated(widget.item, edit: exportEdit, gif: g));
    return 'Added to the queue: ${g.format == AnimatedFormat.gif ? 'GIF' : 'WebP'}, ${g.fps} fps${g.width > 0 ? ', ${g.width} px wide' : ''}';
  }

  @override
  String extractAudio(AudioExportFormat format) {
    _assertExportable();
    _checked(_controller.extractAudio([widget.item], edit: exportEdit, format: format).first);
    return 'Added to the queue: ${format.label} audio';
  }

  // --------------------------------------------------------------------------
  // Actions
  // --------------------------------------------------------------------------

  @override
  Future<void> seek(Duration to) async {
    if (!mounted) return;
    final v = clampDuration(to, Duration.zero, duration);
    position.value = v;
    await _player.seek(v);
  }

  Future<void> togglePlay() async {
    if (!playing && isTrimmed && (position.value < start || position.value >= end - const Duration(milliseconds: 50))) {
      await seek(start);
    }
    await _player.playOrPause();
  }

  Future<void> step(int frames) async {
    await _player.pause();
    await seek(position.value + frameDuration * frames);
  }

  void setIn([Duration? at]) {
    final v = at ?? position.value;
    setState(() {
      start = clampDuration(v, Duration.zero, end - const Duration(milliseconds: 100));
    });
  }

  void setOut([Duration? at]) {
    final v = at ?? position.value;
    setState(() {
      end = clampDuration(v, start + const Duration(milliseconds: 100), duration);
    });
  }

  void resetTrim() => setState(() {
    start = Duration.zero;
    end = duration;
  });

  void _snack(String text, {Job? job}) {
    final c = AppScope.read(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        persist: false,
        content: Text(text),
        action: job != null && job.status.isFinished && job.status != JobStatus.done
            ? null
            : SnackBarAction(label: 'Queue', onPressed: () => c.go(AppPage.queue)),
      ),
    );
  }

  /// Captures a frame. From the UI ([at] null: the playhead) it shows a
  /// snackbar; from the assistant ([at] given) it returns the step text and
  /// throws when the job could not start.
  @override
  String snapshot([Duration? at]) {
    if (!mounted) throw StateError('The editor was closed.');
    final when = at ?? position.value;
    final job = _controller.snapshot(widget.item, when, edit: snapshotApplyEdits ? exportEdit : EditSpec.empty);
    if (at == null) {
      _snack('Snapshot at ${formatClock(when, millis: true)} → ${job.outputPath.split('\\').last}', job: job);
    } else {
      _checked(job);
    }
    return 'Added to the queue: snapshot at ${formatClock(when, millis: true)}';
  }

  List<String> get validationErrors => exportEdit.validate(duration: duration, srcWidth: srcW, srcHeight: srcH);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    // Don't steal keys while typing in a text field.
    final primary = FocusManager.instance.primaryFocus;
    // The primary node of a text field belongs to the Focus *inside* its
    // EditableText, so look up the tree (typing "i", "o" or a space in the
    // assistant composer must not trim or play).
    final fieldCtx = primary?.context;
    if (primary != null &&
        primary != _focus &&
        fieldCtx != null &&
        (fieldCtx.widget is EditableText || fieldCtx.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.keyK:
        togglePlay();
      case LogicalKeyboardKey.arrowLeft:
        shift ? seek(position.value - const Duration(seconds: 1)) : step(-1);
      case LogicalKeyboardKey.arrowRight:
        shift ? seek(position.value + const Duration(seconds: 1)) : step(1);
      case LogicalKeyboardKey.keyJ:
        seek(position.value - const Duration(seconds: 5));
      case LogicalKeyboardKey.keyL:
        seek(position.value + const Duration(seconds: 5));
      case LogicalKeyboardKey.keyI:
        setIn();
      case LogicalKeyboardKey.keyO:
        setOut();
      case LogicalKeyboardKey.keyS:
        snapshot();
      case LogicalKeyboardKey.home:
        seek(isTrimmed ? start : Duration.zero);
      case LogicalKeyboardKey.end:
        seek(isTrimmed ? end : duration);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // --------------------------------------------------------------------------
  // UI
  // --------------------------------------------------------------------------

  /// Tool tabs, in order: the assistant first (and selected on open); the tab
  /// strip scrolls, so six tools fit a 330 px panel and a phone.
  static const tools = [EditorTool.ai, EditorTool.adjust, EditorTool.export, EditorTool.gif, EditorTool.snapshot, EditorTool.audio];

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    if (isCompact(context)) return Focus(focusNode: _focus, onKeyEvent: _onKey, child: _buildCompact(t));
    final k = AppTokens.of(context);
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, box) {
          final panelWidth = box.maxWidth >= 1100 ? 380.0 : 330.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _focus.requestFocus(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.s6, Space.s5, Space.s6, Space.s4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PageHeader(
                          leading: IconButton(tooltip: 'Back to media', onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.arrow_back_rounded)),
                          title: widget.item.name,
                          subtitle: mediaSummary(widget.item.info!),
                        ),
                        const SizedBox(height: Space.s4),
                        // Preview first and dominant.
                        Expanded(child: _buildPreview(t)),
                        const SizedBox(height: Space.s3),
                        Center(child: _buildTransport(t)),
                        const SizedBox(height: Space.s3),
                        ValueListenableBuilder<Duration>(
                          valueListenable: position,
                          builder: (_, pos, _) => TrimTimeline(
                            duration: duration,
                            start: start,
                            end: end,
                            position: pos,
                            thumbnails: thumbs,
                            onStartChanged: (v) => setState(() => start = v),
                            onEndChanged: (v) => setState(() => end = v),
                            onSeek: seek,
                          ),
                        ),
                        const SizedBox(height: Space.s2),
                        _buildTrimRow(t),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: panelWidth,
                child: Material(
                  color: k.muted,
                  shape: Border(left: BorderSide(color: k.border)),
                  child: _buildPanel(t),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Phone layout: preview (max ~30% of the height), transport, timeline and
  /// trim controls on top; the tool tabs fill the rest and scroll, with the
  /// active tool's primary action pinned at the bottom.
  Widget _buildCompact(ThemeData t) => LayoutBuilder(builder: (context, _) => _buildCompactBody(t));

  Widget _buildCompactBody(ThemeData t) {
    final c = AppScope.of(context);
    final h = MediaQuery.sizeOf(context).height;
    // Typing to the assistant: the keyboard takes the lower half, so keep the
    // header, a smaller preview, the tabs and the conversation + composer.
    final ai = _tool == EditorTool.ai;
    // The Scaffold strips the keyboard inset from the body's MediaQuery, so
    // read the view (the LayoutBuilder rebuilds when the body shrinks).
    final typing = ai && View.of(context).viewInsets.bottom > 0;
    final previewH = typing ? (h * 0.18).clamp(90.0, 200.0) : (h * 0.28).clamp(150.0, 420.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s1, Space.s1, Space.s3, 0),
          child: Row(
            children: [
              IconButton(tooltip: 'Back to media', onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.arrow_back_rounded)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.item.name, style: t.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(mediaSummary(widget.item.info!), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s3, 0),
          child: SizedBox(height: previewH, child: _buildPreview(t)),
        ),
        if (!typing) Padding(padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s3, 0), child: _buildTransport(t)),
        if (!typing)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s3, 0),
            child: ValueListenableBuilder<Duration>(
              valueListenable: position,
              builder: (_, pos, _) => TrimTimeline(
                duration: duration,
                start: start,
                end: end,
                position: pos,
                thumbnails: thumbs,
                height: 52,
                onStartChanged: (v) => setState(() => start = v),
                onEndChanged: (v) => setState(() => end = v),
                onSeek: seek,
              ),
            ),
          ),
        // The assistant needs the room; its trims still show on the timeline handles.
        if (!ai) Padding(padding: const EdgeInsets.fromLTRB(Space.s3, Space.s1, Space.s3, Space.s1), child: _buildTrimRow(t)),
        Expanded(child: _buildPanel(t)),
      ],
    );
  }

  Widget _buildPreview(ThemeData t) {
    final aspect = srcW / srcH;
    return Container(
      decoration: const BoxDecoration(color: Colors.black, borderRadius: Radii.panelAll),
      clipBehavior: Clip.antiAlias,
      child: Center(
        child: RotatedBox(
          quarterTurns: edit.rotation ~/ 90,
          child: Transform.flip(
            flipX: edit.flipH,
            flipY: edit.flipV,
            child: AspectRatio(
              aspectRatio: aspect,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(onTap: togglePlay, child: _player.buildView(context)),
                  if (cropEnabled && crop != null)
                    CropOverlay(srcWidth: srcW, srcHeight: srcH, rect: crop!, aspect: cropAspect, onChanged: (r) => setState(() => crop = r)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Floating transport pill: frame step, play (accent), time, loop, mute,
  /// snapshot.
  Widget _buildTransport(ThemeData t) {
    final k = AppTokens.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 640;
        final time = ValueListenableBuilder<Duration>(
          valueListenable: position,
          builder: (_, p, _) => Text(
            compact ? '${formatClock(p)} / ${formatClock(duration)}' : '${formatClock(p, millis: true)} / ${formatClock(duration, millis: true)}',
            key: const ValueKey('editorTime'),
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: (compact ? t.textTheme.bodySmall?.copyWith(color: k.textPrimary) : t.textTheme.bodyMedium)?.copyWith(fontWeight: FontWeight.w600),
          ),
        );
        return Container(
          key: const ValueKey('transportPill'),
          padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: Space.s1),
          decoration: BoxDecoration(
            color: k.raised,
            borderRadius: Radii.pill,
            border: k.ring(Elevation.med) ?? Border.all(color: k.border),
            boxShadow: k.shadow(Elevation.med),
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
            children: [
              IconButton(tooltip: 'Previous frame (←)', onPressed: () => step(-1), icon: const Icon(Icons.skip_previous_rounded)),
              PressScale(
                child: IconButton.filled(
                  key: const ValueKey('playPause'),
                  tooltip: playing ? 'Pause (Space)' : 'Play (Space)',
                  onPressed: togglePlay,
                  style: IconButton.styleFrom(shape: const CircleBorder(), backgroundColor: k.accent, foregroundColor: k.onAccent),
                  icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
              ),
              IconButton(tooltip: 'Next frame (→)', onPressed: () => step(1), icon: const Icon(Icons.skip_next_rounded)),
              const SizedBox(width: Space.s2),
              if (compact) Expanded(child: time) else time,
              const SizedBox(width: Space.s2),
              IconButton(
                tooltip: loopSelection ? 'Looping the selected range' : 'Loop the selected range',
                isSelected: loopSelection,
                onPressed: () => setState(() => loopSelection = !loopSelection),
                icon: const Icon(Icons.repeat_rounded),
                selectedIcon: Icon(Icons.repeat_on_rounded, color: k.textAccent),
              ),
              if (!compact)
                IconButton(
                  tooltip: previewMuted ? 'Unmute preview' : 'Mute preview',
                  onPressed: () {
                    setState(() => previewMuted = !previewMuted);
                    _player.setVolume(previewMuted ? 0 : 100);
                  },
                  icon: Icon(previewMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
                ),
              if (!compact)
                Container(
                  width: 1,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: Space.s1),
                  color: k.border,
                ),
              if (compact)
                IconButton(key: const ValueKey('snapshotButton'), tooltip: 'Snapshot (S)', onPressed: snapshot, icon: const Icon(Icons.photo_camera_outlined))
              else
                TextButton.icon(
                  key: const ValueKey('snapshotButton'),
                  onPressed: snapshot,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Snapshot (S)'),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTrimRow(ThemeData t) {
    final len = end - start;
    final k = AppTokens.of(context);
    final clipStyle = t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    Widget clipLabel() => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: 'Clip ', style: t.textTheme.bodySmall),
          TextSpan(
            text: formatClock(len, millis: true),
            style: clipStyle?.copyWith(color: isTrimmed ? k.textAccent : k.textPrimary),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 760;
        Widget setBtn(String label, IconData icon, VoidCallback onTap) => compact
            ? IconButton.outlined(tooltip: label, onPressed: onTap, icon: Icon(icon, size: 18))
            : OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label));
        if (box.maxWidth < 520) {
          // Phone: in/out fields share the width; clip length on its own line.
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  setBtn('Set in here', Icons.first_page_rounded, () => setIn()),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _TimeBox(label: 'In', value: start, onSubmitted: (d) => setIn(d), width: null),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _TimeBox(label: 'Out', value: end, onSubmitted: (d) => setOut(d), width: null),
                  ),
                  const SizedBox(width: 6),
                  setBtn('Set out here', Icons.last_page_rounded, () => setOut()),
                ],
              ),
              Row(
                children: [
                  Expanded(child: clipLabel()),
                  if (isTrimmed) TextButton.icon(onPressed: resetTrim, icon: const Icon(Icons.restart_alt_rounded, size: 18), label: const Text('Reset')),
                ],
              ),
            ],
          );
        }
        return Row(
          children: [
            setBtn('Set in (I)', Icons.first_page_rounded, () => setIn()),
            const SizedBox(width: Space.s2),
            _TimeBox(label: 'In', value: start, onSubmitted: (d) => setIn(d)),
            const SizedBox(width: Space.s2),
            _TimeBox(label: 'Out', value: end, onSubmitted: (d) => setOut(d)),
            const SizedBox(width: Space.s2),
            setBtn('Set out (O)', Icons.last_page_rounded, () => setOut()),
            const SizedBox(width: Space.s2),
            Expanded(
              child: Align(alignment: Alignment.centerRight, child: clipLabel()),
            ),
            if (isTrimmed) IconButton(tooltip: 'Reset trim', onPressed: resetTrim, icon: const Icon(Icons.restart_alt_rounded, size: 18)),
          ],
        );
      },
    );
  }

  Widget _buildPanel(ThemeData t) {
    final k = AppTokens.of(context);
    final compact = isCompact(context);
    final tc = toolTabs;
    return Builder(
      builder: (context) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(Space.s3, compact ? Space.s2 : Space.s4, Space.s3, Space.s1),
              child: ToolTabs(
                controller: tc,
                tabs: [for (final tool in tools) ToolTab(icon: tool.icon, label: tool.label)],
              ),
            ),
            Expanded(
              child: TabBarView(controller: tc, children: [for (final tool in tools) tool == EditorTool.ai ? _toolBody(tool, t) : _scroll(_toolBody(tool, t))]),
            ),
            // The active tool's single primary action, pinned (sticky on phone).
            AnimatedBuilder(
              animation: tc,
              builder: (context, _) {
                final action = _toolAction(tools[tc.index], tc);
                if (action == null) return const SizedBox.shrink();
                return Container(
                  padding: EdgeInsets.fromLTRB(Space.s4, Space.s3, Space.s4, compact ? Space.s2 : Space.s4),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: k.border)),
                  ),
                  child: PressScale(child: action),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _toolBody(EditorTool tool, ThemeData t) => switch (tool) {
    EditorTool.ai => AssistantPanel(service: assistant, editSummary: _editSummary()),
    EditorTool.adjust => _adjustTab(t),
    EditorTool.export => _exportTab(t),
    EditorTool.gif => _gifTab(t),
    EditorTool.snapshot => _snapshotTab(t),
    EditorTool.audio => _audioTab(t),
  };

  /// The one filled (accent) action for [tool]; null when it has none.
  Widget? _toolAction(EditorTool tool, TabController tc) {
    final c = AppScope.of(context);
    final blocked = validationErrors.isNotEmpty;
    switch (tool) {
      // The composer is the assistant's primary action.
      case EditorTool.ai:
        return null;
      case EditorTool.adjust:
        return FilledButton.icon(
          key: const ValueKey('continueExport'),
          onPressed: () => tc.animateTo(tools.indexOf(EditorTool.export), duration: Motion.of(context, Motion.medium)),
          icon: const Icon(Icons.arrow_forward_rounded, size: 18),
          label: const Text('Continue to export'),
        );
      case EditorTool.export:
        return FilledButton.icon(
          key: const ValueKey('exportClip'),
          onPressed: blocked
              ? null
              : () {
                  final job = c.convert([widget.item], edit: exportEdit).first;
                  _snack(job.status.isFinished ? job.message : 'Exporting ${job.outputPath.split('\\').last}', job: job);
                },
          icon: const Icon(Icons.movie_creation_rounded, size: 18),
          label: Text(isTrimmed ? 'Export clip' : 'Export video'),
        );
      case EditorTool.gif:
        final g = c.settings.gif;
        return FilledButton.icon(
          key: const ValueKey('createGif'),
          onPressed: blocked
              ? null
              : () {
                  final job = c.animated(widget.item, edit: exportEdit);
                  _snack(job.status.isFinished ? job.message : 'Creating ${job.outputPath.split('\\').last}', job: job);
                },
          icon: const Icon(Icons.gif_rounded),
          label: Text('Create ${g.format == AnimatedFormat.gif ? 'GIF' : 'WebP'}'),
        );
      case EditorTool.snapshot:
        return FilledButton.icon(
          key: const ValueKey('captureFrame'),
          onPressed: snapshot,
          icon: const Icon(Icons.photo_camera_rounded, size: 18),
          label: const Text('Capture current frame'),
        );
      case EditorTool.audio:
        if (!widget.item.info!.hasAudio) return null;
        return FilledButton.icon(
          key: const ValueKey('extractAudio'),
          onPressed: blocked
              ? null
              : () {
                  final job = c.extractAudio([widget.item], edit: exportEdit).first;
                  _snack(job.status.isFinished ? job.message : 'Extracting audio → ${job.outputPath.split('\\').last}', job: job);
                },
          icon: const Icon(Icons.library_music_outlined, size: 18),
          label: const Text('Extract audio'),
        );
    }
  }

  Widget _scroll(Widget child) => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(Space.s5, Space.s4, Space.s5, Space.s6), child: child);

  Widget _errorBanner(ThemeData t) {
    final errs = validationErrors;
    if (errs.isEmpty) return const SizedBox.shrink();
    final k = AppTokens.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: Space.s3),
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(color: k.errorMuted, borderRadius: Radii.elementAll),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: k.textError),
          const SizedBox(width: Space.s2),
          Expanded(
            child: Text(errs.join('\n'), style: t.textTheme.bodySmall?.copyWith(color: k.textError)),
          ),
        ],
      ),
    );
  }

  // ---------------- Adjust
  Widget _adjustTab(ThemeData t) {
    const aspects = <String, double?>{'Free': null, '16:9': 16 / 9, '9:16': 9 / 16, '1:1': 1, '4:3': 4 / 3, '4:5': 4 / 5, '21:9': 21 / 9};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          t,
          Icons.crop_rounded,
          'Crop',
          trailing: Switch(
            key: const ValueKey('cropSwitch'),
            value: cropEnabled,
            onChanged: (v) => setState(() {
              cropEnabled = v;
              crop ??= CropRect(x: 0, y: 0, width: srcW, height: srcH).evenAligned();
            }),
          ),
        ),
        if (cropEnabled) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in aspects.entries)
                ChoiceChip(
                  label: Text(e.key),
                  selected: cropAspect == e.value,
                  onSelected: (_) => setState(() {
                    cropAspect = e.value;
                    crop = e.value == null ? CropRect(x: 0, y: 0, width: srcW, height: srcH).evenAligned() : CropRect.centeredAspect(srcW, srcH, e.value!);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Drag the box or its corners on the preview. Output: ${crop?.width}×${crop?.height}',
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 18),
        _header(t, Icons.rotate_90_degrees_cw_outlined, 'Rotate & flip'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => setState(() => edit = edit.copyWith(rotation: edit.rotation - 90)),
              icon: const Icon(Icons.rotate_left_rounded, size: 18),
              label: const Text('Left'),
            ),
            OutlinedButton.icon(
              onPressed: () => setState(() => edit = edit.copyWith(rotation: edit.rotation + 90)),
              icon: const Icon(Icons.rotate_right_rounded, size: 18),
              label: const Text('Right'),
            ),
            FilterChip(
              label: const Text('Flip H'),
              selected: edit.flipH,
              onSelected: (v) => setState(() => edit = edit.copyWith(flipH: v)),
            ),
            FilterChip(
              label: const Text('Flip V'),
              selected: edit.flipV,
              onSelected: (v) => setState(() => edit = edit.copyWith(flipV: v)),
            ),
          ],
        ),
        if (edit.rotation != 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Rotated ${edit.rotation}°', style: t.textTheme.bodySmall),
          ),
        const SizedBox(height: 18),
        _header(t, Icons.aspect_ratio_rounded, 'Resolution & frame rate'),
        Row(
          children: [
            Expanded(
              child: Field(
                label: 'Height',
                child: Choice<int>(
                  value: edit.scaleHeight ?? 0,
                  items: const [0, 2160, 1440, 1080, 720, 540, 480, 360],
                  label: (v) => v == 0 ? 'Original' : '${v}p',
                  onChanged: (v) => setState(() => edit = v == 0 ? edit.copyWith(clearScale: true) : edit.copyWith(scaleHeight: v)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Field(
                label: 'Frame rate',
                child: Choice<double>(
                  value: edit.fps ?? 0,
                  items: const [0, 60, 50, 30, 25, 24, 15],
                  label: (v) => v == 0 ? 'Original' : '${v.toInt()} fps',
                  onChanged: (v) => setState(() => edit = v == 0 ? edit.copyWith(clearFps: true) : edit.copyWith(fps: v)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _header(t, Icons.speed_rounded, 'Speed  ${edit.speed.toStringAsFixed(2)}×'),
        Slider(
          value: edit.speed,
          min: 0.25,
          max: 4,
          divisions: 15,
          label: '${edit.speed}×',
          onChanged: (v) => setState(() => edit = edit.copyWith(speed: (v * 4).round() / 4)),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final s in const [0.5, 1.0, 1.5, 2.0])
              ChoiceChip(
                label: Text('$s×'),
                selected: edit.speed == s,
                onSelected: (_) => setState(() => edit = edit.copyWith(speed: s)),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _header(
          t,
          Icons.volume_up_outlined,
          'Audio  ${edit.mute ? 'muted' : '${(edit.volume * 100).round()}%'}',
          trailing: FilterChip(
            label: const Text('Mute'),
            selected: edit.mute,
            onSelected: (v) => setState(() => edit = edit.copyWith(mute: v)),
          ),
        ),
        Slider(
          value: edit.volume,
          min: 0,
          max: 3,
          divisions: 30,
          label: '${(edit.volume * 100).round()}%',
          onChanged: edit.mute ? null : (v) => setState(() => edit = edit.copyWith(volume: v)),
        ),
        const SizedBox(height: 8),
        if (AppScope.of(context).caps.deinterlace)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Deinterlace', style: TextStyle(fontSize: 13.5)),
            subtitle: Text(
              widget.item.info!.video?.interlaced ?? false ? 'Source is interlaced — recommended.' : 'For TV recordings (.ts) with comb artifacts.',
            ),
            value: edit.deinterlace,
            onChanged: (v) => setState(() => edit = edit.copyWith(deinterlace: v)),
          ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() {
            edit = EditSpec.empty;
            cropEnabled = false;
            crop = null;
            cropAspect = null;
          }),
          icon: const Icon(Icons.restart_alt_rounded, size: 18),
          label: const Text('Reset adjustments'),
        ),
      ],
    );
  }

  Widget _header(ThemeData t, IconData icon, String title, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AppTokens.of(context).textSecondary),
        const SizedBox(width: Space.s2),
        Expanded(child: Text(title, style: t.textTheme.titleSmall)),
        ?trailing,
      ],
    ),
  );

  String _editSummary() {
    final e = exportEdit;
    final parts = <String>[
      if (e.trim != null) 'Trim ${formatClock(e.trim!.start)}–${formatClock(e.trim!.end)}',
      if (e.crop != null) 'Crop ${e.crop!.width}×${e.crop!.height}',
      if (e.rotation != 0) 'Rotate ${e.rotation}°',
      if (e.flipH) 'Flip H',
      if (e.flipV) 'Flip V',
      if (e.scaleHeight != null) '${e.scaleHeight}p',
      if (e.fps != null) '${e.fps!.toInt()} fps',
      if (e.speed != 1) '${e.speed}× speed',
      if (e.mute) 'Muted' else if (e.volume != 1) 'Volume ${(e.volume * 100).round()}%',
      if (e.deinterlace) 'Deinterlace',
    ];
    return parts.isEmpty ? 'No edits — full video' : parts.join(' · ');
  }

  // ---------------- Export
  Widget _exportTab(ThemeData t) {
    final c = AppScope.of(context);
    final e = exportEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _errorBanner(t),
        SectionCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: t.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text('${_editSummary()}\nOutput length ${formatClock(e.outputDuration(duration), millis: true)}', style: t.textTheme.bodySmall)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ConvertOptionsPanel(
          options: c.settings.convert,
          trimmed: isTrimmed,
          hasEdits: e.needsVideoFilter,
          onChanged: (o) => c.updateSettings(c.settings.copyWith(convert: o)),
        ),
      ],
    );
  }

  // ---------------- GIF
  Widget _gifTab(ThemeData t) {
    final c = AppScope.of(context);
    final g = c.settings.gif;
    void set(GifOptions n) => c.updateSettings(c.settings.copyWith(gif: n));
    final clip = exportEdit.outputDuration(duration);
    final outAspect = (cropEnabled && crop != null ? crop!.width / crop!.height : srcW / srcH);
    final est = g.estimateBytes(clip: clip, aspect: edit.rotation % 180 == 90 ? 1 / outAspect : outAspect);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _errorBanner(t),
        Text(
          'Uses the selected range and adjustments (crop, rotate, speed). A two-pass palette gives smooth, high-quality GIFs.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        if (c.caps.animatedFormats.length > 1)
          SegmentedButton<AnimatedFormat>(
            segments: [for (final f in AnimatedFormat.values.where(c.caps.animatedFormats.contains)) ButtonSegment(value: f, label: Text(f.label))],
            selected: {g.format},
            onSelectionChanged: (s) => set(g.copyWith(format: s.first)),
          ),
        const SizedBox(height: 14),
        Field(
          label: 'Frame rate: ${g.fps} fps',
          child: Slider(
            value: g.fps.toDouble(),
            min: 5,
            max: 50,
            divisions: 45,
            label: '${g.fps}',
            onChanged: (v) => set(g.copyWith(fps: v.round())),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Field(
                label: 'Width',
                child: Choice<int>(
                  value: g.width,
                  items: const [240, 320, 480, 640, 800, 1080, -1],
                  label: (v) => v <= 0 ? 'Source' : '$v px',
                  onChanged: (v) => set(g.copyWith(width: v)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (g.format == AnimatedFormat.gif)
              Expanded(
                child: Field(
                  label: 'Colors',
                  child: Choice<int>(
                    value: g.maxColors,
                    items: const [32, 64, 128, 256],
                    label: (v) => '$v',
                    onChanged: (v) => set(g.copyWith(maxColors: v)),
                  ),
                ),
              ),
          ],
        ),
        if (g.format == AnimatedFormat.gif) ...[
          const SizedBox(height: 12),
          Field(
            label: 'Dithering',
            child: Choice<GifDither>(
              value: g.dither,
              items: GifDither.values,
              label: (v) => v.label,
              onChanged: (v) => set(g.copyWith(dither: v)),
            ),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Loop forever', style: TextStyle(fontSize: 13.5)),
          value: g.loop,
          onChanged: (v) => set(g.copyWith(loop: v)),
        ),
        const SizedBox(height: 6),
        Text(
          'Clip ${formatClock(clip, millis: true)} · estimated ~${formatBytes(est)}',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
        if (clip > const Duration(seconds: 30))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Tip: GIFs over 30 s get very large. Trim the range or lower fps/width.',
              style: t.textTheme.bodySmall?.copyWith(color: AppTokens.of(context).textWarning),
            ),
          ),
      ],
    );
  }

  // ---------------- Snapshot
  Widget _snapshotTab(ThemeData t) {
    final c = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Field(
          label: 'Image format',
          child: Choice<SnapshotFormat>(
            value: c.settings.snapshotFormat,
            items: SnapshotFormat.values.where(c.caps.snapshotFormats.contains).toList(),
            label: (v) => v.label,
            onChanged: (v) => c.updateSettings(c.settings.copyWith(snapshotFormat: v)),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Apply crop / rotate / flip', style: TextStyle(fontSize: 13.5)),
          subtitle: const Text('Off = untouched full-resolution frame'),
          value: snapshotApplyEdits,
          onChanged: (v) => setState(() => snapshotApplyEdits = v),
        ),
        const SizedBox(height: 6),
        Text('Shortcut: S · frame-step with ← → for the exact frame', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 20),
        _header(t, Icons.burst_mode_outlined, 'Export frame sequence'),
        Field(
          label: 'One frame every ${frameEverySeconds.toStringAsFixed(frameEverySeconds < 1 ? 2 : 1)} s (selected range)',
          child: Slider(
            value: frameEverySeconds,
            min: 0.1,
            max: 30,
            divisions: 299,
            onChanged: (v) => setState(() => frameEverySeconds = (v * 10).round() / 10),
          ),
        ),
        Text('≈ ${((end - start).inMilliseconds / 1000 / frameEverySeconds).ceil()} images', style: t.textTheme.bodySmall),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            final job = c.frames(
              widget.item,
              Duration(milliseconds: (frameEverySeconds * 1000).round()),
              edit: snapshotApplyEdits ? exportEdit : EditSpec(trim: exportEdit.trim),
            );
            _snack('Exporting frames to ${job.outputPath.split('\\').last}', job: job);
          },
          icon: const Icon(Icons.collections_outlined, size: 18),
          label: const Text('Export frames'),
        ),
        // The controller does not forward queue changes: listen to the queue so
        // new captures and their done/failed states show up immediately.
        ListenableBuilder(listenable: c.queue, builder: (context, _) => _recentSnapshots(t, c)),
      ],
    );
  }

  Widget _recentSnapshots(ThemeData t, AppController c) {
    final recent = c.queue.jobs.where((j) => j.kind == JobKind.snapshot && j.inputPaths.first == widget.item.path).toList().reversed.take(8).toList();
    if (recent.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        _header(t, Icons.photo_library_outlined, 'Recent snapshots'),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 16 / 10,
          children: [
            for (final j in recent)
              Tooltip(
                message: j.status == JobStatus.done ? 'Open ${j.outputPath.split('\\').last}' : j.message,
                child: InkWell(
                  onTap: j.status == JobStatus.done ? () => AppScope.read(context).openOutput(j.outputPath) : null,
                  borderRadius: BorderRadius.circular(6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      color: t.colorScheme.surfaceContainerHighest,
                      child: j.status == JobStatus.done && File(j.outputPath).existsSync()
                          ? Image.file(File(j.outputPath), fit: BoxFit.cover, cacheWidth: 320)
                          : Center(
                              child: j.status == JobStatus.failed
                                  ? Icon(Icons.error_outline, color: t.colorScheme.error)
                                  : const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ---------------- Audio
  Widget _audioTab(ThemeData t) {
    final c = AppScope.of(context);
    final hasAudio = widget.item.info!.hasAudio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasAudio)
          const EmptyState(icon: Icons.music_off_outlined, title: 'No audio track', message: 'This video has no audio to extract.')
        else ...[
          Text(
            'Saves the audio of the selected range. Speed and volume adjustments are applied unless you copy the original stream.',
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          Field(
            label: 'Format',
            child: Choice<AudioExportFormat>(
              value: c.settings.audioFormat,
              items: AudioExportFormat.values.where(c.caps.audioFormats.contains).toList(),
              label: (v) => v.label,
              onChanged: (v) => c.updateSettings(c.settings.copyWith(audioFormat: v)),
            ),
          ),
          const SizedBox(height: 12),
          Field(
            label: 'Bitrate',
            child: Choice<int>(
              value: c.settings.audioBitrateKbps,
              items: const [96, 128, 160, 192, 256, 320],
              label: (v) => '$v kbps',
              onChanged: !c.caps.audioBitrate || const {AudioExportFormat.wav, AudioExportFormat.flac, AudioExportFormat.copy}.contains(c.settings.audioFormat)
                  ? null
                  : (v) => c.updateSettings(c.settings.copyWith(audioBitrateKbps: v)),
            ),
          ),
        ],
      ],
    );
  }
}

class _TimeBox extends StatefulWidget {
  const _TimeBox({required this.label, required this.value, required this.onSubmitted, this.width = 128});
  final String label;
  final double? width;
  final Duration value;
  final ValueChanged<Duration> onSubmitted;
  @override
  State<_TimeBox> createState() => _TimeBoxState();
}

class _TimeBoxState extends State<_TimeBox> {
  late final TextEditingController _ctl = TextEditingController(text: formatClock(widget.value, millis: true));
  final _focus = FocusNode();
  bool _invalid = false;

  @override
  void didUpdateWidget(_TimeBox old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.value != widget.value) _ctl.text = formatClock(widget.value, millis: true);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final d = parseClock(_ctl.text);
    setState(() => _invalid = d == null);
    if (d != null) widget.onSubmitted(d);
    _ctl.text = formatClock(d ?? widget.value, millis: true);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: TextField(
      controller: _ctl,
      focusNode: _focus,
      style: const TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]),
      decoration: InputDecoration(prefixText: '${widget.label}  ', errorText: _invalid ? 'Invalid' : null, isDense: true),
      onSubmitted: (_) => _commit(),
      onTapOutside: (_) {
        if (_focus.hasFocus) {
          _commit();
          _focus.unfocus();
        }
      },
    ),
  );
}
