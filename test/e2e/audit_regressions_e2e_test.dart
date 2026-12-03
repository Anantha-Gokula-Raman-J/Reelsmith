// Real-ffmpeg regressions for _workspace/02_bug_audit.md (#2 MOV/AVI + Opus,
// #3 5.1(side) -> Opus, #4 mov_text -> MKV, #5 rotate + flip orientation,
// #13 killed child on timeout). Each test fails against the pre-fix builder.
//
//   flutter test --tags e2e test/e2e/audit_regressions_e2e_test.dart
@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/process_timeout.dart';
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
  late MediaInfo src; // 3 s 640x360 H.264 + stereo AAC
  final f = JobFactory();
  const out = OutputSettings(subfolderName: 'out');

  Future<void> ff(List<String> args) async {
    final r = await Process.run(ffmpeg, ['-hide_banner', '-y', '-loglevel', 'error', ...args]);
    if (r.exitCode != 0) throw StateError('ffmpeg failed: ${r.stderr}');
  }

  Future<List<Job>> runAll(List<Job> jobs) async {
    final q = JobQueue(ProcessFfmpegExecutor(tc.ffmpegPath), concurrency: 2, notifyInterval: Duration.zero);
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

  /// Average RGB of a [size]×[size] square at (x, y) of an image file.
  Future<List<int>> rgbAt(String image, int x, int y, {int size = 8}) async {
    final r = await Process.run(ffmpeg, [
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      image,
      '-vf',
      'crop=$size:$size:$x:$y,scale=1:1',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgb24',
      '-',
    ], stdoutEncoding: null);
    final bytes = r.stdout as List<int>;
    if (r.exitCode != 0 || bytes.length < 3) throw StateError('pixel read failed: ${r.stderr}');
    return bytes.sublist(0, 3);
  }

  bool isRed(List<int> c) => c[0] > 180 && c[1] < 80 && c[2] < 80;

  setUpAll(() async {
    if (!available) return;
    tmp = Directory.systemTemp.createTempSync('reelsmith_audit_e2e_');
    tc = FfmpegToolchain(ffmpegPath: ffmpeg, ffprobePath: ffprobe);
    expect(await tc.verify(), isTrue);
    final p = '${tmp.path}\\src.mp4';
    await ff([
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=640x360:r=30:d=3',
      '-f',
      'lavfi',
      '-i',
      'sine=f=440:d=3',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      p,
    ]);
    src = await tc.probe(p);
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

  test('#2 Opus picked for MOV / AVI output still produces a playable file (AAC / MP3)', () async {
    requireFfmpeg();
    final jobs = await runAll([
      f.convert(
        media: src,
        options: const ConvertOptions(
          container: OutputContainer.mov,
          codec: VideoCodec.h264,
          cpuPreset: 'ultrafast',
          keepOriginalIfLarger: false,
          audio: AudioMode.opus,
        ),
        out: out,
        reserved: {},
      ),
      f.convert(
        media: src,
        options: const ConvertOptions(
          container: OutputContainer.avi,
          codec: VideoCodec.h264,
          cpuPreset: 'ultrafast',
          keepOriginalIfLarger: false,
          audio: AudioMode.opus,
        ),
        out: out,
        reserved: {},
      ),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    expect((await tc.probe(jobs[0].outputPath)).audioStreams.single.codec, 'aac');
    expect((await tc.probe(jobs[1].outputPath)).audioStreams.single.codec, 'mp3');
  });

  test('#3 AC3 5.1(side) (and 2.1) audio encodes to Opus: WebM convert + Opus extraction', () async {
    requireFfmpeg();
    final rip = '${tmp.path}\\rip 51side.mkv';
    await ff([
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=320x180:r=25:d=2',
      '-f',
      'lavfi',
      '-i',
      'sine=f=440:d=2,aformat=channel_layouts=5.1(side)',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-c:a',
      'ac3',
      '-shortest',
      rip,
    ]);
    final lfe = '${tmp.path}\\two-one.mka';
    await ff(['-f', 'lavfi', '-i', 'sine=f=440:d=2,aformat=channel_layouts=2.1', '-c:a', 'flac', lfe]);
    final ripInfo = await tc.probe(rip);
    expect(ripInfo.audioStreams.single.channels, 6);
    final lfeInfo = await tc.probe(lfe);

    final jobs = await runAll([
      f.convert(
        media: ripInfo,
        options: const ConvertOptions(
          container: OutputContainer.webm,
          codec: VideoCodec.vp9,
          cpuPreset: 'ultrafast',
          keepOriginalIfLarger: false,
          quality: QualityMode.small,
        ),
        out: out,
        reserved: {},
      ),
      f.audio(
        media: ripInfo,
        format: AudioExportFormat.opus,
        bitrateKbps: 192,
        out: out.copyWith(suffix: '_x'),
        reserved: {},
      ),
      f.audio(media: lfeInfo, format: AudioExportFormat.opus, bitrateKbps: 128, out: out, reserved: {}),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    final webm = await tc.probe(jobs[0].outputPath);
    expect(webm.audioStreams.single.codec, 'opus');
    expect(webm.audioStreams.single.channels, 6, reason: '5.1(side) is remapped to 5.1, not downmixed');
    expect((await tc.probe(jobs[1].outputPath)).audioStreams.single.codec, 'opus');
    expect((await tc.probe(jobs[2].outputPath)).audioStreams.single.codec, 'opus');
  });

  test('#4 MP4 with a mov_text subtitle converts to MKV (stream copy and re-encode)', () async {
    requireFfmpeg();
    final srt = File('${tmp.path}\\subs.srt')..writeAsStringSync('1\n00:00:00,000 --> 00:00:02,000\nHello\n\n');
    final phone = '${tmp.path}\\phone subs.mp4';
    await ff(['-i', src.path, '-i', srt.path, '-map', '0', '-map', '1', '-c:v', 'copy', '-c:a', 'copy', '-c:s', 'mov_text', phone]);
    final info = await tc.probe(phone);
    expect(info.subtitleCodecs, ['mov_text']);

    final jobs = await runAll([
      f.convert(
        media: info,
        options: const ConvertOptions(container: OutputContainer.mkv, quality: QualityMode.lossless, keepOriginalIfLarger: false),
        out: out,
        reserved: {},
      ),
      f.convert(
        media: info,
        options: const ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.h264, cpuPreset: 'ultrafast', keepOriginalIfLarger: false),
        out: out.copyWith(suffix: '_re'),
        reserved: {},
      ),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
      final o = await tc.probe(j.outputPath);
      expect(o.subtitleCodecs, ['subrip'], reason: 'subtitle kept as SRT');
    }
  });

  test('#5 rotate 90 + flip H: output orientation matches the editor preview (flip, then rotate)', () async {
    requireFfmpeg();
    // Blue frame with a red block in the top-left corner.
    final marked = '${tmp.path}\\marked.mp4';
    await ff([
      '-f',
      'lavfi',
      '-i',
      'color=c=blue:s=320x180:r=10:d=1,drawbox=x=0:y=0:w=80:h=45:color=red:t=fill',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-pix_fmt',
      'yuv444p',
      '-qp',
      '0',
      marked,
    ]);
    final media = await tc.probe(marked);
    const edit = EditSpec(rotation: 90, flipH: true);
    final jobs = await runAll([
      f.snapshot(media: media, at: const Duration(milliseconds: 300), format: SnapshotFormat.png, out: out, reserved: {}, edit: edit),
      f.convert(
        media: media,
        options: const ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.h264, cpuPreset: 'ultrafast', keepOriginalIfLarger: false),
        out: out,
        reserved: {},
        edit: edit,
      ),
    ]);
    for (final j in jobs) {
      expect(j.status, JobStatus.done, reason: j.message);
    }
    // Preview: Transform.flip moves the marker top-left -> top-right, then
    // RotatedBox (90° clockwise) moves top-right -> bottom-right. Output is 180x320.
    for (final image in [jobs[0].outputPath, jobs[1].outputPath]) {
      expect(isRed(await rgbAt(image, 180 - 12, 320 - 12)), isTrue, reason: '$image: marker must be bottom-right');
      expect(isRed(await rgbAt(image, 4, 4)), isFalse, reason: '$image: top-left would mean rotate-then-flip');
    }
  });

  test('#13 runWithTimeout kills the child process on timeout', () async {
    requireFfmpeg();
    late Process child;
    final sw = Stopwatch()..start();
    await expectLater(
      runWithTimeout(
        ffmpeg,
        ['-hide_banner', '-nostdin', '-loglevel', 'error', '-re', '-f', 'lavfi', '-i', 'anullsrc', '-t', '120', '-f', 'null', '-'],
        timeout: const Duration(seconds: 1),
        onStarted: (p) => child = p,
      ),
      throwsA(isA<TimeoutException>()),
    );
    // The child is really gone (a plain Process.run(...).timeout() leaves it running for 120 s).
    await child.exitCode.timeout(const Duration(seconds: 5));
    expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
    // Normal runs still return output and the exit code.
    final ok = await runWithTimeout(ffmpeg, ['-hide_banner', '-version'], timeout: const Duration(seconds: 20));
    expect(ok.exitCode, 0);
    expect(ok.stdout, contains('ffmpeg version'));
  });
}
