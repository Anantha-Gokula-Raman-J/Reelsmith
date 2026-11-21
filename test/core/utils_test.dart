import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/util/path_utils.dart';
import 'package:reelsmith/core/util/time_format.dart';

void main() {
  group('time_format', () {
    test('formatClock omits hours when zero and pads', () {
      expect(formatClock(const Duration(minutes: 3, seconds: 7)), '03:07');
      expect(formatClock(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
      expect(formatClock(const Duration(seconds: 1, milliseconds: 5), millis: true), '00:01.005');
    });

    test('ffmpegTimestamp is locale independent and clamps negatives', () {
      expect(ffmpegTimestamp(const Duration(seconds: 12, milliseconds: 345)), '12.345');
      expect(ffmpegTimestamp(const Duration(milliseconds: 5)), '0.005');
      expect(ffmpegTimestamp(const Duration(seconds: -3)), '0.000');
      expect(ffmpegTimestamp(const Duration(hours: 2)), '7200.000');
    });

    test('parseClock accepts h:m:s, m:s, seconds, comma decimals', () {
      expect(parseClock('01:02:03.5'), const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 500));
      expect(parseClock('2:30'), const Duration(minutes: 2, seconds: 30));
      expect(parseClock('90'), const Duration(seconds: 90));
      expect(parseClock('1,25'), const Duration(milliseconds: 1250));
    });

    test('parseClock rejects junk instead of throwing', () {
      for (final bad in ['', 'abc', '1:2:3:4', '-5', '1:-2', 'NaN', 'Infinity']) {
        expect(parseClock(bad), isNull, reason: bad);
      }
    });

    test('formatBytes uses binary units', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1536), '1.50 KB');
      expect(formatBytes(1024 * 1024 * 150), '150 MB');
      expect(formatBytes(-1), '—');
    });

    test('formatEta', () {
      expect(formatEta(const Duration(seconds: 42)), '42s');
      expect(formatEta(const Duration(minutes: 3, seconds: 5)), '3m 05s');
      expect(formatEta(const Duration(hours: 1, minutes: 4)), '1h 04m');
    });

    test('clampDuration handles inverted bounds', () {
      expect(clampDuration(const Duration(seconds: 5), Duration.zero, const Duration(seconds: 3)), const Duration(seconds: 3));
      expect(clampDuration(const Duration(seconds: 5), const Duration(seconds: 6), const Duration(seconds: 3)), const Duration(seconds: 6));
    });
  });

  group('path_utils', () {
    test('name helpers', () {
      expect(fileName(r'C:\Videos\clip.final.mp4'), 'clip.final.mp4');
      expect(baseName(r'C:\Videos\clip.final.mp4'), 'clip.final');
      expect(baseName(r'C:\Videos\.hidden'), '.hidden');
      expect(extensionOf('C:/a/B.MKV'), 'mkv');
      expect(extensionOf(r'C:\a\noext'), '');
      expect(dirName(r'C:\Videos\a.mp4'), r'C:\Videos');
      expect(dirName(r'C:\a.mp4'), r'C:\');
      expect(joinPath(r'C:\Videos\', 'x.mp4'), r'C:\Videos\x.mp4');
      expect(joinPath('C:/Videos', 'x.mp4'), r'C:\Videos\x.mp4');
    });

    test('isVideoPath is case-insensitive', () {
      expect(isVideoPath(r'D:\rec\Show.TS'), isTrue);
      expect(isVideoPath(r'D:\rec\notes.txt'), isFalse);
    });

    test('sanitizeFileName strips reserved characters and device names', () {
      expect(sanitizeFileName('a<b>c:d"e/f\\g|h?i*j'), 'a_b_c_d_e_f_g_h_i_j');
      expect(sanitizeFileName('CON'), '_CON');
      expect(sanitizeFileName('nul.txt'), '_nul.txt');
      expect(sanitizeFileName('trailing. . '), 'trailing');
      expect(sanitizeFileName('   '), 'output');
      expect(sanitizeFileName('x' * 400).length, 150);
      expect(sanitizeFileName('Tom & Jerry – 100% 🎬'), 'Tom & Jerry – 100% 🎬');
    });

    test('uniquePath appends (n) and honours reserved paths case-insensitively', () {
      final existing = {r'c:\out\a.mp4', r'c:\out\a (2).mp4'};
      bool exists(String p) => existing.contains(p.toLowerCase());
      expect(uniquePath(r'C:\out\b.mp4', exists: exists), r'C:\out\b.mp4');
      expect(uniquePath(r'C:\out\a.mp4', exists: exists), r'C:\out\a (3).mp4');
      expect(uniquePath(r'C:\out\b.mp4', reserved: {r'C:\OUT\B.MP4'}, exists: exists), r'C:\out\b (2).mp4');
    });

    test('samePath ignores case, slash style and trailing separators', () {
      expect(samePath(r'C:\Videos\A.mp4', 'c:/videos/a.MP4'), isTrue);
      expect(samePath(r'C:\Videos\', r'c:\videos'), isTrue);
      expect(samePath(r'C:\Videos\a.mp4', r'C:\Videos\b.mp4'), isFalse);
    });

    test('longPathSafe prefixes only long paths', () {
      expect(longPathSafe(r'C:\short.mp4'), r'C:\short.mp4');
      final long = 'C:\\${'d' * 260}\\x.mp4';
      expect(longPathSafe(long), startsWith(r'\\?\C:\'));
      expect(longPathSafe('\\\\server\\share\\${'d' * 260}'), startsWith(r'\\?\UNC\server'));
    });
  });
}
