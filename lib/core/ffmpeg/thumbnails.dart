import 'dart:async';
import 'dart:io';

import '../util/path_utils.dart';
import 'command_builder.dart';
import 'process_timeout.dart';

/// Generates and caches small JPEG frames for posters and the timeline
/// filmstrip. Cache key = path + size + mtime, so edited files refresh.
class ThumbnailService {
  ThumbnailService({required this.ffmpegPath, required this.cacheDir, this.maxParallel = 3});

  final String ffmpegPath;
  final String cacheDir;
  final int maxParallel;
  final _inflight = <String, Future<String?>>{};
  int _running = 0;
  final _waiters = <Completer<void>>[];

  String _key(String path) {
    final f = File(path);
    final stat = f.existsSync() ? f.statSync() : null;
    final raw = '${path.toLowerCase()}|${stat?.size}|${stat?.modified.millisecondsSinceEpoch}';
    // FNV-1a 32-bit: stable, dependency-free, good enough for a cache key.
    var h = 0x811c9dc5;
    for (final c in raw.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  Future<void> _acquire() async {
    if (_running < maxParallel) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _waiters.add(c);
    await c.future;
    _running++;
  }

  void _release() {
    _running--;
    if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
  }

  Future<String?> frame(String input, Duration at, {int height = 90}) {
    final out = joinPath(cacheDir, '${_key(input)}_${at.inMilliseconds}_$height.jpg');
    if (File(out).existsSync()) return Future.value(out);
    return _inflight.putIfAbsent(out, () async {
      await _acquire();
      try {
        Directory(cacheDir).createSync(recursive: true);
        final args = const CommandBuilder().thumbnail(input: input, at: at, height: height, output: out);
        // A timeout kills ffmpeg instead of leaving it running.
        final r = await runWithTimeout(ffmpegPath, args, timeout: const Duration(seconds: 20));
        return r.exitCode == 0 && File(out).existsSync() ? out : null;
      } catch (_) {
        return null;
      } finally {
        _release();
        _inflight.remove(out);
      }
    });
  }

  /// Evenly spaced frames across [duration] (centre of each slot).
  Future<List<String?>> strip(String input, Duration duration, int count, {int height = 72}) {
    if (duration <= Duration.zero || count <= 0) return Future.value(const []);
    final slot = duration.inMicroseconds / count;
    return Future.wait(List.generate(count, (i) => frame(input, Duration(microseconds: (slot * (i + 0.5)).round()), height: height)));
  }
}
