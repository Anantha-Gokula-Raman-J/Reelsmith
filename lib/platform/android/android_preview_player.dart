import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/editor/preview_player.dart';

const playerChannel = MethodChannel('reelsmith/player');
const playerEvents = EventChannel('reelsmith/player_events');

/// Playback on Android (editor preview and Player page): a native Media3
/// ExoPlayer rendering into a Flutter texture (`ReelsmithPlayer.kt`).
/// Supports content:// URIs, uses hardware decoders and needs no extra
/// native libraries (unlike libmpv).
class AndroidPreviewPlayer implements PreviewPlayer {
  AndroidPreviewPlayer({MethodChannel? channel, Stream<Object?>? events}) : _channel = channel ?? playerChannel {
    _ready = _create(events ?? _sharedEvents);
  }

  static final Stream<Object?> _sharedEvents = playerEvents.receiveBroadcastStream();

  final MethodChannel _channel;
  late final Future<void> _ready;
  int? _id;
  final _textureId = ValueNotifier<int?>(null);
  final _rotation = ValueNotifier<int>(0);
  final _pos = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _size = StreamController<Size>.broadcast();
  final _completed = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  StreamSubscription<Object?>? _sub;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Size _videoSize = Size.zero;
  bool _isPlaying = false;
  bool _ended = false;
  String? _lastError;
  bool _disposed = false;

  Future<void> _create(Stream<Object?> events) async {
    final Map<String, Object?>? r;
    try {
      r = await _channel.invokeMapMethod<String, Object?>('create');
    } on Exception catch (e) {
      // No native player (e.g. decoder/texture failure): report it once on
      // errorStream and turn every later call into a no-op instead of
      // rethrowing from each command (unhandled async errors in the pages).
      final msg = e is PlatformException ? (e.message ?? e.code) : '$e';
      _lastError = msg;
      _errors.add(msg);
      return;
    }
    _id = (r?['id'] as num?)?.toInt();
    _textureId.value = (r?['textureId'] as num?)?.toInt();
    _sub = events.listen((e) {
      if (e is! Map || e['id'] != _id || _disposed) return;
      handleEvent(e);
    });
  }

  /// Applies one native event (public for the channel-contract unit test).
  @visibleForTesting
  void handleEvent(Map<Object?, Object?> e) {
    final pos = Duration(milliseconds: (e['pos'] as num?)?.toInt() ?? 0);
    final dur = Duration(milliseconds: (e['dur'] as num?)?.toInt() ?? 0);
    final playing = e['playing'] == true;
    _position = pos;
    _pos.add(pos);
    if (dur != _duration && dur > Duration.zero) {
      _duration = dur;
      _dur.add(dur);
    }
    if (playing != _isPlaying) {
      _isPlaying = playing;
      _playing.add(playing);
    }
    final rot = (e['rotation'] as num?)?.toInt() ?? 0;
    if (rot != _rotation.value) _rotation.value = rot;
    final w = (e['w'] as num?)?.toDouble() ?? 0, h = (e['h'] as num?)?.toDouble() ?? 0;
    if (w > 0 && h > 0) {
      // Native sends the display size (rotation already applied).
      final size = Size(w, h);
      if (size != _videoSize) {
        _videoSize = size;
        _size.add(size);
      }
    }
    final ended = e['ended'] == true;
    if (ended && !_ended) _completed.add(null);
    _ended = ended;
    final err = e['error'] as String?;
    if (err != null && err != _lastError) _errors.add(err);
    _lastError = err;
  }

  Future<void> _call(String method, [Map<String, Object?> args = const {}]) async {
    await _ready;
    if (_disposed || _id == null) return;
    await _channel.invokeMethod(method, {'id': _id, ...args});
  }

  @override
  Stream<Duration> get positionStream => _pos.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<Duration> get durationStream => _dur.stream;
  @override
  Stream<Size> get videoSizeStream => _size.stream;
  @override
  Stream<void> get completedStream => _completed.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get playing => _isPlaying;
  @override
  Size get videoSize => _videoSize;

  @override
  Future<void> open(String path) {
    _lastError = null;
    _ended = false;
    _videoSize = Size.zero;
    return _call('open', {'uri': path});
  }

  @override
  Future<void> play() => _call('play');
  @override
  Future<void> pause() => _call('pause');
  @override
  Future<void> playOrPause() => _isPlaying ? pause() : play();
  @override
  Future<void> seek(Duration to, {bool fast = false}) {
    _position = to;
    return _call('seek', {'ms': to.inMilliseconds, 'fast': fast});
  }

  @override
  Future<void> setVolume(double percent) => _call('volume', {'value': (percent / 100).clamp(0.0, 1.0)});
  @override
  Future<void> setRate(double rate) => _call('rate', {'value': rate});
  @override
  Future<void> setLooping(bool loop) => _call('loop', {'value': loop});

  @override
  Widget buildView(BuildContext context, {BoxFit fit = BoxFit.contain}) => ColoredBox(
    color: Colors.black,
    child: ValueListenableBuilder<int?>(
      valueListenable: _textureId,
      builder: (_, id, _) => id == null
          ? const SizedBox.expand()
          : StreamBuilder<Size>(
              stream: _size.stream,
              initialData: _videoSize,
              builder: (context, snap) {
                final size = snap.data ?? Size.zero;
                return ValueListenableBuilder<int>(
                  valueListenable: _rotation,
                  // ExoPlayer leaves container rotation to the surface owner.
                  builder: (_, rot, _) {
                    final texture = RotatedBox(
                      quarterTurns: (rot ~/ 90) % 4,
                      child: Texture(textureId: id),
                    );
                    if (size == Size.zero) return texture;
                    // Keep the video's aspect ratio; contain = letterbox, cover = crop to fill.
                    return ClipRect(
                      child: SizedBox.expand(
                        child: FittedBox(
                          fit: fit,
                          child: SizedBox(width: size.width, height: size.height, child: texture),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    ),
  );

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    try {
      await _call('dispose');
    } on PlatformException {
      // Native player already gone: still release the Dart side below.
    }
    _disposed = true;
    await _sub?.cancel();
    await _pos.close();
    await _playing.close();
    await _dur.close();
    await _size.close();
    await _completed.close();
    await _errors.close();
  }
}
