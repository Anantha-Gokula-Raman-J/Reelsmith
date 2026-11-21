/// Time helpers shared by the UI and the FFmpeg layer.
///
/// All FFmpeg-facing values use [ffmpegTimestamp] (seconds with millisecond
/// precision, `.` decimal separator regardless of locale) so commands are
/// never affected by the user's regional settings.
library;

/// `HH:MM:SS.mmm` style clock used in the editor (hours omitted when zero).
String formatClock(Duration d, {bool millis = false}) {
  final negative = d.isNegative;
  final abs = negative ? -d : d;
  final h = abs.inHours;
  final m = abs.inMinutes.remainder(60);
  final s = abs.inSeconds.remainder(60);
  final ms = abs.inMilliseconds.remainder(1000);
  final buf = StringBuffer(negative ? '-' : '');
  if (h > 0) buf.write('${h.toString().padLeft(2, '0')}:');
  buf.write('${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}');
  if (millis) buf.write('.${ms.toString().padLeft(3, '0')}');
  return buf.toString();
}

/// Seconds as a string FFmpeg accepts for `-ss` / `-t` (always `.` decimal).
String ffmpegTimestamp(Duration d) {
  final us = d.inMicroseconds < 0 ? 0 : d.inMicroseconds;
  final seconds = us ~/ Duration.microsecondsPerSecond;
  final millis = (us % Duration.microsecondsPerSecond) ~/ 1000;
  return '$seconds.${millis.toString().padLeft(3, '0')}';
}

/// Parses `HH:MM:SS(.fff)`, `MM:SS(.fff)` or plain seconds. Returns null on
/// malformed input instead of throwing (user-typed timecodes).
Duration? parseClock(String input) {
  final text = input.trim().replaceAll(',', '.');
  if (text.isEmpty) return null;
  final parts = text.split(':');
  if (parts.length > 3) return null;
  double total = 0;
  for (final part in parts) {
    final v = double.tryParse(part);
    if (v == null || v < 0 || v.isNaN || v.isInfinite) return null;
    total = total * 60 + v;
  }
  return Duration(microseconds: (total * Duration.microsecondsPerSecond).round());
}

/// Human friendly ETA such as `1h 04m`, `3m 12s`, `42s`.
String formatEta(Duration d) {
  if (d.isNegative) return '—';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  if (m > 0) return '${m}m ${s.toString().padLeft(2, '0')}s';
  return '${s}s';
}

/// Bytes to `12.3 MB` style string (binary units, as Windows Explorer shows).
String formatBytes(int bytes) {
  if (bytes < 0) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  final digits = i == 0 ? 0 : (v >= 100 ? 0 : (v >= 10 ? 1 : 2));
  return '${v.toStringAsFixed(digits)} ${units[i]}';
}

Duration clampDuration(Duration v, Duration min, Duration max) {
  if (max < min) return min;
  if (v < min) return min;
  if (v > max) return max;
  return v;
}
