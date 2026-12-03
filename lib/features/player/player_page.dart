import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';
import '../editor/preview_player.dart';
import '../library/library_page.dart' show MediaPoster, mediaSummary;

/// Playback speeds offered in the speed menu.
const playerSpeeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// Full video player for library items — ExoPlayer on Android, libmpv on
/// Windows, both through [PreviewPlayer]. Overlay controls auto-hide while
/// playing; playlist = the media library; keyboard + touch gestures;
/// in-app fullscreen (immersive + landscape on Android, window fullscreen on
/// Windows). Also the target of "Open with Reelsmith".
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, this.onAddFiles});
  final VoidCallback? onAddFiles;

  @override
  State<PlayerPage> createState() => PlayerPageState();
}

@visibleForTesting
class PlayerPageState extends State<PlayerPage> {
  PreviewPlayer? _player;
  final _subs = <StreamSubscription<Object?>>[];
  final _focus = FocusNode(debugLabel: 'player');
  String? _openedPath;

  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  Size _videoSize = Size.zero;
  String? _error;

  double? _scrub; // fraction while the user drags the seek bar
  double _volume = 100;
  double _volumeBeforeMute = 100;
  double _rate = 1;
  bool _loop = false;
  bool _autoNext = true;
  BoxFit _fit = BoxFit.contain;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  bool _fullscreen = false;
  OverlayEntry? _fsEntry;
  String? _flash; // transient feedback ("+10 s", "Speed 1.5×")
  Timer? _flashTimer;

  PreviewPlayer get player => _player!;
  bool get isFullscreen => _fullscreen;
  Duration get position => _pos;
  Size get videoSize => _videoSize;
  bool get isPlaying => _playing;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_player == null) {
      final p = AppScope.players(context)();
      _player = p;
      _subs.addAll([
        p.positionStream.listen((v) => _set(() => _pos = v)),
        p.durationStream.listen((v) => _set(() => _dur = v)),
        p.playingStream.listen((v) {
          _set(() => _playing = v);
          _armHide();
        }),
        p.videoSizeStream.listen((v) => _set(() => _videoSize = v)),
        p.errorStream.listen((v) => _set(() => _error = v)),
        p.completedStream.listen((_) => _onCompleted()),
      ]);
      // Take keyboard focus from the shell so shortcuts work right away.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _set(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
    _fsEntry?.markNeedsBuild();
  }

  /// Opens [item] if it isn't the one already loaded; starts playback.
  void _sync(LibraryItem? item) {
    if (item == null || item.path == _openedPath) return;
    _openedPath = item.path;
    _pos = Duration.zero;
    _dur = item.info?.duration ?? Duration.zero;
    _videoSize = Size.zero;
    _error = null;
    _scrub = null;
    final p = player;
    // After the frame: never call into the player during build.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await p.open(item.path);
      await p.setVolume(_volume);
      await p.setRate(_rate);
      await p.setLooping(_loop);
      await p.play();
    });
  }

  void _onCompleted() {
    final c = AppScope.read(context);
    if (!_autoNext || _loop) return;
    final list = c.playlist;
    final cur = c.currentPlayerItem;
    if (cur == null || list.length < 2 || list.last == cur) return;
    c.playerStep(1);
  }

  // ---------------------------------------------------------------------------
  // Controls
  // ---------------------------------------------------------------------------

  Future<void> togglePlay() async {
    await player.playOrPause();
    _poke();
  }

  Future<void> seekBy(Duration d) async {
    final target = _clampPos(_pos + d);
    await player.seek(target);
    _showFlash('${d.isNegative ? '−' : '+'}${d.inSeconds.abs()} s');
  }

  Duration _clampPos(Duration d) {
    if (d < Duration.zero) return Duration.zero;
    if (_dur > Duration.zero && d > _dur) return _dur;
    return d;
  }

  Future<void> setVolume(double v) async {
    _set(() => _volume = v.clamp(0, 100));
    await player.setVolume(_volume);
  }

  Future<void> toggleMute() async {
    if (_volume > 0) {
      _volumeBeforeMute = _volume;
      await setVolume(0);
      _showFlash('Muted');
    } else {
      await setVolume(_volumeBeforeMute == 0 ? 100 : _volumeBeforeMute);
      _showFlash('Volume ${_volume.round()}%');
    }
  }

  Future<void> setRate(double r) async {
    _set(() => _rate = r);
    await player.setRate(r);
    _showFlash('Speed ${_fmtRate(r)}');
  }

  Future<void> toggleLoop() async {
    _set(() => _loop = !_loop);
    await player.setLooping(_loop);
    _showFlash(_loop ? 'Loop on' : 'Loop off');
  }

  void toggleFit() {
    _set(() => _fit = _fit == BoxFit.contain ? BoxFit.cover : BoxFit.contain);
    _showFlash(_fit == BoxFit.cover ? 'Fill screen' : 'Fit to screen');
  }

  void _showFlash(String text) {
    _set(() => _flash = text);
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 900), () => _set(() => _flash = null));
  }

  /// Shows the controls and restarts the auto-hide timer.
  void _poke() {
    if (!_controlsVisible) _set(() => _controlsVisible = true);
    _armHide();
  }

  void _armHide() {
    _hideTimer?.cancel();
    if (!_playing || _scrub != null) return;
    _hideTimer = Timer(Motion.hideDelay, () {
      if (_playing && _scrub == null) _set(() => _controlsVisible = false);
    });
  }

  Future<void> setFullscreen(bool on) async {
    if (on == _fullscreen) return;
    _set(() => _fullscreen = on);
    if (on) {
      _fsEntry = OverlayEntry(builder: (ctx) => _FullscreenLayer(state: this));
      Overlay.of(context, rootOverlay: true).insert(_fsEntry!);
    } else {
      _fsEntry?.remove();
      _fsEntry = null;
    }
    _focus.requestFocus();
    await _platformFullscreen(on);
  }

  Future<void> _platformFullscreen(bool on) async {
    try {
      if (Platform.isAndroid) {
        await SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
        final landscape = _videoSize == Size.zero || _videoSize.width >= _videoSize.height;
        await SystemChrome.setPreferredOrientations(
          on ? (landscape ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const [DeviceOrientation.portraitUp]) : const [],
        );
      } else if (Platform.isWindows) {
        await windowManager.setFullScreen(on);
      }
    } catch (_) {
      // Window manager / system chrome unavailable (tests): in-app fullscreen still works.
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final c = AppScope.read(context);
    final k = e.logicalKey;
    void Function()? action = switch (k) {
      LogicalKeyboardKey.space || LogicalKeyboardKey.keyK => togglePlay,
      LogicalKeyboardKey.arrowLeft => () => seekBy(const Duration(seconds: -5)),
      LogicalKeyboardKey.arrowRight => () => seekBy(const Duration(seconds: 5)),
      LogicalKeyboardKey.keyJ => () => seekBy(const Duration(seconds: -10)),
      LogicalKeyboardKey.keyL => () => seekBy(const Duration(seconds: 10)),
      LogicalKeyboardKey.arrowUp => () {
        setVolume(_volume + 5);
        _showFlash('Volume ${_volume.round()}%');
      },
      LogicalKeyboardKey.arrowDown => () {
        setVolume(_volume - 5);
        _showFlash('Volume ${_volume.round()}%');
      },
      LogicalKeyboardKey.keyM => toggleMute,
      LogicalKeyboardKey.keyF => () => setFullscreen(!_fullscreen),
      LogicalKeyboardKey.escape => _fullscreen ? () => setFullscreen(false) : null,
      LogicalKeyboardKey.keyN => () => c.playerStep(1),
      LogicalKeyboardKey.keyP => () => c.playerStep(-1),
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    _poke();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _flashTimer?.cancel();
    if (_fullscreen) {
      _fsEntry?.remove();
      unawaited(_platformFullscreen(false));
    }
    for (final s in _subs) {
      s.cancel();
    }
    _focus.dispose();
    unawaited(_player?.dispose());
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final item = c.currentPlayerItem;
    _sync(item);
    if (item == null) {
      return EmptyState(
        icon: Icons.play_circle_outline_rounded,
        title: 'Nothing to play yet',
        message: 'Add videos to your media list and they show up here as a playlist. "Open with Reelsmith" from other apps plays a file directly.',
        action: widget.onAddFiles == null
            ? null
            : FilledButton.icon(
                key: const ValueKey('playerAddVideos'),
                onPressed: widget.onAddFiles,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add videos'),
              ),
      );
    }
    final compact = isCompact(context);
    final content = compact ? _compact(context, c, item) : _desktop(context, c, item);
    return PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullscreen) setFullscreen(false);
      },
      child: Focus(focusNode: _focus, autofocus: true, onKeyEvent: _onKey, child: content),
    );
  }

  Widget _desktop(BuildContext context, AppController c, LibraryItem item) {
    final wide = MediaQuery.sizeOf(context).width >= 1180;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.s8, Space.s6, Space.s6, Space.s6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: item.name,
                  subtitle: item.info == null ? null : mediaSummary(item.info!),
                  actions: [
                    if (item.info?.hasVideo ?? false)
                      OutlinedButton.icon(
                        onPressed: () => c.openInEditor(item),
                        icon: const Icon(Icons.content_cut_rounded, size: 18),
                        label: const Text('Edit'),
                      ),
                  ],
                ),
                const SizedBox(height: Space.s5),
                // Cinematic stage: the dominant element, soft floating shadow.
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(borderRadius: Radii.panelAll, boxShadow: AppTokens.of(context).shadow(Elevation.med)),
                    child: _stageSlot(context),
                  ),
                ),
                const SizedBox(height: Space.s4),
                _ShortcutHints(),
              ],
            ),
          ),
          if (wide) ...[const SizedBox(width: Space.s6), SizedBox(width: 320, child: _Playlist(state: this))],
        ],
      ),
    );
  }

  Widget _compact(BuildContext context, AppController c, LibraryItem item) {
    final aspect = _videoSize == Size.zero ? 16 / 9 : (_videoSize.width / _videoSize.height).clamp(0.56, 2.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s5, Space.s4, Space.s2, Space.s3),
          child: PageHeader(
            title: 'Player',
            subtitle: item.name,
            actions: [
              if (item.info?.hasVideo ?? false) IconButton(tooltip: 'Edit', onPressed: () => c.openInEditor(item), icon: const Icon(Icons.content_cut_rounded)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.s3),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
            child: AspectRatio(
              aspectRatio: aspect.toDouble(),
              child: _stageSlot(context, radius: Radii.containerAll),
            ),
          ),
        ),
        Expanded(child: _Playlist(state: this, compact: true)),
      ],
    );
  }

  /// The video stage in the page, or a placeholder while fullscreen owns it.
  Widget _stageSlot(BuildContext context, {BorderRadius radius = Radii.panelAll}) {
    if (_fullscreen) {
      return ClipRRect(
        borderRadius: radius,
        child: const ColoredBox(
          color: Colors.black,
          child: Center(child: Icon(Icons.fullscreen_rounded, color: Colors.white38, size: 40)),
        ),
      );
    }
    return ClipRRect(
      borderRadius: radius,
      child: _Stage(state: this),
    );
  }
}

String _fmtRate(double r) => '${r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toString()}×';

/// Covers the whole app while fullscreen.
class _FullscreenLayer extends StatelessWidget {
  const _FullscreenLayer({required this.state});
  final PlayerPageState state;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: Material(
      color: Colors.black,
      child: _Stage(state: state),
    ),
  );
}

/// Video + overlay controls + gestures.
class _Stage extends StatelessWidget {
  const _Stage({required this.state});
  final PlayerPageState state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final show = s._controlsVisible || !s._playing;
    final dur = Motion.of(context, Motion.medium);
    return MouseRegion(
      onHover: (_) => s._poke(),
      cursor: show ? SystemMouseCursors.basic : SystemMouseCursors.none,
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          key: const ValueKey('playerStage'),
          fit: StackFit.expand,
          children: [
            // Gestures live on the video layer only, so the control buttons
            // never wait for the double-tap timeout.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (isCompact(context) || s._fullscreen && Platform.isAndroid) {
                  s._set(() => s._controlsVisible = !show);
                  s._armHide();
                } else {
                  s.togglePlay();
                }
              },
              onDoubleTapDown: (d) {
                // Double-tap the left / right third to skip; the middle toggles fullscreen.
                final x = d.localPosition.dx / box.maxWidth;
                if (x < 1 / 3) {
                  s.seekBy(const Duration(seconds: -10));
                } else if (x > 2 / 3) {
                  s.seekBy(const Duration(seconds: 10));
                } else {
                  s.setFullscreen(!s._fullscreen);
                }
              },
              onDoubleTap: () {},
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.black),
                  s.player.buildView(context, fit: s._fit),
                  if (s._error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(Space.s6),
                        child: Text(
                          s._error!,
                          key: const ValueKey('playerError'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Transient feedback chip.
            IgnorePointer(
              child: Center(
                child: AnimatedOpacity(
                  opacity: s._flash == null ? 0 : 1,
                  duration: Motion.of(context, Motion.fast),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: Space.s4, vertical: Space.s2),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: Radii.pill),
                    child: Text(
                      s._flash ?? '',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
            // Scrim + controls fade together (no layout jump).
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: show ? 1 : 0,
                duration: dur,
                curve: Motion.ease,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.5, 1],
                      colors: [Colors.transparent, Colors.black.withValues(alpha: .6)],
                    ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: IgnorePointer(
                ignoring: !show,
                child: AnimatedOpacity(
                  opacity: show ? 1 : 0,
                  duration: dur,
                  curve: Motion.ease,
                  child: _Controls(state: s, compact: box.maxWidth < 560),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom control bar over a scrim. Always light-on-dark (the video is dark).
class _Controls extends StatelessWidget {
  const _Controls({required this.state, required this.compact});
  final PlayerPageState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final c = AppScope.of(context);
    final hasList = c.playlist.length > 1;
    final total = s._dur;
    final frac = s._scrub ?? (total.inMilliseconds <= 0 ? 0.0 : (s._pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0));
    final shown = s._scrub == null ? s._pos : Duration(milliseconds: (total.inMilliseconds * s._scrub!).round());
    const fg = Colors.white;
    final iconStyle = IconButton.styleFrom(foregroundColor: fg, hoverColor: Colors.white12, highlightColor: Colors.white24);

    Widget btn(String tip, IconData icon, VoidCallback? onTap, {Key? key, bool active = false}) => IconButton(
      key: key,
      tooltip: tip,
      style: iconStyle,
      isSelected: active,
      onPressed: onTap == null
          ? null
          : () {
              onTap();
              s._poke();
            },
      icon: Icon(icon, color: onTap == null ? Colors.white38 : (active ? fg : Colors.white.withValues(alpha: .92))),
    );

    // The stage is always dark: use the dark-theme accent for the progress.
    final accent = AppTokens.darkTokens.accent;
    final seekBar = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: accent,
        inactiveTrackColor: Colors.white24,
        thumbColor: fg,
        overlayColor: accent.withValues(alpha: .25),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: Slider(
        key: const ValueKey('playerSeek'),
        value: frac.toDouble(),
        onChangeStart: (v) {
          s._set(() => s._scrub = v);
          s._hideTimer?.cancel();
        },
        onChanged: (v) {
          s._set(() => s._scrub = v);
          if (total > Duration.zero) s.player.seek(Duration(milliseconds: (total.inMilliseconds * v).round()), fast: true);
        },
        onChangeEnd: (v) async {
          final to = Duration(milliseconds: (total.inMilliseconds * v).round());
          await s.player.seek(to);
          s._set(() => s._scrub = null);
          s._armHide();
        },
      ),
    );

    final time = Text(
      '${formatClock(shown)} / ${formatClock(total)}',
      key: const ValueKey('playerTime'),
      style: const TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w500, fontFeatures: [FontFeature.tabularFigures()]),
    );

    final speedMenu = PopupMenuButton<double>(
      tooltip: 'Playback speed',
      initialValue: s._rate,
      onSelected: s.setRate,
      itemBuilder: (_) => [for (final r in playerSpeeds) PopupMenuItem(value: r, child: Text(r == 1 ? 'Normal' : _fmtRate(r)))],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: Space.s2),
        child: Text(
          _fmtRate(s._rate),
          key: const ValueKey('playerSpeed'),
          style: const TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
    );

    // Floating control panel: dark glass, inset from the stage edges.
    return Padding(
      padding: EdgeInsets.all(compact ? Space.s2 : Space.s3),
      child: Material(
        color: Colors.black.withValues(alpha: .55),
        shape: RoundedRectangleBorder(
          borderRadius: Radii.containerAll,
          side: BorderSide(color: Colors.white.withValues(alpha: .10)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(Space.s2, compact ? Space.s1 : Space.s2, Space.s2, compact ? Space.s1 : Space.s2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Narrow stages: time gets its own line so it never shrinks.
              if (compact)
                Padding(
                  padding: const EdgeInsets.only(left: Space.s3),
                  child: Align(alignment: Alignment.centerLeft, child: time),
                ),
              seekBar,
              Row(
                children: [
                  if (hasList) btn('Previous (P)', Icons.skip_previous_rounded, () => c.playerStep(-1), key: const ValueKey('playerPrev')),
                  if (!compact) btn('Back 10 s (J)', Icons.replay_10_rounded, () => s.seekBy(const Duration(seconds: -10))),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.s1),
                    child: IconButton.filled(
                      key: const ValueKey('playerPlay'),
                      tooltip: s._playing ? 'Pause (Space)' : 'Play (Space)',
                      style: IconButton.styleFrom(
                        backgroundColor: fg,
                        foregroundColor: Colors.black,
                        shape: const CircleBorder(),
                        minimumSize: const Size(40, 40),
                      ),
                      onPressed: () {
                        s.togglePlay();
                        s._poke();
                      },
                      icon: Icon(s._playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                    ),
                  ),
                  if (!compact) btn('Forward 10 s (L)', Icons.forward_10_rounded, () => s.seekBy(const Duration(seconds: 10))),
                  if (hasList) btn('Next (N)', Icons.skip_next_rounded, () => c.playerStep(1), key: const ValueKey('playerNext')),
                  if (!compact) ...[
                    const SizedBox(width: Space.s2),
                    Flexible(
                      child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: time),
                    ),
                  ],
                  const Spacer(),
                  btn(
                    s._volume == 0 ? 'Unmute (M)' : 'Mute (M)',
                    s._volume == 0 ? Icons.volume_off_rounded : (s._volume < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                    s.toggleMute,
                    key: const ValueKey('playerMute'),
                  ),
                  if (!compact)
                    SizedBox(
                      width: 96,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          activeTrackColor: fg,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: fg,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                        ),
                        child: Slider(key: const ValueKey('playerVolume'), value: s._volume / 100, onChanged: (v) => s.setVolume(v * 100)),
                      ),
                    ),
                  speedMenu,
                  btn(
                    s._loop ? 'Loop on' : 'Loop off',
                    s._loop ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                    s.toggleLoop,
                    key: const ValueKey('playerLoop'),
                    active: s._loop,
                  ),
                  if (!compact)
                    btn(s._fit == BoxFit.cover ? 'Fit' : 'Fill', s._fit == BoxFit.cover ? Icons.fit_screen_rounded : Icons.crop_free_rounded, s.toggleFit),
                  btn(
                    s._fullscreen ? 'Exit fullscreen (F)' : 'Fullscreen (F)',
                    s._fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                    () => s.setFullscreen(!s._fullscreen),
                    key: const ValueKey('playerFullscreen'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Up-next list = playable library items.
class _Playlist extends StatelessWidget {
  const _Playlist({required this.state, this.compact = false});
  final PlayerPageState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final list = c.playlist;
    final cur = c.currentPlayerItem;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(compact ? Space.s4 : Space.s4, Space.s4, Space.s2, Space.s2),
      child: Row(
        children: [
          Flexible(
            child: Text('Up next', style: t.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: Space.s2),
          StatusChip(label: '${list.length}'),
          const Spacer(),
          Tooltip(
            message: 'Play the next video when one ends',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Autoplay', style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary)),
                Switch(key: const ValueKey('playerAutoplay'), value: state._autoNext, onChanged: (v) => state._set(() => state._autoNext = v)),
              ],
            ),
          ),
        ],
      ),
    );
    final items = ListView.builder(
      padding: const EdgeInsets.fromLTRB(Space.s2, 0, Space.s2, Space.s3),
      itemCount: list.length,
      itemBuilder: (context, i) {
        final item = list[i];
        final selected = item == cur;
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            color: selected ? k.accentTint.withValues(alpha: k.dark ? .7 : .6) : Colors.transparent,
            borderRadius: Radii.elementAll,
            child: InkWell(
              key: ValueKey('playlist-$i'),
              borderRadius: Radii.elementAll,
              onTap: () => c.openInPlayer(item),
              child: Padding(
                padding: const EdgeInsets.all(Space.s2),
                child: Row(
                  children: [
                    MediaPoster(item: item, width: 96, height: 54),
                    const SizedBox(width: Space.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.bodyMedium?.copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (selected) ...[
                                Icon(state._playing ? Icons.graphic_eq_rounded : Icons.pause_rounded, size: 14, color: k.textAccent),
                                const SizedBox(width: Space.s1),
                                Text(
                                  state._playing ? 'Playing' : 'Paused',
                                  style: t.textTheme.bodySmall?.copyWith(color: k.textAccent, fontWeight: FontWeight.w600),
                                ),
                              ] else
                                Expanded(
                                  child: Text(
                                    item.info == null ? '' : mediaSummary(item.info!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.textTheme.bodySmall,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(child: items),
        ],
      );
    }
    return Surface(
      clip: true,
      color: AppTokens.of(context).muted,
      radius: Radii.panelAll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(child: items),
        ],
      ),
    );
  }
}

class _ShortcutHints extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget hint(String keys, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Kbd(keys),
        const SizedBox(width: 6),
        Text(label, style: t.textTheme.bodySmall),
      ],
    );
    return Wrap(
      spacing: Space.s4,
      runSpacing: Space.s2,
      children: [
        hint('Space', 'Play / pause'),
        hint('← →', '5 s'),
        hint('J L', '10 s'),
        hint('↑ ↓', 'Volume'),
        hint('M', 'Mute'),
        hint('F', 'Fullscreen'),
        hint('N P', 'Next / previous'),
      ],
    );
  }
}
