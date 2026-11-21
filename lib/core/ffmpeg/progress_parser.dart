/// Parser for FFmpeg's `-progress` key=value stream.
///
/// FFmpeg emits blocks like:
/// ```
/// frame=120
/// fps=59.8
/// out_time_us=4000000
/// out_time_ms=4000000      <- historically also microseconds (ffmpeg bug)
/// out_time=00:00:04.000000
/// total_size=1048576
/// speed=1.99x
/// progress=continue        <- block terminator ('end' on the last block)
/// ```
/// Values can be `N/A` (e.g. at start or for stream copy of some inputs).
library;

class ProgressSample {
  const ProgressSample({this.outTime, this.speed, this.fps, this.totalSize, this.frame, this.done = false, this.fraction});
  final Duration? outTime;
  final double? speed;
  final double? fps;
  final int? totalSize;
  final int? frame;
  final bool done;

  /// Direct 0..1 progress from engines that report a fraction (Android
  /// Media3) instead of an output timestamp. Takes precedence over [outTime].
  final double? fraction;
}

class ProgressParser {
  final Map<String, String> _block = {};

  /// Feeds one line; returns a sample when a block terminator is seen.
  ProgressSample? addLine(String rawLine) {
    final line = rawLine.trim();
    final eq = line.indexOf('=');
    if (eq <= 0) return null;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    if (key != 'progress') {
      _block[key] = value;
      return null;
    }
    final sample = ProgressSample(
      outTime: _outTime(),
      speed: _double(_block['speed']?.replaceAll('x', '')),
      fps: _double(_block['fps']),
      totalSize: int.tryParse(_block['total_size'] ?? ''),
      frame: int.tryParse(_block['frame'] ?? ''),
      done: value == 'end',
    );
    _block.clear();
    return sample;
  }

  Duration? _outTime() {
    final us = int.tryParse(_block['out_time_us'] ?? '') ?? int.tryParse(_block['out_time_ms'] ?? '');
    if (us != null && us >= 0) return Duration(microseconds: us);
    final t = _block['out_time'];
    if (t != null) return parseFfmpegClock(t);
    return null;
  }

  static double? _double(String? v) {
    final d = double.tryParse(v ?? '');
    if (d == null || d.isNaN || d.isInfinite || d < 0) return null;
    return d;
  }
}

/// Parses `HH:MM:SS.micro` (also tolerates a leading '-'). Null on junk.
Duration? parseFfmpegClock(String text) {
  final m = RegExp(r'^-?(\d+):(\d{2}):(\d{2})(?:\.(\d+))?$').firstMatch(text.trim());
  if (m == null) return null;
  if (text.trim().startsWith('-')) return Duration.zero;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  final s = int.parse(m.group(3)!);
  final fracText = (m.group(4) ?? '0').padRight(6, '0').substring(0, 6);
  return Duration(hours: h, minutes: min, seconds: s, microseconds: int.parse(fracText));
}

/// Converts a sample to 0..1 progress, held below 1.0 until the process
/// actually exits successfully (the muxer may still be finalizing).
double progressFraction(Duration? outTime, Duration expected) {
  if (outTime == null || expected <= Duration.zero) return 0;
  final f = outTime.inMicroseconds / expected.inMicroseconds;
  if (f.isNaN || f < 0) return 0;
  return f > 0.995 ? 0.995 : f;
}
