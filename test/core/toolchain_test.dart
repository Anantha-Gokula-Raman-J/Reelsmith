import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/toolchain.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/util/path_utils.dart';

/// Serves fixed bytes per asset key; missing keys throw like rootBundle.
class _Bundle extends CachingAssetBundle {
  _Bundle(this.assets);
  final Map<String, List<int>> assets;
  final loads = <String>[];

  @override
  Future<ByteData> load(String key) async {
    loads.add(key);
    final bytes = assets[key];
    if (bytes == null) throw StateError('Unable to load asset: "$key".');
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }
}

/// Toolchain logic that needs no real ffmpeg (the e2e suite covers the rest).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('reelsmith_tc_'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('shortVersion', () {
    test('gyan.dev date builds, release semver, n-prefixed git tags and unknown tokens', () {
      expect(shortVersion('ffmpeg version 2023-07-13-git-9a23-full_build-www.gyan.dev Copyright (c) 2000-2023'), '2023-07-13');
      expect(shortVersion('ffmpeg version 7.1.1-essentials_build-www.gyan.dev Copyright'), '7.1.1');
      expect(shortVersion('ffmpeg version n6.0 Copyright'), '6.0');
      expect(shortVersion('ffmpeg version N-112345-gabc Copyright'), 'N-112345-gabc');
      expect(shortVersion(''), '');
    });
  });

  group('locate', () {
    test('binaries next to the app executable win (no extraction)', () async {
      File(joinPath(tmp.path, 'ffmpeg.exe')).writeAsStringSync('x');
      File(joinPath(tmp.path, 'ffprobe.exe')).writeAsStringSync('x');
      final bundle = _Bundle({});
      final tc = await FfmpegToolchain.locate(exeDir: tmp.path, binDir: joinPath(tmp.path, 'bin'), bundle: bundle);
      expect(tc.ffmpegPath, joinPath(tmp.path, 'ffmpeg.exe'));
      expect(tc.ffprobePath, joinPath(tmp.path, 'ffprobe.exe'));
      expect(bundle.loads, isEmpty);
      expect(Directory(joinPath(tmp.path, 'bin')).existsSync(), isFalse);
    });

    test('only one of the two beside the exe → legacy asset extraction, atomic and only when the size changed', () async {
      final exeDir = Directory(joinPath(tmp.path, 'app'))..createSync();
      File(joinPath(exeDir.path, 'ffmpeg.exe')).writeAsStringSync('x'); // ffprobe missing
      final bin = joinPath(tmp.path, 'bin');
      final statuses = <String>[];
      final bundle = _Bundle({'assets/ffmpeg/ffmpeg.exe': List.filled(10, 1), 'assets/ffmpeg/ffprobe.exe': List.filled(5, 2)});
      final tc = await FfmpegToolchain.locate(onStatus: statuses.add, exeDir: exeDir.path, binDir: bin, bundle: bundle);
      expect(tc.ffmpegPath, joinPath(bin, 'ffmpeg.exe'));
      expect(tc.ffprobePath, joinPath(bin, 'ffprobe.exe'));
      expect(File(tc.ffmpegPath).readAsBytesSync(), List.filled(10, 1));
      expect(File(tc.ffprobePath).readAsBytesSync(), List.filled(5, 2));
      expect(statuses, ['Preparing FFmpeg…']);
      expect(Directory(bin).listSync().where((e) => e.path.endsWith('.partial')), isEmpty, reason: 'temp file renamed into place');

      // Same size → kept as is (content differs but is not rewritten).
      final same = _Bundle({'assets/ffmpeg/ffmpeg.exe': List.filled(10, 9), 'assets/ffmpeg/ffprobe.exe': List.filled(5, 9)});
      await FfmpegToolchain.locate(exeDir: exeDir.path, binDir: bin, bundle: same);
      expect(File(tc.ffmpegPath).readAsBytesSync(), List.filled(10, 1));

      // Different size (app update) → replaced.
      final updated = _Bundle({'assets/ffmpeg/ffmpeg.exe': List.filled(12, 3), 'assets/ffmpeg/ffprobe.exe': List.filled(5, 2)});
      await FfmpegToolchain.locate(exeDir: exeDir.path, binDir: bin, bundle: updated);
      expect(File(tc.ffmpegPath).readAsBytesSync(), List.filled(12, 3));
    });

    test('no assets in the build → falls back to ffmpeg/ffprobe on PATH', () async {
      final tc = await FfmpegToolchain.locate(exeDir: tmp.path, binDir: joinPath(tmp.path, 'bin'), bundle: _Bundle({}));
      expect(tc.ffmpegPath, 'ffmpeg');
      expect(tc.ffprobePath, 'ffprobe');
    });
  });

  group('missing tools', () {
    final missing = joinPath(joinPath(Directory.systemTemp.path, 'reelsmith_no_such_dir'), 'ffmpeg.exe');

    test('verify → false and no version; HW detection leaves CPU only', () async {
      final tc = FfmpegToolchain(ffmpegPath: missing, ffprobePath: missing);
      expect(await tc.verify(), isFalse);
      expect(tc.version, isEmpty);
      await tc.probeHardware();
      for (final c in VideoCodec.values) {
        expect(tc.available[c], {EncoderBackend.cpu}, reason: '$c');
      }
      expect(tc.anyHardware, isFalse);
      expect(tc.isAvailable(VideoCodec.h264, EncoderBackend.nvenc), isFalse);
    });

    test('before detection only the CPU backend counts as available', () {
      final tc = FfmpegToolchain(ffmpegPath: missing, ffprobePath: missing);
      expect(tc.isAvailable(VideoCodec.hevc, EncoderBackend.cpu), isTrue);
      expect(tc.isAvailable(VideoCodec.hevc, EncoderBackend.qsv), isFalse);
      expect(tc.anyHardware, isFalse);
    });

    test('probe with a missing ffprobe throws (the controller shows it as an item error)', () async {
      final tc = FfmpegToolchain(ffmpegPath: missing, ffprobePath: missing);
      await expectLater(tc.probe(r'C:\x.mp4'), throwsA(isA<ProcessException>()));
    });

    test('executor reports "Could not start FFmpeg" instead of throwing', () async {
      final r = await ProcessFfmpegExecutor(missing).runArgs(['-version']);
      expect(r.ok, isFalse);
      expect(r.exitCode, -1);
      expect(r.cancelled, isFalse);
      expect(r.stderrTail, startsWith('Could not start FFmpeg'));
    });

    test('a non-zero -version exit counts as not working', () async {
      if (!Platform.isWindows) return;
      final tc = FfmpegToolchain(ffmpegPath: 'where.exe', ffprobePath: 'where.exe');
      expect(await tc.verify(), isFalse);
    });

    test('ProbeException.toString is the readable message', () {
      expect(ProbeException('Invalid data found when processing input').toString(), 'Invalid data found when processing input');
    });

    test('appDataDir / tempDir exist and are named Reelsmith', () {
      expect(Directory(FfmpegToolchain.tempDir()).existsSync(), isTrue);
      expect(fileName(FfmpegToolchain.tempDir()), 'Reelsmith');
      expect(fileName(FfmpegToolchain.appDataDir()), 'Reelsmith');
    });
  });
}
