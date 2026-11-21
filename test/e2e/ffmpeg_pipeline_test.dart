// End-to-end tests that run the REAL bundled ffmpeg.exe / ffprobe.exe through
// JobFactory -> JobQueue -> ProcessFfmpegExecutor, then verify outputs with
// ffprobe. Sources are synthesized with lavfi, so no media files are needed.
//
//   flutter test --tags e2e
@Tags(['e2e'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/toolchain.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_factory.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';

void main() {
  final ffmpeg = File('assets/ffmpeg/ffmpeg.exe').absolute.path;
  final ffprobe = File('assets/ffmpeg/ffprobe.exe').absolute.path;
  final available = File(ffmpeg).existsSync() && File(ffprobe).existsSync();

  late Directory tmp;
  late FfmpegToolchain tc;
  late MediaInfo src; // 6 s 640x360 30fps H.264 + AAC, awkward file name
  late MediaInfo silent; // 3 s 640x360, no audio
  final f = JobFactory();
  const outSettings = OutputSettings(subfolderName: 'out');

  Future<void> synth(String path, List<String> extra, {double seconds = 6, bool audio = true}) async {
    final r = await Process.run(ffmpeg, [
      '-hide_banner',
      '-y',
      '-loglevel',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=640x360:r=30:d=$seconds',
      if (audio) ...['-f', 'lavfi', '-i', 'sine=f=440:d=$seconds'],
      ...extra,
      path,
    ]);
    if (r.exitCode != 0) throw StateError('synth failed: ${r.stderr}');
  }

  Future<List<Job>> runAll(List<Job> jobs, {int concurrency = 2}) async {
    final q = JobQueue(ProcessFfmpegExecutor(tc.ffmpegPath), concurrency: concurrency, notifyInterval: Duration.zero);
    q.addAll(jobs);
    for (var i = 0; i < 1200 && q.isBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    for (final j in jobs) {
      if (j.status != JobStatus.done) {
        // ignore: avoid_print
        print('JOB ${j.title} ${j.status} ${j.message}\n${j.log.join('\n')}');
      }
    }
    return jobs;
  }

  setUpAll(() async {
    if (!available) return;
    tmp = Directory.systemTemp.createTempSync('reelsmith_e2e_');
    tc = FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe);
    expect(await tc.verify(), isTrue);
    final weird = '${tmp.path}\\Tom & Jerry ^ 100% ünïcødé (1).mp4';
    await synth(weird, ['-c:v', 'libx264', '-preset', 'ultrafast', '-g', '30', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest']);
    src = await tc.probe(weird);
    final s = '${tmp.path}\\silent.mp4';
    await synth(s, ['-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p'], seconds: 3, audio: false);
    silent = await tc.probe(s);
  });

  tearDownAll(() {
    if (!available) return;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void requireFfmpeg() {
    if (!available) markTestSkipped('bundled ffmpeg not found');
  }

  double secs(Duration d) => d.inMilliseconds / 1000;

  test('probe reads the synthesized source (unicode & shell metacharacters in path)', () {
    requireFfmpeg();
    expect(src.video!.codec, 'h264');
    expect(src.displaySize, (640, 360));
    expect(secs(src.duration), closeTo(6, 0.15));
    expect(src.hasAudio, isTrue);
  });

  test('visually lossless HEVC (CPU) + H.264 high: both finish with valid outputs', () async {
    requireFfmpeg();
    final jobs = await runAll([
      f.convert(
        media: src,
        options: const ConvertOptions(codec: VideoCodec.hevc, cpuPreset: 'ultrafast', keepOriginalIfLarger: false),
        out: outSettings,
        reserved: {},
      ),
      f.convert(
        media: src,
        options: const ConvertOptions(
          codec: VideoCodec.h264,
          container: OutputContainer.mkv,
          quality: QualityMode.high,
          cpuPreset: 'ultrafast',
          keepOriginalIfLarger: false,
        ),
        out: outSettings,
        reserved: {},
      ),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
      expect(j.progress, 1);
      final m = await tc.probe(j.outputPath);
      expect(secs(m.duration), closeTo(6, 0.2));
    }
    expect((await tc.probe(jobs[0].outputPath)).video!.codec, 'hevc');
    expect(jobs[0].outputPath, contains(r'\out\'));
  });

  test('stream-copy trim keeps codec and approximately the selected length', () async {
    requireFfmpeg();
    final j = (await runAll([
      f.convert(
        media: src,
        options: const ConvertOptions(quality: QualityMode.lossless, container: OutputContainer.mkv),
        out: outSettings.copyWith(suffix: '_copy'),
        reserved: {},
        edit: const EditSpec(trim: TrimRange(Duration(seconds: 2), Duration(seconds: 4))),
      ),
    ])).single;
    expect(j.status, JobStatus.done, reason: j.message);
    final m = await tc.probe(j.outputPath);
    expect(m.video!.codec, 'h264');
    expect(secs(m.duration), closeTo(2, 1.05), reason: 'keyframe aligned (GOP = 1 s)');
  });

  test('re-encode with trim + crop + rotate + speed produces exact geometry and length', () async {
    requireFfmpeg();
    final j = (await runAll([
      f.convert(
        media: src,
        options: const ConvertOptions(codec: VideoCodec.h264, cpuPreset: 'ultrafast'),
        out: outSettings.copyWith(suffix: '_edit'),
        reserved: {},
        edit: const EditSpec(
          trim: TrimRange(Duration(seconds: 1), Duration(seconds: 5)),
          crop: CropRect(x: 100, y: 0, width: 360, height: 360),
          rotation: 90,
          speed: 2,
        ),
      ),
    ])).single;
    expect(j.status, JobStatus.done, reason: j.message);
    final m = await tc.probe(j.outputPath);
    expect(m.displaySize, (360, 360));
    expect(secs(m.duration), closeTo(2, 0.15));
  });

  test('target size lands at or under the requested size (+10%)', () async {
    requireFfmpeg();
    final j = (await runAll([
      f.convert(
        media: src,
        options: const ConvertOptions(
          codec: VideoCodec.h264,
          quality: QualityMode.targetSize,
          targetSizeMb: 0.4,
          cpuPreset: 'ultrafast',
          keepOriginalIfLarger: false,
        ),
        out: outSettings.copyWith(suffix: '_target'),
        reserved: {},
      ),
    ])).single;
    expect(j.status, JobStatus.done, reason: j.message);
    expect(File(j.outputPath).lengthSync(), lessThan(0.4 * 1024 * 1024 * 1.1));
  });

  test('GIF with palette + animated WebP', () async {
    requireFfmpeg();
    final edit = const EditSpec(trim: TrimRange(Duration(seconds: 1), Duration(seconds: 3)));
    final jobs = await runAll([
      f.animated(media: src, gif: const GifOptions(fps: 10, width: 320), out: outSettings, reserved: {}, edit: edit),
      f.animated(
        media: src,
        gif: const GifOptions(format: AnimatedFormat.webp, fps: 10, width: 320),
        out: outSettings,
        reserved: {},
        edit: edit,
      ),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    final gif = await tc.probe(jobs[0].outputPath);
    expect(gif.video!.codec, 'gif');
    expect(gif.video!.width, 320);
    expect(File(jobs[1].outputPath).readAsBytesSync().sublist(8, 12), 'WEBP'.codeUnits);
  });

  test('snapshot (PNG, full res), frame sequence and audio extraction', () async {
    requireFfmpeg();
    final jobs = await runAll([
      f.snapshot(media: src, at: const Duration(milliseconds: 2500), format: SnapshotFormat.png, out: outSettings, reserved: {}),
      f.frames(media: src, every: const Duration(seconds: 2), format: SnapshotFormat.jpg, out: outSettings, reserved: {}),
      f.audio(media: src, format: AudioExportFormat.mp3, bitrateKbps: 128, out: outSettings, reserved: {}),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    final png = await tc.probe(jobs[0].outputPath);
    expect(png.displaySize, (640, 360));
    expect(Directory(jobs[1].outputPath).listSync().length, inInclusiveRange(3, 4));
    final mp3 = await tc.probe(jobs[2].outputPath);
    expect(mp3.hasVideo, isFalse);
    expect(mp3.audioStreams.single.codec, 'mp3');
  });

  test('merge: fast copy of identical clips and re-encode with a silent clip', () async {
    requireFfmpeg();
    final jobs = await runAll([
      f.merge(inputs: [src, src], reencode: false, options: const ConvertOptions(), out: outSettings, reserved: {}),
      f.merge(
        inputs: [src, silent],
        reencode: true,
        options: const ConvertOptions(codec: VideoCodec.h264, cpuPreset: 'ultrafast'),
        out: outSettings.copyWith(suffix: '_re'),
        reserved: {},
      ),
    ], concurrency: 1);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    expect(secs((await tc.probe(jobs[0].outputPath)).duration), closeTo(12, 0.3));
    final re = await tc.probe(jobs[1].outputPath);
    expect(secs(re.duration), closeTo(9, 0.3));
    expect(re.hasAudio, isTrue);
  });

  test('cancelling a running job kills ffmpeg and removes the partial file', () async {
    requireFfmpeg();
    final long = '${tmp.path}\\long.mkv';
    await synth(long, ['-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac'], seconds: 60);
    final media = await tc.probe(long);
    final q = JobQueue(ProcessFfmpegExecutor(tc.ffmpegPath), notifyInterval: Duration.zero);
    final j = f.convert(
      media: media,
      options: const ConvertOptions(codec: VideoCodec.av1, cpuPreset: 'veryslow'),
      out: outSettings,
      reserved: {},
    );
    q.add(j);
    for (var i = 0; i < 200 && j.progress == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    q.cancel(j);
    for (var i = 0; i < 200 && q.isBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(j.status, JobStatus.cancelled);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(File(j.outputPath).existsSync(), isFalse);
  });

  test('corrupt input fails cleanly at probe time', () async {
    requireFfmpeg();
    final bad = File('${tmp.path}\\corrupt.mp4')..writeAsBytesSync(List.generate(4096, (i) => i % 251));
    expect(() => tc.probe(bad.path), throwsA(isA<ProbeException>()));
  });

  test('hardware probe never throws and CPU is always available', () async {
    requireFfmpeg();
    await tc.probeHardware();
    for (final c in VideoCodec.values) {
      expect(tc.isAvailable(c, EncoderBackend.cpu), isTrue);
    }
  });

  test('a failing GPU encode falls back to CPU (forced with an impossible GPU)', () async {
    requireFfmpeg();
    await tc.probeHardware();
    // Choose a hardware backend that is NOT available so the first run fails.
    final missing = [EncoderBackend.amf, EncoderBackend.qsv, EncoderBackend.nvenc].where((b) => !tc.isAvailable(VideoCodec.h264, b)).firstOrNull;
    if (missing == null) {
      markTestSkipped('all GPU backends present; nothing to force-fail');
      return;
    }
    final j = (await runAll([
      f.convert(
        media: src,
        options: ConvertOptions(codec: VideoCodec.h264, backend: missing, cpuPreset: 'ultrafast', keepOriginalIfLarger: false),
        out: outSettings.copyWith(suffix: '_fb_${missing.name}'),
        reserved: {},
      ),
    ])).single;
    expect(j.status, JobStatus.done, reason: j.message);
    expect(j.usedFallback, isTrue);
  });

  test('cancel token before start returns immediately', () async {
    requireFfmpeg();
    final token = CancelToken()..cancel();
    final r = await ProcessFfmpegExecutor(tc.ffmpegPath).runArgs(['-version'], cancel: token);
    expect(r.cancelled, isTrue);
  });
}
