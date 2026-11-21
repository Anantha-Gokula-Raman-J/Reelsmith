import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Playback surface used by the editor preview and the Player page.
/// Abstracted so widget tests can drive both with a fake instead of
/// libmpv (Windows) or ExoPlayer (Android).
abstract class PreviewPlayer {
  Stream<Duration> get positionStream;
  Stream<bool> get playingStream;
  Stream<Duration> get durationStream;

  /// Display size of the video (rotation applied); [Size.zero] until known.
  Stream<Size> get videoSizeStream;

  /// Fires each time playback reaches the end (not while looping).
  Stream<void> get completedStream;

  /// Playback errors as user-readable text.
  Stream<String> get errorStream;

  Duration get position;
  Duration get duration;
  bool get playing;
  Size get videoSize;

  Future<void> open(String path);
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();

  /// [fast] snaps to the nearest key frame (scrubbing); otherwise exact.
  Future<void> seek(Duration to, {bool fast = false});
  Future<void> setVolume(double percent); // 0..100
  Future<void> setRate(double rate);
  Future<void> setLooping(bool loop);
  Widget buildView(BuildContext context, {BoxFit fit = BoxFit.contain});
  Future<void> dispose();
}

typedef PreviewPlayerFactory = PreviewPlayer Function();

class MediaKitPreviewPlayer implements PreviewPlayer {
  MediaKitPreviewPlayer() {
    _controller = VideoController(_player, configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true));
    _subs.addAll([_player.stream.width.listen((_) => _emitSize()), _player.stream.height.listen((_) => _emitSize())]);
  }

  final Player _player = Player(
    configuration: const PlayerConfiguration(title: 'Reelsmith player', bufferSize: 32 * 1024 * 1024),
  );
  late final VideoController _controller;
  final _size = StreamController<Size>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];

  void _emitSize() {
    final s = videoSize;
    if (s != Size.zero && !_size.isClosed) _size.add(s);
  }

  @override
  Stream<Duration> get positionStream => _player.stream.position;
  @override
  Stream<bool> get playingStream => _player.stream.playing;
  @override
  Stream<Duration> get durationStream => _player.stream.duration;
  @override
  Stream<Size> get videoSizeStream => _size.stream;
  @override
  Stream<void> get completedStream => _player.stream.completed.where((c) => c);
  @override
  Stream<String> get errorStream => _player.stream.error.map((e) => "Can't play this file ($e)");
  @override
  Duration get position => _player.state.position;
  @override
  Duration get duration => _player.state.duration;
  @override
  bool get playing => _player.state.playing;
  @override
  Size get videoSize {
    final w = _player.state.width, h = _player.state.height;
    return (w == null || h == null || w == 0 || h == 0) ? Size.zero : Size(w.toDouble(), h.toDouble());
  }

  @override
  Future<void> open(String path) => _player.open(Media(path), play: false);
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> playOrPause() => _player.playOrPause();
  @override
  Future<void> seek(Duration to, {bool fast = false}) => _player.seek(to);
  @override
  Future<void> setVolume(double percent) => _player.setVolume(percent.clamp(0, 100));
  @override
  Future<void> setRate(double rate) => _player.setRate(rate);
  @override
  Future<void> setLooping(bool loop) => _player.setPlaylistMode(loop ? PlaylistMode.single : PlaylistMode.none);

  @override
  Widget buildView(BuildContext context, {BoxFit fit = BoxFit.contain}) =>
      Video(controller: _controller, controls: NoVideoControls, fill: Colors.black, fit: fit);

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _size.close();
    await _player.dispose();
  }
}
