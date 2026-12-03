import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
import 'package:reelsmith/core/util/path_utils.dart';
import 'package:reelsmith/core/util/time_format.dart';

import '../support/fakes.dart';

String? argAfter(List<String> args, String flag) {
  final i = args.indexOf(flag);
  return i < 0 || i + 1 >= args.length ? null : args[i + 1];
}

/// Executor that throws (an engine/channel bug must become a failed job).
class _ThrowingExecutor implements MediaExecutor {
  @override
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel}) =>
      throw StateError('channel closed');
}

/// Executor returning a fixed result without writing anything.
class _ResultExecutor implements MediaExecutor {
  _ResultExecutor(this.result);
  final RunResult result;
  @override
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel}) async =>
      result;
}

/// Edge cases in the pure engine layer not covered by the main suites:
/// GPU encoder args, audio-compat fallbacks, job planning failures, queue
/// failure modes, folder scanning and small value types.
void main() {
  const b = CommandBuilder();
  final mp4 = Fixtures.media(r'C:\in\movie.mp4');

  group('CommandBuilder: hardware encoders', () {
    BuiltCommand enc(
      EncoderBackend backend, {
      VideoCodec codec = VideoCodec.hevc,
      QualityMode q = QualityMode.high,
      String preset = 'slow',
      bool tenBit = false,
    }) => b.convert(
      media: mp4,
      options: ConvertOptions(codec: codec, backend: backend, quality: q, cpuPreset: preset, tenBit: tenBit, targetSizeMb: 50),
      output: r'C:\o\x.mp4',
    );

    test('QSV: preset mapping, global_quality or bitrate, nv12/p010le', () {
      final c = enc(EncoderBackend.qsv, preset: 'ultrafast');
      expect(argAfter(c.args, '-c:v'), 'hevc_qsv');
      expect(argAfter(c.args, '-preset'), 'veryfast', reason: 'QSV has no ultrafast');
      expect(argAfter(c.args, '-global_quality'), isNotNull);
      expect(argAfter(c.args, '-pix_fmt'), 'nv12');
      expect(argAfter(enc(EncoderBackend.qsv, preset: 'placebo').args, '-preset'), 'slow');
      final target = enc(EncoderBackend.qsv, q: QualityMode.targetSize, tenBit: true);
      expect(argAfter(target.args, '-b:v'), endsWith('k'));
      expect(argAfter(target.args, '-maxrate'), endsWith('k'));
      expect(target.args, isNot(contains('-global_quality')));
      expect(argAfter(target.args, '-pix_fmt'), 'p010le');
    });

    test('AMF: quality tiers from the preset, CQP (with B-frames for H.264) or peak-VBR', () {
      expect(argAfter(enc(EncoderBackend.amf, preset: 'veryfast').args, '-quality'), 'speed');
      expect(argAfter(enc(EncoderBackend.amf, preset: 'medium').args, '-quality'), 'balanced');
      expect(argAfter(enc(EncoderBackend.amf, preset: 'veryslow').args, '-quality'), 'quality');
      final h264 = enc(EncoderBackend.amf, codec: VideoCodec.h264);
      expect(argAfter(h264.args, '-rc'), 'cqp');
      expect(h264.args, contains('-qp_b'));
      expect(enc(EncoderBackend.amf).args, isNot(contains('-qp_b')), reason: 'HEVC AMF has no B-frame QP');
      final target = enc(EncoderBackend.amf, q: QualityMode.targetSize);
      expect(argAfter(target.args, '-rc'), 'vbr_peak');
      expect(argAfter(enc(EncoderBackend.amf, tenBit: true).args, '-pix_fmt'), 'p010le');
    });

    test('NVENC target size: VBR with bitrate, maxrate and buffer', () {
      final c = enc(EncoderBackend.nvenc, q: QualityMode.targetSize);
      expect(argAfter(c.args, '-rc'), 'vbr');
      expect(argAfter(c.args, '-bufsize'), endsWith('k'));
      expect(c.args, isNot(contains('-cq')));
    });
  });

  group('CommandBuilder: audio and container rules', () {
    test('AVI accepts legacy codecs for stream copy; WebM does not take H.264', () {
      expect(CommandBuilder.containerAcceptsVideo(OutputContainer.avi, 'mpeg4'), isTrue);
      expect(CommandBuilder.containerAcceptsVideo(OutputContainer.avi, 'vp9'), isFalse);
      expect(CommandBuilder.containerAcceptsVideo(OutputContainer.webm, 'h264'), isFalse);
    });

    test('copy audio that the container cannot hold is re-encoded with a warning', () {
      final ts = Fixtures.media(r'C:\in\cap.ts', Fixtures.tsInterlaced); // AC3 5.1
      final c = b.convert(
        media: ts,
        options: const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.vp9, audio: AudioMode.copy),
        output: r'C:\o\cap.webm',
      );
      expect(c.warnings, contains(contains('AC3 audio is not supported by')));
      expect(argAfter(c.args, '-c:a'), 'libopus');
    });

    test('AAC requested for WebM becomes Opus', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.vp9, audio: AudioMode.aac),
        output: r'C:\o\x.webm',
      );
      expect(c.warnings, contains('WebM requires Opus/Vorbis audio; using Opus.'));
      expect(argAfter(c.args, '-c:a'), 'libopus');
    });

    test('audio-only sources convert with -vn', () {
      final wav = Fixtures.media(r'C:\in\a.wav', Fixtures.audioOnly);
      final c = b.convert(
        media: wav,
        options: const ConvertOptions(container: OutputContainer.mkv),
        output: r'C:\o\a.mkv',
      );
      expect(c.args, contains('-vn'));
    });

    test('WebP snapshot and frame sequence are lossless; thumbnail is a scaled single JPEG', () {
      final s = b.snapshot(input: mp4.path, at: const Duration(seconds: 1), format: SnapshotFormat.webp, output: r'C:\o\s.webp');
      expect(argAfter(s.args, '-c:v'), 'libwebp');
      expect(argAfter(s.args, '-lossless'), '1');
      final f = b.frameSequence(media: mp4, every: const Duration(seconds: 5), format: SnapshotFormat.webp, outputPattern: r'C:\o\f\frame_%05d.webp');
      expect(argAfter(f.args, '-c:v'), 'libwebp');
      final t = b.thumbnail(input: r'C:\in\a & b.mp4', at: const Duration(milliseconds: 1500), height: 72, output: r'C:\c\t.jpg');
      expect(argAfter(t, '-ss'), '1.500');
      expect(argAfter(t, '-i'), r'C:\in\a & b.mp4');
      expect(argAfter(t, '-vf'), 'scale=-2:72');
      expect(argAfter(t, '-frames:v'), '1');
      expect(t, containsAllInOrder(['-nostdin', '-y']));
      expect(t.last, r'C:\c\t.jpg');
    });

    test('M4A extraction uses AAC with faststart; CommandException prints its message', () {
      final a = b.extractAudio(media: mp4, format: AudioExportFormat.m4a, output: r'C:\o\a.m4a', bitrateKbps: 160);
      expect(argAfter(a.args, '-c:a'), 'aac');
      expect(argAfter(a.args, '-b:a'), '160k');
      expect(argAfter(a.args, '-movflags'), '+faststart');
      expect(const CommandException('Nope').toString(), 'Nope');
      expect(const EngineException('No engine').toString(), 'No engine');
    });
  });

  group('JobFactory failure paths', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('reelsmith_jf_'));
    tearDown(() => tmp.deleteSync(recursive: true));
    final audioOnly = Fixtures.media(r'C:\in\tone.wav', Fixtures.audioOnly);
    final silent = Fixtures.media(r'C:\in\silent.webm', Fixtures.noAudio);

    OutputSettings out(OverwritePolicy p) => OutputSettings(location: OutputLocation.custom, customFolder: tmp.path, overwrite: p);

    test('"skip existing" skips GIF and audio jobs whose output exists', () {
      final f = JobFactory();
      File(joinPath(tmp.path, 'movie.gif')).writeAsStringSync('x');
      File(joinPath(tmp.path, 'movie.mp3')).writeAsStringSync('x');
      final g = f.animated(media: mp4, gif: const GifOptions(), out: out(OverwritePolicy.skip), reserved: {});
      expect(g.status, JobStatus.skipped);
      expect(g.message, 'Output already exists');
      final a = f.audio(media: mp4, format: AudioExportFormat.mp3, bitrateKbps: 192, out: out(OverwritePolicy.skip), reserved: {});
      expect(a.status, JobStatus.skipped);
    });

    test('"skip existing" still avoids outputs reserved by queued jobs', () {
      final f = JobFactory(exists: (_) => false);
      final first = joinPath(tmp.path, 'movie.mkv');
      final j = f.convert(
        media: mp4,
        options: const ConvertOptions(container: OutputContainer.mkv),
        out: out(OverwritePolicy.skip),
        reserved: {first},
      );
      expect(j.outputPath, joinPath(tmp.path, 'movie (2).mkv'));
    });

    test('builder errors become failed GIF / frames / audio / merge jobs with the message', () {
      final f = JobFactory(exists: (_) => false);
      final o = out(OverwritePolicy.rename);
      final gif = f.animated(media: audioOnly, gif: const GifOptions(), out: o, reserved: {});
      expect(gif.status, JobStatus.failed);
      expect(gif.message, 'The file has no video stream.');
      final frames = f.frames(media: mp4, every: Duration.zero, format: SnapshotFormat.png, out: o, reserved: {});
      expect(frames.status, JobStatus.failed);
      expect(frames.message, contains('Interval'));
      final audio = f.audio(media: silent, format: AudioExportFormat.mp3, bitrateKbps: 192, out: o, reserved: {});
      expect(audio.status, JobStatus.failed);
      expect(audio.message, 'The file has no audio track.');
      final merge = f.merge(inputs: [mp4, silent], reencode: false, options: const ConvertOptions(), out: o, reserved: {});
      expect(merge.status, JobStatus.failed);
      expect(merge.message, contains('Re-encode'));
    });

    test('re-encode merge on a GPU gets a CPU fallback command', () {
      final f = JobFactory(exists: (_) => false);
      final j = f.merge(
        inputs: [mp4, mp4],
        reencode: true,
        options: const ConvertOptions(codec: VideoCodec.h264, backend: EncoderBackend.nvenc),
        out: out(OverwritePolicy.rename),
        reserved: {},
      );
      expect(argAfter(j.command.args, '-c:v'), 'h264_nvenc');
      expect(argAfter(j.fallback!.args, '-c:v'), 'libx264');
      final cpu = f.merge(inputs: [mp4, mp4], reencode: true, options: const ConvertOptions(), out: out(OverwritePolicy.rename), reserved: {});
      expect(cpu.fallback, isNull);
    });
  });

  group('JobQueue failure modes', () {
    Job job(String out, {bool dir = false}) => Job(
      id: out,
      kind: dir ? JobKind.frames : JobKind.convert,
      title: out,
      inputPaths: const [r'C:\in\a.mp4'],
      outputPath: out,
      outputIsDirectory: dir,
      command: const BuiltCommand(args: ['-i', 'x', 'y'], expectedDuration: Duration(seconds: 1)),
    );

    Future<void> drain(JobQueue q) async {
      for (var i = 0; i < 200 && q.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('an executor that throws fails the job with "Error: …" and the queue drains', () async {
      final tmp = Directory.systemTemp.createTempSync('reelsmith_jq_');
      final q = JobQueue(_ThrowingExecutor(), notifyInterval: Duration.zero);
      final j = job(joinPath(tmp.path, 'o.mp4'));
      q.addAll([j]);
      await drain(q);
      expect(j.status, JobStatus.failed);
      expect(j.message, 'Error: Bad state: channel closed');
      expect(q.isBusy, isFalse);
      tmp.deleteSync(recursive: true);
    });

    test('a frame export that wrote nothing fails with "No frames were written."', () async {
      final tmp = Directory.systemTemp.createTempSync('reelsmith_jq_');
      final q = JobQueue(_ResultExecutor(const RunResult(exitCode: 0, stderrTail: '')), notifyInterval: Duration.zero);
      final j = job(joinPath(tmp.path, 'frames'), dir: true);
      q.addAll([j]);
      await drain(q);
      expect(j.status, JobStatus.failed);
      expect(j.message, 'No frames were written.');
      tmp.deleteSync(recursive: true);
    });

    test('error summary falls back to the last stderr line, or the exit code when empty', () async {
      final q = JobQueue(_ResultExecutor(const RunResult(exitCode: 3, stderrTail: 'frame=  10\nsomething odd happened')), notifyInterval: Duration.zero);
      final j = job(r'C:\nonexistent_reelsmith\o.mp4');
      q.addAll([j]);
      await drain(q);
      expect(j.message, 'something odd happened');
      final q2 = JobQueue(_ResultExecutor(const RunResult(exitCode: 7, stderrTail: '')), notifyInterval: Duration.zero);
      final j2 = job(r'C:\nonexistent_reelsmith\p.mp4');
      q2.addAll([j2]);
      await drain(q2);
      expect(j2.message, 'FFmpeg exited with code 7');
    });
  });

  group('path utils: folder scan and unique names', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('reelsmith_scan_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('scanVideoFolder: videos only, no hidden/Office lock/GIF files, sorted; recursion optional', () {
      for (final n in ['b.MKV', 'a.mp4', '.hidden.mp4', r'~$lock.mp4', 'anim.gif', 'doc.txt']) {
        File(joinPath(tmp.path, n)).writeAsStringSync('x');
      }
      final sub = Directory(joinPath(tmp.path, 'sub'))..createSync();
      File(joinPath(sub.path, 'c.mov')).writeAsStringSync('x');
      expect(scanVideoFolder(tmp.path).map(fileName), ['a.mp4', 'b.MKV']);
      expect(scanVideoFolder(tmp.path, recursive: true).map(fileName), ['a.mp4', 'b.MKV', 'c.mov']);
      expect(scanVideoFolder(joinPath(tmp.path, 'missing')), isEmpty);
    });

    test('uniquePath checks the real file system by default (files and folders)', () {
      final f = joinPath(tmp.path, 'a.mp4');
      expect(uniquePath(f), f);
      File(f).writeAsStringSync('x');
      Directory(joinPath(tmp.path, 'a (2).mp4')).createSync();
      expect(uniquePath(f), joinPath(tmp.path, 'a (3).mp4'));
      expect(uniquePath(joinPath(tmp.path, 'noext')), joinPath(tmp.path, 'noext'));
    });

    test('uniquePath gives up with a StateError when every name is taken', () {
      expect(() => uniquePath(r'C:\o\a.mp4', exists: (_) => true), throwsStateError);
    });
  });

  group('value types', () {
    test('TrimRange / CropRect equality, hash and validity', () {
      const t = TrimRange(Duration(seconds: 1), Duration(seconds: 3));
      expect(t, const TrimRange(Duration(seconds: 1), Duration(seconds: 3)));
      expect(t.hashCode, const TrimRange(Duration(seconds: 1), Duration(seconds: 3)).hashCode);
      expect(t.toString(), contains('TrimRange'));
      expect(t.isValidFor(const Duration(seconds: 3)), isTrue);
      expect(t.isValidFor(Duration.zero), isTrue, reason: 'unknown duration');
      expect(t.isValidFor(const Duration(seconds: 2)), isFalse);
      expect(const TrimRange(Duration(seconds: 2), Duration(seconds: 1)).isValidFor(Duration.zero), isFalse);
      const c = CropRect(x: 2, y: 4, width: 100, height: 50);
      expect(c, const CropRect(x: 2, y: 4, width: 100, height: 50));
      expect(c == const CropRect(x: 2, y: 4, width: 100, height: 52), isFalse);
      final runtime = CropRect(x: 2, y: 4, width: 100, height: int.parse('50')); // not canonicalized
      expect(identical(c, runtime), isFalse);
      expect({c, runtime}, hasLength(1));
      expect(c.hashCode, runtime.hashCode);
    });

    test('GIF dither values, copyWith, HDR flag and negative clocks', () {
      expect(GifDither.values.map((d) => d.ffmpegValue), ['sierra2_4a', 'floyd_steinberg', 'bayer:bayer_scale=3', 'none']);
      expect(const GifOptions().copyWith(format: AnimatedFormat.webp).format, AnimatedFormat.webp);
      final hdr = MediaInfo.fromAndroid('/x.mp4', {
        'durationMs': 1000,
        'video': {'mime': 'video/hevc', 'width': 64, 'height': 64, 'bitDepth': 10},
      });
      expect(hdr.video!.isHdrCapable, isTrue);
      expect(mp4.video!.isHdrCapable, isFalse);
      expect(formatClock(const Duration(seconds: -5)), startsWith('-'));
    });

    test('AndroidTaskBuilder: AV1/VP9 MIME types and bitrate factors; copy-trim and tiny-target warnings', () {
      expect(AndroidTaskBuilder.videoMime(VideoCodec.av1), 'video/av01');
      expect(AndroidTaskBuilder.videoMime(VideoCodec.vp9), 'video/x-vnd.on2.vp9');
      int br(VideoCodec c) => AndroidTaskBuilder.qualityBitrate(c, QualityMode.high, width: 1920, height: 1080, fps: 30);
      expect(br(VideoCodec.av1), lessThan(br(VideoCodec.vp9)));
      expect(br(VideoCodec.vp9), lessThan(br(VideoCodec.h264)));
      const ab = AndroidTaskBuilder(encoders: {VideoCodec.h264, VideoCodec.av1});
      final m = MediaInfo.fromAndroid('content://x/1', {
        'durationMs': 600000,
        'video': {'mime': 'video/avc', 'width': 1280, 'height': 720, 'fps': 30},
        'audio': [
          {'mime': 'audio/mp4a-latm', 'channels': 2, 'sampleRate': 48000},
        ],
      });
      final copy = ab.convert(
        media: m,
        options: const ConvertOptions(quality: QualityMode.lossless),
        output: '/m/o.mp4',
        edit: const EditSpec(trim: TrimRange(Duration(seconds: 1), Duration(seconds: 5))),
      );
      expect(copy.warnings.single, contains('keyframes'));
      final tiny = ab.convert(
        media: m,
        options: const ConvertOptions(codec: VideoCodec.h264, quality: QualityMode.targetSize, targetSizeMb: 1),
        output: '/m/o.mp4',
      );
      expect(tiny.warnings.single, contains('very small'));
      expect(tiny.task!['videoBitrate'], 100000);
      expect(
        ab
            .convert(
              media: m,
              options: const ConvertOptions(codec: VideoCodec.av1),
              output: '/m/o.mp4',
            )
            .task!['videoMime'],
        'video/av01',
      );
    });
  });
}
