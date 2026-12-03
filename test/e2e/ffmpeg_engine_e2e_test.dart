// FfmpegEngine, ThumbnailService and FfmpegToolchain against the REAL bundled
// ffmpeg.exe / ffprobe.exe. Clips are synthesized with lavfi.
//
//   flutter test --tags e2e
@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/engine/ffmpeg_engine.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/ffmpeg/thumbnails.dart';
import 'package:reelsmith/core/ffmpeg/toolchain.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/util/path_utils.dart';

void main() {
  final ffmpeg = File('assets/ffmpeg/ffmpeg.exe').absolute.path;
  final ffprobe = File('assets/ffmpeg/ffprobe.exe').absolute.path;
  final available = File(ffmpeg).existsSync() && File(ffprobe).existsSync();
  final missing = joinPath(joinPath(Directory.systemTemp.path, 'reelsmith_no_such_dir'), 'ffmpeg.exe');

  late Directory tmp;
  late String clip; // 4 s 320x180 H.264 + AAC, shell metacharacters in the name
  late String audioOnly;

  Future<void> synth(String path, List<String> inputs, List<String> codec) async {
    final r = await Process.run(ffmpeg, ['-hide_banner', '-y', '-loglevel', 'error', ...inputs, ...codec, path]);
    if (r.exitCode != 0) throw StateError('synth failed: ${r.stderr}');
  }

  Future<(int, int)> jpegSize(String path) async {
    final r = await Process.run(ffprobe, ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', path]);
    final parts = r.stdout.toString().trim().split(',');
    return (int.parse(parts[0]), int.parse(parts[1]));
  }

  setUpAll(() async {
    if (!available) return;
    tmp = Directory.systemTemp.createTempSync('reelsmith_engine_e2e_');
    clip = '${tmp.path}\\Tom & Jerry ^ 50% ünï (2).mp4';
    await synth(
      clip,
      ['-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=4', '-f', 'lavfi', '-i', 'sine=f=440:d=4'],
      ['-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest'],
    );
    audioOnly = '${tmp.path}\\tone.m4a';
    await synth(audioOnly, ['-f', 'lavfi', '-i', 'sine=f=440:d=2'], ['-c:a', 'aac']);
  });

  tearDownAll(() {
    if (!available) return;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('ffmpeg binaries are present (e2e prerequisite)', () {
    expect(available, isTrue, reason: 'assets/ffmpeg/ffmpeg.exe + ffprobe.exe are required for the e2e suite');
  });

  group('FfmpegEngine', () {
    late FfmpegEngine engine;
    final started = <List<String>>[];

    setUpAll(() async {
      if (!available) return;
      final statuses = <String>[];
      engine = await FfmpegEngine.create(
        onStatus: statuses.add,
        locate: (onStatus) async => FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe),
      );
      expect(statuses, ['Checking FFmpeg…', 'Detecting hardware encoders…']);
    });

    test('create: verified version label, FFmpeg capabilities, no fixed roots, CPU always available', () {
      expect(engine.toolchain.version, isNotEmpty);
      expect(engine.label, 'FFmpeg ${engine.toolchain.version}');
      expect(engine.caps, same(EngineCapabilities.ffmpeg));
      expect(engine.outputRoots, isNull);
      expect(engine.commands, isA<CommandBuilder>());
      expect(engine.executor.ffmpegPath, ffmpeg);
      expect(Directory(engine.tempDir).existsSync(), isTrue);
      for (final c in VideoCodec.values) {
        expect(engine.isAvailable(c, EncoderBackend.cpu), isTrue);
      }
      expect(engine.anyHardware, engine.toolchain.anyHardware);
    });

    test('create: an FFmpeg that cannot start → EngineException with install advice', () async {
      await expectLater(
        FfmpegEngine.create(
          locate: (_) async => FfmpegToolchain(ffmpegPath: missing, ffprobePath: missing),
        ),
        throwsA(isA<EngineException>().having((e) => e.message, 'message', contains('ffmpeg.exe on PATH'))),
      );
    });

    test('probe goes through ffprobe (unicode + shell metacharacters survive)', () async {
      final m = await engine.probe(clip);
      expect(m.video!.width, 320);
      expect(m.video!.codec, 'h264');
      expect(m.audioStreams.single.codec, 'aac');
      expect(m.duration.inMilliseconds, closeTo(4000, 150));
    });

    test('thumbnail and filmstrip produce scaled JPEGs in the engine cache', () async {
      final e = FfmpegEngine(engine.toolchain, thumbnailDir: '${tmp.path}\\thumbs');
      final t = await e.thumbnail(clip, const Duration(seconds: 1));
      expect(t, isNotNull);
      expect(t, startsWith('${tmp.path}\\thumbs'));
      expect(await jpegSize(t!), (160, 90));
      final strip = await e.filmstrip(clip, const Duration(seconds: 4), 4, height: 36);
      expect(strip, hasLength(4));
      expect(strip.toSet(), hasLength(4), reason: 'distinct timestamps');
      for (final s in strip) {
        expect(File(s!).existsSync(), isTrue);
      }
      expect(await jpegSize(strip.first!), (64, 36));
    });

    test('redetect re-runs hardware detection and keeps CPU', () async {
      await engine.redetect();
      expect(engine.isAvailable(VideoCodec.h264, EncoderBackend.cpu), isTrue);
    });

    test('open / reveal / share go to explorer.exe without a shell; reveal selects files, opens folders; failures swallowed', () async {
      started.clear();
      final e = FfmpegEngine(
        engine.toolchain,
        startProcess: (exe, args) async {
          started.add([exe, ...args]);
          return null;
        },
      );
      await e.open(clip);
      await e.reveal(clip);
      await e.reveal(tmp.path);
      await e.share(clip);
      expect(started, [
        ['explorer.exe', clip],
        ['explorer.exe', '/select,', clip],
        ['explorer.exe', tmp.path],
        ['explorer.exe', '/select,', clip],
      ]);
      final failing = FfmpegEngine(engine.toolchain, startProcess: (_, _) async => throw const ProcessException('explorer.exe', [], 'denied'));
      await failing.open(clip);
      await failing.reveal(clip);
      await failing.reveal(tmp.path);
    });
  }, skip: !available);

  group('ThumbnailService', () {
    late String cache;
    setUp(() => cache = Directory(joinPath(tmp.path, 'cache_${DateTime.now().microsecondsSinceEpoch}')).path);

    test('cache hit: a second service with a broken ffmpeg still returns the cached frame', () async {
      final a = ThumbnailService(ffmpegPath: ffmpeg, cacheDir: cache);
      final first = await a.frame(clip, const Duration(milliseconds: 500), height: 48);
      expect(first, isNotNull);
      final b = ThumbnailService(ffmpegPath: missing, cacheDir: cache);
      expect(await b.frame(clip, const Duration(milliseconds: 500), height: 48), first);
      expect(await b.frame(clip, const Duration(milliseconds: 600), height: 48), isNull, reason: 'not cached + ffmpeg cannot start');
    });

    test('duplicate in-flight requests share one ffmpeg run', () async {
      final s = ThumbnailService(ffmpegPath: ffmpeg, cacheDir: cache);
      final f1 = s.frame(clip, const Duration(seconds: 2));
      final f2 = s.frame(clip, const Duration(seconds: 2));
      expect(identical(f1, f2), isTrue);
      expect(await f1, isNotNull);
      expect(await f2, await f1);
    });

    test('parallel limit queues requests beyond maxParallel and all complete', () async {
      final s = ThumbnailService(ffmpegPath: ffmpeg, cacheDir: cache, maxParallel: 1);
      final strip = await s.strip(clip, const Duration(seconds: 4), 5, height: 24);
      expect(strip.whereType<String>(), hasLength(5));
    });

    test('failures → null: corrupt input, audio-only input; empty strip for zero duration/count', () async {
      final s = ThumbnailService(ffmpegPath: ffmpeg, cacheDir: cache);
      final bad = File(joinPath(tmp.path, 'corrupt.mp4'))..writeAsStringSync('not a video at all');
      expect(await s.frame(bad.path, Duration.zero), isNull);
      expect(await s.frame(audioOnly, Duration.zero), isNull);
      expect(await s.strip(clip, Duration.zero, 4), isEmpty);
      expect(await s.strip(clip, const Duration(seconds: 4), 0), isEmpty);
    });

    test('cache key follows size + mtime: an edited file gets a new frame', () async {
      final copy = File(joinPath(tmp.path, 'edited.mp4'));
      File(clip).copySync(copy.path);
      final s = ThumbnailService(ffmpegPath: ffmpeg, cacheDir: cache);
      final before = await s.frame(copy.path, const Duration(seconds: 1));
      await synth(copy.path, ['-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=2'], ['-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p']);
      final after = await s.frame(copy.path, const Duration(seconds: 1));
      expect(before, isNotNull);
      expect(after, isNotNull);
      expect(after, isNot(before));
    });
  }, skip: !available);

  group('FfmpegToolchain (real binaries)', () {
    test('probe: corrupt file → ProbeException with the last ffprobe line', () async {
      final tc = FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe);
      final bad = File(joinPath(tmp.path, 'bad.mkv'))..writeAsStringSync('garbage');
      await expectLater(tc.probe(bad.path), throwsA(isA<ProbeException>().having((e) => e.message, 'message', allOf(isNotEmpty, isNot(contains('\n'))))));
    });

    test('probe: a hung/slow ffprobe is killed at probeTimeout (TimeoutException)', () async {
      final tc = FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe)..probeTimeout = const Duration(milliseconds: 1);
      await expectLater(tc.probe(clip), throwsA(isA<TimeoutException>()));
    });

    test('probe of an audio-only file has no video stream', () async {
      final m = await FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe).probe(audioOnly);
      expect(m.hasVideo, isFalse);
      expect(m.hasAudio, isTrue);
    });

    test('verify reads the version line; HW detection never throws and keeps CPU', () async {
      final tc = FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe);
      expect(await tc.verify(), isTrue);
      expect(tc.version, matches(RegExp(r'^(\d{4}-\d{2}-\d{2}|\d+(\.\d+)*|\S+)$')));
      await tc.probeHardware();
      expect(tc.available.keys, containsAll(VideoCodec.values));
      expect(tc.available.values.every((s) => s.contains(EncoderBackend.cpu)), isTrue);
    });
  }, skip: !available);
}
