import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../core/jobs/job.dart';
import '../../core/models/edit_spec.dart';
import '../../core/models/options.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';
import '../convert/convert_options_panel.dart';
import '../library/library_page.dart' show mediaSummary;
import 'crop_overlay.dart';
import 'preview_player.dart';
import 'trim_timeline.dart';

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

class EditorViewState extends State<EditorView> {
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
    position.dispose();
    _focus.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------------------
  // Actions
  // --------------------------------------------------------------------------

  Future<void> seek(Duration to) async {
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

  void snapshot() {
    final c = AppScope.read(context);
    final job = c.snapshot(widget.item, position.value, edit: snapshotApplyEdits ? exportEdit : EditSpec.empty);
    _snack('Snapshot at ${formatClock(position.value, millis: true)} → ${job.outputPath.split('\\').last}', job: job);
  }

  List<String> get validationErrors => exportEdit.validate(duration: duration, srcWidth: srcW, srcHeight: srcH);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    // Don't steal keys while typing in a text field.
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _focus && primary.context?.widget is EditableText) return KeyEventResult.ignored;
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

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    if (isCompact(context)) return Focus(focusNode: _focus, onKeyEvent: _onKey, child: _buildCompact(t));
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
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            IconButton(tooltip: 'Back to media', onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.arrow_back_rounded)),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(widget.item.name, style: t.textTheme.titleMedium, overflow: TextOverflow.ellipsis),
                                  Text(
                                    mediaSummary(widget.item.info!),
                                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(child: _buildPreview(t)),
                        const SizedBox(height: 12),
                        _buildTransport(t),
                        const SizedBox(height: 10),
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
                        const SizedBox(height: 8),
                        _buildTrimRow(t),
                      ],
                    ),
                  ),
                ),
              ),
              VerticalDivider(width: 1, color: t.colorScheme.outlineVariant),
              SizedBox(width: panelWidth, child: _buildPanel(t)),
            ],
          );
        },
      ),
    );
  }

  /// Phone layout: preview (max ~36% of the height), transport, timeline and
  /// trim controls on top; the tool tabs fill the rest and scroll.
  Widget _buildCompact(ThemeData t) {
    final c = AppScope.of(context);
    final h = MediaQuery.sizeOf(context).height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
          child: Row(
            children: [
              IconButton(tooltip: 'Back to media', onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.arrow_back_rounded)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.item.name, style: t.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      mediaSummary(widget.item.info!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: SizedBox(height: (h * 0.32).clamp(160.0, 420.0), child: _buildPreview(t)),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: _buildTransport(t)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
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
        Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 0), child: _buildTrimRow(t)),
        const Divider(height: 1),
        Expanded(child: _buildPanel(t)),
      ],
    );
  }

  Widget _buildPreview(ThemeData t) {
    final aspect = srcW / srcH;
    return Container(
      decoration: BoxDecoration(color: Colors.black, borderRadius: Radii.containerAll),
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

  Widget _buildTransport(ThemeData t) {
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 760;
        return Row(
          children: [
            IconButton(tooltip: 'Previous frame (←)', onPressed: () => step(-1), icon: const Icon(Icons.skip_previous_rounded)),
            IconButton.filled(
              key: const ValueKey('playPause'),
              tooltip: playing ? 'Pause (Space)' : 'Play (Space)',
              onPressed: togglePlay,
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            IconButton(tooltip: 'Next frame (→)', onPressed: () => step(1), icon: const Icon(Icons.skip_next_rounded)),
            const SizedBox(width: 10),
            Expanded(
              child: ValueListenableBuilder<Duration>(
                valueListenable: position,
                builder: (_, p, _) => Text(
                  compact ? '${formatClock(p)} / ${formatClock(duration)}' : '${formatClock(p, millis: true)} / ${formatClock(duration, millis: true)}',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: t.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            IconButton(
              tooltip: loopSelection ? 'Looping the selected range' : 'Loop the selected range',
              isSelected: loopSelection,
              onPressed: () => setState(() => loopSelection = !loopSelection),
              icon: const Icon(Icons.repeat_rounded),
              selectedIcon: Icon(Icons.repeat_on_rounded, color: t.colorScheme.primary),
            ),
            IconButton(
              tooltip: previewMuted ? 'Unmute preview' : 'Mute preview',
              onPressed: () {
                setState(() => previewMuted = !previewMuted);
                _player.setVolume(previewMuted ? 0 : 100);
              },
              icon: Icon(previewMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
            ),
            const SizedBox(width: 4),
            if (compact)
              IconButton.filledTonal(
                key: const ValueKey('snapshotButton'),
                tooltip: 'Snapshot (S)',
                onPressed: snapshot,
                icon: const Icon(Icons.photo_camera_outlined),
              )
            else
              FilledButton.tonalIcon(
                key: const ValueKey('snapshotButton'),
                onPressed: snapshot,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text('Snapshot (S)'),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTrimRow(ThemeData t) {
    final len = end - start;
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
                  Text(
                    'Clip ${formatClock(len, millis: true)}',
                    style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                  const Spacer(),
                  if (isTrimmed) TextButton.icon(onPressed: resetTrim, icon: const Icon(Icons.restart_alt_rounded, size: 18), label: const Text('Reset')),
                ],
              ),
            ],
          );
        }
        return Row(
          children: [
            setBtn('Set in (I)', Icons.first_page_rounded, () => setIn()),
            const SizedBox(width: 8),
            _TimeBox(label: 'In', value: start, onSubmitted: (d) => setIn(d)),
            const SizedBox(width: 8),
            _TimeBox(label: 'Out', value: end, onSubmitted: (d) => setOut(d)),
            const SizedBox(width: 8),
            setBtn('Set out (O)', Icons.last_page_rounded, () => setOut()),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Clip ${formatClock(len, millis: true)}',
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            if (isTrimmed) IconButton(tooltip: 'Reset trim', onPressed: resetTrim, icon: const Icon(Icons.restart_alt_rounded, size: 18)),
          ],
        );
      },
    );
  }

  Widget _buildPanel(ThemeData t) {
    return DefaultTabController(
      length: 5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: EdgeInsets.symmetric(horizontal: 12),
            tabs: [
              Tab(icon: Icon(Icons.tune_rounded, size: 18), text: 'Adjust', iconMargin: EdgeInsets.only(bottom: 2)),
              Tab(icon: Icon(Icons.movie_creation_outlined, size: 18), text: 'Export', iconMargin: EdgeInsets.only(bottom: 2)),
              Tab(icon: Icon(Icons.gif_box_outlined, size: 18), text: 'GIF', iconMargin: EdgeInsets.only(bottom: 2)),
              Tab(icon: Icon(Icons.photo_camera_outlined, size: 18), text: 'Snapshot', iconMargin: EdgeInsets.only(bottom: 2)),
              Tab(icon: Icon(Icons.music_note_outlined, size: 18), text: 'Audio', iconMargin: EdgeInsets.only(bottom: 2)),
            ],
          ),
          Expanded(
            child: TabBarView(children: [_scroll(_adjustTab(t)), _scroll(_exportTab(t)), _scroll(_gifTab(t)), _scroll(_snapshotTab(t)), _scroll(_audioTab(t))]),
          ),
        ],
      ),
    );
  }

  Widget _scroll(Widget child) => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 16, 18, 24), child: child);

  Widget _errorBanner(ThemeData t) {
    final errs = validationErrors;
    if (errs.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: t.colorScheme.errorContainer, borderRadius: BorderRadius.circular(8)),
      child: Text(errs.join('\n'), style: TextStyle(color: t.colorScheme.onErrorContainer, fontSize: 12.5)),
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
        OutlinedButton.icon(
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
        Icon(icon, size: 18, color: t.colorScheme.primary),
        const SizedBox(width: 8),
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
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('exportClip'),
          onPressed: validationErrors.isNotEmpty
              ? null
              : () {
                  final job = c.convert([widget.item], edit: e).first;
                  _snack(job.status.isFinished ? job.message : 'Exporting ${job.outputPath.split('\\').last}', job: job);
                },
          icon: const Icon(Icons.movie_creation_rounded, size: 18),
          label: Text(isTrimmed ? 'Export clip' : 'Export video'),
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
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('createGif'),
          onPressed: validationErrors.isNotEmpty
              ? null
              : () {
                  final job = c.animated(widget.item, edit: exportEdit);
                  _snack(job.status.isFinished ? job.message : 'Creating ${job.outputPath.split('\\').last}', job: job);
                },
          icon: const Icon(Icons.gif_rounded),
          label: Text('Create ${g.format == AnimatedFormat.gif ? 'GIF' : 'WebP'}'),
        ),
      ],
    );
  }

  // ---------------- Snapshot
  Widget _snapshotTab(ThemeData t) {
    final c = AppScope.of(context);
    final recent = c.queue.jobs.where((j) => j.kind == JobKind.snapshot && j.inputPaths.first == widget.item.path).toList().reversed.take(8).toList();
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
        const SizedBox(height: 8),
        FilledButton.icon(onPressed: snapshot, icon: const Icon(Icons.photo_camera_rounded, size: 18), label: const Text('Capture current frame')),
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
        if (recent.isNotEmpty) ...[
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
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: validationErrors.isNotEmpty
                ? null
                : () {
                    final job = c.extractAudio([widget.item], edit: exportEdit).first;
                    _snack(job.status.isFinished ? job.message : 'Extracting audio → ${job.outputPath.split('\\').last}', job: job);
                  },
            icon: const Icon(Icons.library_music_outlined, size: 18),
            label: const Text('Extract audio'),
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
