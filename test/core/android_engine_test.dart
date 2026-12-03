import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/engine/android_task_builder.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/progress_parser.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_factory.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/core/util/path_utils.dart';
import 'package:reelsmith/platform/android/android_engine.dart';

import '../support/fakes.dart';

const uri = 'content://com.android.providers.media.documents/document/video%3A42';

MediaInfo androidMedia({Map<String, Object?>? video, List<Map<String, Object?>>? audio, int durationMs = 8000, String name = 'Holiday clip.mp4'}) =>
    MediaInfo.fromAndroid(uri, {
      'displayName': name,
      'size': 3000000,
      'durationMs': durationMs,
      'mime': 'video',
      'video': video ?? {'mime': 'video/avc', 'width': 1280, 'height': 720, 'fps': 30, 'rotation': 0},
      'audio':
          audio ??
          [
            {'mime': 'audio/mp4a-latm', 'channels': 2, 'sampleRate': 48000},
          ],
    });

void main() {
  tearDown(() => debugWindowsPaths = null);

  group('MediaInfo.fromAndroid', () {
    test('maps MIME types to codec names and keeps the display name', () {
      final m = androidMedia();
      expect(m.name, 'Holiday clip.mp4');
      expect(m.video!.codec, 'h264');
      expect(m.audioStreams.single.codec, 'aac');
      expect(m.duration, const Duration(seconds: 8));
      expect(m.displaySize, (1280, 720));
    });

    test('rotation swaps display size; missing fps defaults to 30', () {
      final m = androidMedia(video: {'mime': 'video/hevc', 'width': 1920, 'height': 1080, 'rotation': 90});
      expect(m.video!.codec, 'hevc');
      expect(m.displaySize, (1080, 1920));
      expect(m.video!.fps, 30);
    });

    test('audio-only and unknown MIME', () {
      final m = MediaInfo.fromAndroid('/x.m4a', {
        'durationMs': 1000,
        'audio': [
          {'mime': 'audio/x-weird'},
        ],
      });
      expect(m.hasVideo, isFalse);
      expect(m.audioStreams.single.codec, 'x-weird');
      expect(m.name, 'x.m4a');
      expect(MediaInfo.codecFromMime(null), 'unknown');
      expect(MediaInfo.codecFromMime('video/av01'), 'av1');
    });
  });

  group('path utils (POSIX / Android)', () {
    setUp(() => debugWindowsPaths = false);

    test('separators, roots and joins', () {
      expect(fileName('/storage/emulated/0/Movies/a b.mp4'), 'a b.mp4');
      expect(dirName('/storage/emulated/0/Movies/a.mp4'), '/storage/emulated/0/Movies');
      expect(dirName('/a.mp4'), '/');
      expect(joinPath('/storage/x', 'y.mp4'), '/storage/x/y.mp4');
      expect(joinPath('/storage/x/', 'y.mp4'), '/storage/x/y.mp4');
      expect(samePath('/sdcard/Movies/A.mp4', '/sdcard/movies/a.MP4/'), isTrue);
      expect(longPathSafe('/${'d' * 300}'), '/${'d' * 300}');
      expect(isContentUri(uri), isTrue);
      expect(isContentUri('/sdcard/x.mp4'), isFalse);
    });

    test('nameFromContentUri decodes SAF document ids', () {
      expect(
        nameFromContentUri('content://com.android.externalstorage.documents/tree/primary%3AMovies/document/primary%3AMovies%2FSamples%2FCorrupt.mp4'),
        'Corrupt.mp4',
      );
      expect(nameFromContentUri('content://com.android.providers.media.documents/document/video%3A42'), 'Video 42');
      expect(nameFromContentUri('content://x/'), 'Video');
    });

    test('uniquePath works with forward slashes', () {
      final taken = {'/m/a.mp4'};
      expect(uniquePath('/m/a.mp4', exists: taken.contains), '/m/a (2).mp4');
    });
  });

  group('EngineCapabilities.sanitize', () {
    final caps = FakeEngine.androidCaps();
    test('forces MP4, a supported codec and audio mode', () {
      final o = caps.sanitize(const ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.vp9, audio: AudioMode.opus, tenBit: true));
      expect(o.container, OutputContainer.mp4);
      expect(o.codec, isIn([VideoCodec.h264, VideoCodec.hevc]));
      expect(o.audio, AudioMode.auto);
      expect(o.tenBit, isFalse);
    });

    test('keeps valid options untouched; GIF format sanitized', () {
      const o = ConvertOptions(container: OutputContainer.mp4, codec: VideoCodec.hevc, quality: QualityMode.balanced);
      expect(caps.sanitize(o).codec, VideoCodec.hevc);
      expect(caps.sanitize(o).quality, QualityMode.balanced);
      expect(caps.sanitizeGif(const GifOptions(format: AnimatedFormat.webp)).format, AnimatedFormat.gif);
    });
  });

  group('AndroidTaskBuilder', () {
    const b = AndroidTaskBuilder(encoders: {VideoCodec.h264, VideoCodec.hevc});
    final m = androidMedia();

    test('convert: transcode task with mime, bitrate and output', () {
      final c = b.convert(
        media: m,
        options: const ConvertOptions(codec: VideoCodec.hevc),
        output: '/m/out.mp4',
      );
      expect(c.args, isEmpty);
      expect(c.isRunnable, isTrue);
      final t = c.task!;
      expect(t['op'], 'transform');
      expect(t['videoMime'], 'video/hevc');
      expect(t['transmux'], isFalse);
      expect((t['inputs']! as List).single, {'uri': uri});
      expect(t['videoBitrate'], AndroidTaskBuilder.qualityBitrate(VideoCodec.hevc, QualityMode.visuallyLossless, width: 1280, height: 720, fps: 30));
      expect(t['bitrateMode'], 'vbr');
      expect(c.expectedDuration, const Duration(seconds: 8));
    });

    test('edits: trim, NDC crop, clockwise rotation, flips, speed, volume, scale', () {
      final c = b.convert(
        media: m,
        options: const ConvertOptions(codec: VideoCodec.h264),
        output: '/m/o.mp4',
        edit: const EditSpec(
          trim: TrimRange(Duration(seconds: 1), Duration(seconds: 5)),
          crop: CropRect(x: 320, y: 0, width: 640, height: 720),
          rotation: 90,
          flipH: true,
          speed: 2,
          volume: 0.5,
          scaleHeight: 480,
        ),
      );
      final t = c.task!;
      expect((t['inputs']! as List).single, {'uri': uri, 'startMs': 1000, 'endMs': 5000});
      expect(t['crop'], {'left': -0.5, 'right': 0.5, 'top': 1.0, 'bottom': -1.0});
      expect(t['rotation'], 90);
      expect(t['flipH'], isTrue);
      expect(t['speed'], 2);
      expect(t['volume'], 0.5);
      expect(t['scaleHeight'], 480);
      expect(c.expectedDuration, const Duration(seconds: 2));
    });

    test('outputSize accounts for crop, rotation and scaling (even dims)', () {
      expect(AndroidTaskBuilder.outputSize(m, const EditSpec(rotation: 90)), (720, 1280));
      expect(AndroidTaskBuilder.outputSize(m, const EditSpec(scaleHeight: 360)), (640, 360));
      expect(AndroidTaskBuilder.outputSize(m, const EditSpec(scaleHeight: 361)), (642, 360), reason: 'odd sizes rounded down to even');
      expect(AndroidTaskBuilder.outputSize(m, const EditSpec(crop: CropRect(x: 0, y: 0, width: 500, height: 500))), (500, 500));
    });

    test('quality presets: monotonic bitrates, HEVC cheaper than H.264, clamped', () {
      int br(VideoCodec c, QualityMode q) => AndroidTaskBuilder.qualityBitrate(c, q, width: 1920, height: 1080, fps: 30);
      final ladder = [QualityMode.visuallyLossless, QualityMode.high, QualityMode.balanced, QualityMode.small].map((q) => br(VideoCodec.h264, q)).toList();
      for (var i = 1; i < ladder.length; i++) {
        expect(ladder[i], lessThan(ladder[i - 1]));
      }
      expect(br(VideoCodec.hevc, QualityMode.high), lessThan(br(VideoCodec.h264, QualityMode.high)));
      expect(AndroidTaskBuilder.qualityBitrate(VideoCodec.h264, QualityMode.small, width: 16, height: 16, fps: 1), 250000);
      expect(
        AndroidTaskBuilder.qualityBitrate(VideoCodec.h264, QualityMode.custom, width: 1280, height: 720, fps: 30, custom: 24),
        lessThan(AndroidTaskBuilder.qualityBitrate(VideoCodec.h264, QualityMode.custom, width: 1280, height: 720, fps: 30, custom: 18)),
      );
    });

    test('target size: CBR, targetBytes and computed bitrate', () {
      final c = b.convert(
        media: m,
        options: const ConvertOptions(codec: VideoCodec.h264, quality: QualityMode.targetSize, targetSizeMb: 1),
        output: '/m/o.mp4',
      );
      final t = c.task!;
      expect(t['bitrateMode'], 'cbr');
      expect(t['targetBytes'], 1048576);
      // (1 MiB * 8 / 1000 * 0.97) / 8 s - 128 kbps audio ≈ 889 kbps
      expect((t['videoBitrate']! as int) ~/ 1000, inInclusiveRange(880, 900));
    });

    test('stream copy: transmux, no mime; rejects filters and non-MP4 codecs', () {
      final c = b.convert(
        media: m,
        options: const ConvertOptions(quality: QualityMode.lossless),
        output: '/m/o.mp4',
      );
      expect(c.task!['transmux'], isTrue);
      expect(c.task!['videoMime'], isNull);
      expect(
        () => b.convert(
          media: m,
          options: const ConvertOptions(quality: QualityMode.lossless),
          output: 'o',
          edit: const EditSpec(rotation: 90),
        ),
        throwsA(isA<CommandException>()),
      );
      final mpeg2 = androidMedia(video: {'mime': 'video/x-unknown-codec', 'width': 720, 'height': 576});
      expect(
        () => b.convert(
          media: mpeg2,
          options: const ConvertOptions(quality: QualityMode.lossless),
          output: 'o',
        ),
        throwsA(isA<CommandException>()),
      );
    });

    test('mute / remove audio; AAC only when asked', () {
      expect(b.convert(media: m, options: const ConvertOptions(), output: 'o', edit: const EditSpec(mute: true)).task!['removeAudio'], isTrue);
      expect(
        b
            .convert(
              media: m,
              options: const ConvertOptions(audio: AudioMode.none),
              output: 'o',
            )
            .task!['removeAudio'],
        isTrue,
      );
      expect(
        b
            .convert(
              media: m,
              options: const ConvertOptions(audio: AudioMode.aac),
              output: 'o',
            )
            .task!['audioMime'],
        'audio/mp4a-latm',
      );
      expect(b.convert(media: m, options: const ConvertOptions(), output: 'o').task!['audioMime'], isNull);
    });

    test('rejects non-MP4 containers, missing encoders and VP9', () {
      expect(
        () => b.convert(
          media: m,
          options: const ConvertOptions(container: OutputContainer.mkv),
          output: 'o',
        ),
        throwsA(isA<CommandException>()),
      );
      expect(
        () => b.convert(
          media: m,
          options: const ConvertOptions(codec: VideoCodec.av1),
          output: 'o',
        ),
        throwsA(isA<CommandException>().having((e) => e.message, 'msg', contains('no AV1'))),
      );
      expect(
        () => const AndroidTaskBuilder().convert(
          media: m,
          options: const ConvertOptions(container: OutputContainer.mp4, codec: VideoCodec.vp9),
          output: 'o',
        ),
        throwsA(isA<CommandException>()),
      );
      expect(() => b.convert(media: m, options: const ConvertOptions(), output: 'o', edit: const EditSpec(speed: 9)), throwsA(isA<CommandException>()));
    });

    test('GIF: task with frames range, palette options, pixel crop; WebP rejected', () {
      final c = b.animated(
        media: m,
        gif: const GifOptions(fps: 12, width: 480, maxColors: 64, dither: GifDither.bayer, loop: false),
        output: '/p/a.gif',
        edit: const EditSpec(trim: TrimRange(Duration(seconds: 2), Duration(seconds: 4)), crop: CropRect(x: 11, y: 11, width: 101, height: 101)),
      );
      final t = c.task!;
      expect(t['op'], 'gif');
      expect([t['startMs'], t['endMs'], t['fps'], t['width'], t['maxColors'], t['dither'], t['loop']], [2000, 4000, 12, 480, 64, 'bayer', false]);
      expect(t['cropRect'], {'x': 10, 'y': 10, 'w': 100, 'h': 100});
      expect(c.expectedDuration, const Duration(seconds: 2));
      expect(
        () => b.animated(
          media: m,
          gif: const GifOptions(format: AnimatedFormat.webp),
          output: 'o',
        ),
        throwsA(isA<CommandException>()),
      );
    });

    test('snapshot, frames pattern, audio export', () {
      final s = b.snapshot(
        input: uri,
        at: const Duration(milliseconds: 1234),
        format: SnapshotFormat.jpg,
        output: '/p/s.jpg',
        edit: const EditSpec(rotation: 270),
      );
      expect(s.task, containsPair('atMs', 1234));
      expect(s.task, containsPair('rotation', 270));
      expect(b.sequencePattern('/p/clip_frames', 'png'), '/p/clip_frames/frame_%05d.png');
      final f = b.frameSequence(media: m, every: const Duration(seconds: 2), format: SnapshotFormat.png, outputPattern: '/p/x/frame_%05d.png');
      expect(f.task, containsPair('everyMs', 2000));
      expect(f.task, containsPair('endMs', 8000));
      final a = b.extractAudio(media: m, format: AudioExportFormat.m4a, output: '/a/x.m4a', edit: const EditSpec(mute: true, speed: 2));
      expect(a.task, containsPair('removeVideo', true));
      expect(a.task, containsPair('removeAudio', false), reason: 'mute does not apply to audio export');
      expect(a.expectedDuration, const Duration(seconds: 4));
      expect(() => b.extractAudio(media: m, format: AudioExportFormat.mp3, output: 'o'), throwsA(isA<CommandException>()));
    });

    test('merge: fast requires identical streams; re-encode sets canvas size', () {
      final other = androidMedia(video: {'mime': 'video/avc', 'width': 640, 'height': 360});
      expect(() => b.mergeCopy(inputs: [m, other], listFile: 'l', output: 'o'), throwsA(isA<CommandException>()));
      final copy = b.mergeCopy(inputs: [m, m], listFile: 'l', output: '/m/o.mp4');
      expect((copy.task!['inputs']! as List).length, 2);
      expect(copy.task!['transmux'], isTrue);
      expect(copy.expectedDuration, const Duration(seconds: 16));
      final re = b.mergeReencode(
        inputs: [m, other],
        options: const ConvertOptions(codec: VideoCodec.hevc),
        output: '/m/o.mp4',
      );
      expect(re.task, containsPair('width', 1280));
      expect(re.task, containsPair('height', 720));
      expect(re.task, containsPair('videoMime', 'video/hevc'));
      expect(re.task, containsPair('forceAudioTrack', true));
    });

    test('audit #10: fast merge refuses audio mismatches (silent pad track would not match)', () {
      final silent = androidMedia(audio: const []);
      final opus = androidMedia(
        audio: [
          {'mime': 'audio/opus', 'channels': 2, 'sampleRate': 48000},
        ],
      );
      final mono441 = androidMedia(
        audio: [
          {'mime': 'audio/mp4a-latm', 'channels': 1, 'sampleRate': 44100},
        ],
      );
      for (final other in [silent, opus, mono441]) {
        expect(
          () => b.mergeCopy(inputs: [m, other], listFile: 'l', output: '/m/o.mp4'),
          throwsA(isA<CommandException>().having((e) => e.message, 'message', contains('Re-encode'))),
        );
      }
      expect(b.mergeCopy(inputs: [silent, silent], listFile: 'l', output: '/m/o.mp4').task, isNotNull);
      // Re-encode merge still accepts the mix.
      expect(b.mergeReencode(inputs: [m, silent], options: const ConvertOptions(), output: '/m/o.mp4').task, isNotNull);
    });

    test('audit #9: GIF frame budget rejects oversized clips with a readable message', () {
      final long = androidMedia(video: {'mime': 'video/avc', 'width': 1920, 'height': 1080, 'fps': 30, 'rotation': 0}, durationMs: 120000);
      // 640 px × 360 × 4 B × 15 fps × 30 s ≈ 415 MB: allowed (frames spill to the cache folder).
      final ok = b.animated(
        media: long,
        gif: const GifOptions(fps: 15, width: 640),
        output: '/p/a.gif',
        edit: const EditSpec(trim: TrimRange(Duration.zero, Duration(seconds: 30))),
      );
      expect(ok.task, isNotNull);
      expect(
        AndroidTaskBuilder.gifWorkingBytes(long, const GifOptions(fps: 15, width: 640), const EditSpec(trim: TrimRange(Duration.zero, Duration(seconds: 30)))),
        640 * 360 * 4 * 450,
      );
      // Source width (1080p), 120 s at 15 fps ≈ 14.9 GB of frames: refused up front.
      expect(
        () => b.animated(media: long, gif: const GifOptions(fps: 15, width: 0), output: '/p/a.gif'),
        throwsA(isA<CommandException>().having((e) => e.message, 'message', allOf(contains('Trim'), contains('smaller width')))),
      );
      // Crop + rotation shrink the estimate (output size, not source size).
      final cropped = AndroidTaskBuilder.gifWorkingBytes(
        long,
        const GifOptions(fps: 10, width: 0),
        const EditSpec(crop: CropRect(x: 0, y: 0, width: 400, height: 200), rotation: 90, trim: TrimRange(Duration.zero, Duration(seconds: 1))),
      );
      expect(cropped, 200 * 400 * 4 * 10);
    });
  });

  group('JobFactory with fixed output roots (Android)', () {
    final f = JobFactory(
      builder: const AndroidTaskBuilder(),
      exists: (_) => false,
      roots: const OutputRoots(videos: '/m', pictures: '/p', music: '/a'),
    );
    setUp(() => debugWindowsPaths = false);
    final m = androidMedia();

    test('outputs land in Movies / Pictures / Music by kind, named after the display name', () {
      expect(f.convert(media: m, options: const ConvertOptions(), out: const OutputSettings(), reserved: {}).outputPath, '/m/Holiday clip.mp4');
      expect(f.animated(media: m, gif: const GifOptions(), out: const OutputSettings(), reserved: {}).outputPath, '/p/Holiday clip.gif');
      expect(
        f.snapshot(media: m, at: Duration.zero, format: SnapshotFormat.png, out: const OutputSettings(), reserved: {}).outputPath,
        startsWith('/p/Holiday clip_00-00_000'),
      );
      expect(f.audio(media: m, format: AudioExportFormat.m4a, bitrateKbps: 128, out: const OutputSettings(), reserved: {}).outputPath, '/a/Holiday clip.m4a');
      expect(
        f.frames(media: m, every: const Duration(seconds: 1), format: SnapshotFormat.jpg, out: const OutputSettings(), reserved: {}).outputPath,
        '/p/Holiday clip_frames',
      );
    });

    test('job titles use the display name, merge output is MP4', () {
      expect(f.convert(media: m, options: const ConvertOptions(), out: const OutputSettings(), reserved: {}).title, 'Holiday clip.mp4');
      final j = f.merge(inputs: [m, m], reencode: false, options: const ConvertOptions(), out: const OutputSettings(), reserved: {});
      expect(j.outputPath, '/m/Holiday clip_merged.mp4');
    });

    test('builder errors become failed jobs (not exceptions)', () {
      final j = f.convert(
        media: m,
        options: const ConvertOptions(container: OutputContainer.webm),
        out: const OutputSettings(),
        reserved: {},
      );
      expect(j.status, JobStatus.failed);
      expect(j.message, contains('MP4'));
      expect(j.command.isRunnable, isFalse);
    });
  });

  group('AndroidMediaExecutor (channel contract)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/engine');
    late StreamController<Object?> progress;
    final calls = <MethodCall>[];

    setUp(() {
      progress = StreamController<Object?>.broadcast();
      calls.clear();
    });

    void mock(Future<Object?>? Function(MethodCall call) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return handler(call);
      });
    }

    test('sends the task, maps progress events for its id and a successful result', () async {
      mock((call) async {
        if (call.method == 'run') {
          final id = (call.arguments as Map)['id'];
          progress.add({'id': id + 999, 'fraction': 0.9}); // other job: ignored
          progress.add({'id': id, 'fraction': 0.5});
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return {'ok': true, 'cancelled': false};
        }
        return null;
      });
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      final samples = <ProgressSample>[];
      final r = await exec.run(
        const BuiltCommand(args: [], expectedDuration: Duration(seconds: 10), task: {'op': 'transform'}),
        onProgress: samples.add,
      );
      expect(r.ok, isTrue);
      expect(samples.single.fraction, 0.5);
      expect(samples.single.outTime, const Duration(seconds: 5));
      expect((calls.single.arguments as Map)['task'], {'op': 'transform'});
    });

    test('failure result carries the native error text; cancel calls native cancel', () async {
      final release = Completer<void>();
      mock((call) async {
        if (call.method == 'run') {
          await release.future;
          return {'ok': false, 'cancelled': true};
        }
        if (call.method == 'cancel') release.complete();
        return null;
      });
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      final token = CancelToken();
      final f = exec.run(
        const BuiltCommand(args: [], expectedDuration: Duration(seconds: 1), task: {'op': 'gif'}),
        cancel: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      token.cancel();
      final r = await f;
      expect(r.cancelled, isTrue);
      expect(calls.map((c) => c.method), contains('cancel'));

      mock((call) async => {'ok': false, 'error': 'ENCODING_FAILED: boom'});
      final bad = await exec.run(const BuiltCommand(args: [], expectedDuration: Duration(seconds: 1), task: {'op': 'transform'}));
      expect(bad.ok, isFalse);
      expect(bad.stderrTail, contains('boom'));
    });

    test('commands without a task fail fast; PlatformException is reported', () async {
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      expect((await exec.run(const BuiltCommand(args: ['-i'], expectedDuration: Duration.zero))).ok, isFalse);
      mock((call) async => throw PlatformException(code: 'engine', message: 'no codec'));
      final r = await exec.run(const BuiltCommand(args: [], expectedDuration: Duration(seconds: 1), task: {'op': 'snapshot'}));
      expect(r.stderrTail, contains('no codec'));
    });
  });

  group('AppController.attachEngine', () {
    test('sanitizes saved settings, wires factory roots and executor', () async {
      final store = SettingsStore('${Directory.systemTemp.path}/reelsmith_attach_${DateTime.now().microsecondsSinceEpoch}.json');
      store.save(
        const AppSettings(
          convert: ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.vp9),
          gif: GifOptions(format: AnimatedFormat.webp),
        ),
      );
      final exec = FakeExecutor();
      final c = AppController(queue: JobQueue(FakeExecutor()), store: store);
      final engine = FakeEngine(
        caps: FakeEngine.androidCaps(),
        outputRoots: const OutputRoots(videos: '/m', pictures: '/p', music: '/a'),
        executor: exec,
        commands: const AndroidTaskBuilder(),
      );
      c.attachEngine(engine);
      expect(c.toolStatus, ToolStatus.ready);
      expect(c.settings.convert.container, OutputContainer.mp4);
      expect(c.settings.gif.format, AnimatedFormat.gif);
      expect(c.settings.audioFormat, AudioExportFormat.m4a);
      expect(c.factory.roots?.videos, '/m');
      expect(c.caps.share, isTrue);
      // A settings update can't reintroduce an unsupported container.
      c.updateSettings(c.settings.copyWith(convert: c.settings.convert.copyWith(container: OutputContainer.avi)));
      expect(c.settings.convert.container, OutputContainer.mp4);
    });

    test('init reports engine failures as ToolStatus.error with the message', () async {
      final c = AppController(
        queue: JobQueue(FakeExecutor()),
        store: SettingsStore('${Directory.systemTemp.path}/reelsmith_init_${DateTime.now().microsecondsSinceEpoch}.json'),
        engineLoader: (_) async => throw const EngineException('No encoders'),
      );
      await c.init();
      expect(c.toolStatus, ToolStatus.error);
      expect(c.toolMessage, 'No encoders');
    });
  });

  group('shared videos (Share to / Open with)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(engineChannel, null));

    test('launch URIs are pulled once; file:// becomes a path; later shares are delivered', () async {
      messenger.setMockMethodCallHandler(engineChannel, (call) async {
        if (call.method == 'sharedUris') return ['content://media/external/video/media/7', 'file:///storage/emulated/0/Movies/a%20b.mp4'];
        return null;
      });
      final got = <List<String>>[];
      await AndroidEngine.listenShared(got.add);
      expect(got, [
        ['content://media/external/video/media/7', '/storage/emulated/0/Movies/a b.mp4'],
      ]);

      // Native → Dart while running.
      await messenger.handlePlatformMessage(engineChannel.name, engineChannel.codec.encodeMethodCall(const MethodCall('shared', ['content://x/1'])), (_) {});
      expect(got.last, ['content://x/1']);
    });

    test('"Open with" (VIEW) goes to onView; shares to onUris (map payload)', () async {
      messenger.setMockMethodCallHandler(engineChannel, (call) async {
        if (call.method == 'sharedUris') {
          return {
            'uris': ['file:///sdcard/Movies/clip.mp4'],
            'view': true,
          };
        }
        return null;
      });
      final shared = <List<String>>[], viewed = <List<String>>[];
      await AndroidEngine.listenShared(shared.add, onView: viewed.add);
      expect(viewed, [
        ['/sdcard/Movies/clip.mp4'],
      ]);
      expect(shared, isEmpty);
      await messenger.handlePlatformMessage(
        engineChannel.name,
        engineChannel.codec.encodeMethodCall(
          const MethodCall('shared', {
            'uris': ['content://x/2', 'content://x/3'],
            'view': false,
          }),
        ),
        (_) {},
      );
      expect(shared.last, ['content://x/2', 'content://x/3']);
      expect(viewed, hasLength(1));
    });

    test('nothing shared → no callback', () async {
      messenger.setMockMethodCallHandler(engineChannel, (call) async => call.method == 'sharedUris' ? <String>[] : null);
      var calls = 0;
      await AndroidEngine.listenShared((_) => calls++);
      expect(calls, 0);
    });
  });
}
