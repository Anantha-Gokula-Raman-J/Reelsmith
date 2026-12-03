import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_factory.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';

import '../support/fakes.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('reelsmith_test_'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Job job(String name, {BuiltCommand? fallback, int seconds = 40, int? sourceSize, bool keepIfLarger = false}) {
    final out = '${tmp.path}\\out\\$name';
    return Job(
      id: name,
      kind: JobKind.convert,
      title: name,
      inputPaths: ['${tmp.path}\\$name.src'],
      outputPath: out,
      command: BuiltCommand(
        args: ['-i', 'x', out],
        expectedDuration: Duration(seconds: seconds),
      ),
      fallback: fallback,
      sourceSize: sourceSize,
      keepOriginalIfLarger: keepIfLarger,
    );
  }

  Future<void> drain(JobQueue q) async {
    for (var i = 0; i < 400 && q.isBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('JobQueue', () {
    test('single job reports progress then completes at 100%', () async {
      final exec = FakeExecutor(stepDelay: const Duration(milliseconds: 2));
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final seen = <double>[];
      q.addListener(() => seen.add(q.stats.overall));
      final j = job('a.mp4');
      q.add(j);
      await drain(q);
      expect(j.status, JobStatus.done);
      expect(j.progress, 1);
      expect(q.stats.overall, 1);
      expect(seen.where((v) => v > 0 && v < 1), isNotEmpty, reason: 'intermediate % must be published');
      expect(File(j.outputPath).existsSync(), isTrue);
    });

    test('respects concurrency and runs every job exactly once', () async {
      final exec = FakeExecutor(stepDelay: const Duration(milliseconds: 3));
      final q = JobQueue(exec, concurrency: 2, notifyInterval: Duration.zero);
      final jobs = List.generate(6, (i) => job('$i.mp4'));
      final finished = <String>[];
      q.onJobFinished = (j) => finished.add(j.id);
      q.addAll(jobs);
      await drain(q);
      expect(exec.maxConcurrent, 2);
      expect(exec.calls.length, 6);
      expect(finished..sort(), jobs.map((j) => j.id).toList()..sort());
      expect(jobs.every((j) => j.status == JobStatus.done), isTrue);
    });

    test('overall % is duration weighted', () async {
      final exec = FakeExecutor()..hold = true;
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final long = job('long.mp4', seconds: 300);
      final short = job('short.mp4', seconds: 10);
      q.addAll([short, long]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      short.progress = 1; // pretend short is almost done
      expect(q.stats.overall, closeTo(10 / 310, 0.001));
      exec.releaseAll();
      q.cancelAll();
      await drain(q);
    });

    test('hardware failure retries once with CPU fallback and deletes partial output', () async {
      final exec = FakeExecutor(exitCodes: [1, 0]);
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final fb = BuiltCommand(args: const ['-c:v', 'libx264', 'PLACEHOLDER'], expectedDuration: const Duration(seconds: 40));
      final j = job('hw.mp4', fallback: fb);
      final fixed = BuiltCommand(args: [...fb.args.take(2), j.outputPath], expectedDuration: fb.expectedDuration);
      final j2 = Job(id: j.id, kind: j.kind, title: j.title, inputPaths: j.inputPaths, outputPath: j.outputPath, command: j.command, fallback: fixed);
      q.add(j2);
      await drain(q);
      expect(exec.calls.length, 2);
      expect(exec.calls[1], contains('libx264'));
      expect(j2.status, JobStatus.done);
      expect(j2.usedFallback, isTrue);
      expect(j2.message, contains('CPU'));
      expect(j2.log.join('\n'), contains('Retrying with CPU'));
    });

    test('failure without fallback: failed status, readable message, no partial file', () async {
      final q = JobQueue(FakeExecutor(exitCodes: [1]), notifyInterval: Duration.zero);
      final j = job('bad.mp4');
      q.add(j);
      await drain(q);
      expect(j.status, JobStatus.failed);
      expect(j.message, contains('Error'));
      expect(File(j.outputPath).existsSync(), isFalse);
    });

    test('cancel running job -> cancelled, partial output removed, queue continues', () async {
      final exec = FakeExecutor()..hold = true;
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final a = job('a.mp4'), b = job('b.mp4');
      q.addAll([a, b]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(a.status, JobStatus.running);
      expect(b.status, JobStatus.queued);
      File(a.outputPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('partial');
      q.cancel(a);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a.status, JobStatus.cancelled);
      expect(File(a.outputPath).existsSync(), isFalse);
      expect(b.status, JobStatus.running);
      exec.hold = false;
      exec.releaseAll();
      await drain(q);
      expect(b.status, JobStatus.done);
    });

    test('cancel queued job never runs it; terminal status is final', () async {
      final exec = FakeExecutor()..hold = true;
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final a = job('a.mp4'), b = job('b.mp4');
      q.addAll([a, b]);
      q.cancel(b);
      expect(b.status, JobStatus.cancelled);
      q.cancel(b); // idempotent
      exec.hold = false;
      exec.releaseAll();
      await drain(q);
      expect(exec.calls.length, 1);
      expect(b.status, JobStatus.cancelled);
    });

    test('pause stops new jobs from starting; resume continues', () async {
      final exec = FakeExecutor();
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      q.setPaused(true);
      final a = job('a.mp4');
      q.add(a);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(a.status, JobStatus.queued);
      q.setPaused(false);
      await drain(q);
      expect(a.status, JobStatus.done);
    });

    test('keep original if larger -> skipped and output deleted', () async {
      final q = JobQueue(FakeExecutor(outputBytes: 500), notifyInterval: Duration.zero);
      final j = job('big.mp4', sourceSize: 400, keepIfLarger: true);
      q.add(j);
      await drain(q);
      expect(j.status, JobStatus.skipped);
      expect(File(j.outputPath).existsSync(), isFalse);
    });

    test('zero-byte output is treated as failure', () async {
      final q = JobQueue(FakeExecutor(outputBytes: 0), notifyInterval: Duration.zero);
      final j = job('empty.mp4');
      q.add(j);
      await drain(q);
      expect(j.status, JobStatus.failed);
    });

    test('retry re-runs a failed job; clearFinished keeps active ones', () async {
      final exec = FakeExecutor(exitCodes: [1, 0]);
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final j = job('r.mp4');
      q.add(j);
      await drain(q);
      expect(j.status, JobStatus.failed);
      q.retry(j);
      await drain(q);
      expect(j.status, JobStatus.done);
      q.clearFinished();
      expect(q.jobs, isEmpty);
    });

    test('audit #11: retry is refused when a newer job owns the same output', () async {
      final exec = FakeExecutor(exitCodes: [1]);
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final a = job('x.mp4');
      q.add(a);
      await drain(q);
      expect(a.status, JobStatus.failed);
      // The user converts x again: the planner hands out the same (now free) path.
      exec.hold = true;
      final b = job('x.mp4');
      q.add(b);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(b.status, JobStatus.running);
      expect(q.retry(a), isFalse);
      expect(a.status, JobStatus.failed, reason: 'two jobs must never write one file');
      expect(a.message, contains('retry'));
      exec
        ..hold = false
        ..releaseAll();
      await drain(q);
      expect(b.status, JobStatus.done);
      // B's finished output is protected as well: a failing retry of A would delete it.
      expect(q.retry(a), isFalse);
      expect(File(b.outputPath).existsSync(), isTrue);
      // Once B is gone from the list, retry works again.
      q.remove(b);
      expect(q.retry(a), isTrue);
      await drain(q);
      expect(a.status, JobStatus.done);
    });

    test('audit #12: cancelled frame export removes its frames and folder; foreign files survive', () async {
      final exec = FakeExecutor()..hold = true;
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      Job framesJob(String name) {
        final dir = '${tmp.path}\\$name';
        return Job(
          id: name,
          kind: JobKind.frames,
          title: name,
          inputPaths: ['${tmp.path}\\clip.mp4'],
          outputPath: dir,
          outputIsDirectory: true,
          command: BuiltCommand(args: ['-i', 'clip.mp4', '$dir\\frame_%05d.png'], expectedDuration: const Duration(seconds: 10)),
        );
      }

      final a = framesJob('clip_frames'), b = framesJob('other_frames');
      q.addAll([a, b]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(a.status, JobStatus.running);
      for (var i = 1; i <= 3; i++) {
        File('${a.outputPath}\\frame_0000$i.png').writeAsBytesSync([1]);
      }
      q.cancel(a);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a.status, JobStatus.cancelled);
      expect(Directory(a.outputPath).existsSync(), isFalse, reason: 'no partial frames may be left behind');

      // A folder that also holds an unrelated file keeps that file (and itself).
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(b.status, JobStatus.running);
      File('${b.outputPath}\\frame_00001.jpg').writeAsBytesSync([1]);
      File('${b.outputPath}\\notes.txt').writeAsStringSync('mine');
      q.cancel(b);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File('${b.outputPath}\\frame_00001.jpg').existsSync(), isFalse);
      expect(File('${b.outputPath}\\notes.txt').existsSync(), isTrue);
    });

    test('activeInputs lists the sources of unfinished jobs only', () async {
      final exec = FakeExecutor(exitCodes: [0])..hold = true;
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final a = job('a.mp4'), b = job('b.mp4');
      q.addAll([a, b]);
      expect(q.activeInputs, {...a.inputPaths, ...b.inputPaths});
      exec
        ..hold = false
        ..releaseAll();
      await drain(q);
      expect(q.activeInputs, isEmpty);
    });

    test('onQueueDrained fires when the last job finishes', () async {
      final q = JobQueue(FakeExecutor(), notifyInterval: Duration.zero);
      final drained = Completer<QueueStats>();
      q.onQueueDrained = (s) => drained.isCompleted ? null : drained.complete(s);
      q.addAll([job('1.mp4'), job('2.mp4')]);
      final s = await drained.future.timeout(const Duration(seconds: 2));
      expect(s.finished, 2);
    });

    test('temp files are written before the run and removed after', () async {
      final exec = FakeExecutor();
      final q = JobQueue(exec, notifyInterval: Duration.zero);
      final list = '${tmp.path}\\list.txt';
      final out = '${tmp.path}\\m.mp4';
      q.add(
        Job(
          id: 'm',
          kind: JobKind.merge,
          title: 'm',
          inputPaths: const [],
          outputPath: out,
          command: BuiltCommand(args: [out], expectedDuration: const Duration(seconds: 1), tempFiles: {list: "file 'a'"}),
        ),
      );
      await drain(q);
      expect(File(list).existsSync(), isFalse);
    });
  });

  group('JobFactory output planning', () {
    final existing = <String>{};
    final f = JobFactory(exists: (p) => existing.contains(p.toLowerCase()), tempDir: () => r'C:\tmp');
    setUp(existing.clear);
    final media = Fixtures.media(r'C:\Videos\clip.mp4');

    test('default: Mp4Files subfolder next to the source (legacy behaviour)', () {
      final j = f.convert(media: media, options: const ConvertOptions(), out: const OutputSettings(), reserved: {});
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip.mp4');
      expect(j.status, JobStatus.queued);
    });

    test('never overwrites the source in same-folder mode', () {
      final j = f.convert(
        media: media,
        options: const ConvertOptions(),
        out: const OutputSettings(location: OutputLocation.sameFolder, overwrite: OverwritePolicy.overwrite),
        reserved: {},
      );
      expect(j.outputPath, r'C:\Videos\clip (compressed).mp4');
    });

    test('audit #1: overwrite never targets another protected source (a.mkv next to a.mp4)', () {
      existing.addAll([r'c:\v\a.mkv', r'c:\v\a.mp4']);
      final mkv = Fixtures.media(r'C:\v\a.mkv');
      const same = OutputSettings(location: OutputLocation.sameFolder, overwrite: OverwritePolicy.overwrite);
      final j = f.convert(media: mkv, options: const ConvertOptions(), out: same, reserved: {}, protectedPaths: [r'C:\v\a.mp4']);
      expect(j.outputPath, isNot(equalsIgnoringCase(r'C:\v\a.mp4')));
      expect(j.outputPath, r'C:\v\a (compressed).mp4');
      // Even when "(compressed)" is itself a protected source, a free name is picked.
      final k = f.convert(media: mkv, options: const ConvertOptions(), out: same, reserved: {}, protectedPaths: [r'C:\v\a.mp4', r'C:\v\A (compressed).mp4']);
      expect(k.outputPath, r'C:\v\a (compressed) (2).mp4');
      // Every factory method honours protectedPaths.
      final audio = f.audio(media: mkv, format: AudioExportFormat.mp3, bitrateKbps: 192, out: same, reserved: {}, protectedPaths: [r'C:\v\a.mp3']);
      expect(audio.outputPath, r'C:\v\a (compressed).mp3');
      final gif = f.animated(media: mkv, gif: const GifOptions(), out: same, reserved: {}, protectedPaths: [r'C:\v\a.gif']);
      expect(gif.outputPath, r'C:\v\a (compressed).gif');
      // Without protection the overwrite policy keeps the plain name (unchanged behaviour).
      expect(f.convert(media: mkv, options: const ConvertOptions(), out: same, reserved: {}).outputPath, r'C:\v\a.mp4');
    });

    test('rename policy avoids existing and reserved names', () {
      existing.add(r'c:\videos\mp4files\clip.mp4');
      final j = f.convert(media: media, options: const ConvertOptions(), out: const OutputSettings(), reserved: {r'C:\Videos\Mp4Files\clip (2).mp4'});
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip (3).mp4');
    });

    test('skip policy yields a skipped job when output exists', () {
      existing.add(r'c:\videos\mp4files\clip.mp4');
      final j = f.convert(
        media: media,
        options: const ConvertOptions(),
        out: const OutputSettings(overwrite: OverwritePolicy.skip),
        reserved: {},
      );
      expect(j.status, JobStatus.skipped);
    });

    test('overwrite policy still de-duplicates against other queued jobs', () {
      final j = f.convert(
        media: media,
        options: const ConvertOptions(),
        out: const OutputSettings(overwrite: OverwritePolicy.overwrite),
        reserved: {r'C:\Videos\Mp4Files\clip.mp4'},
      );
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip (2).mp4');
    });

    test('custom folder, suffix and sanitization', () {
      final j = f.convert(
        media: media,
        options: const ConvertOptions(container: OutputContainer.mkv),
        out: const OutputSettings(location: OutputLocation.custom, customFolder: r'D:\Out', suffix: '_small?'),
        reserved: {},
      );
      expect(j.outputPath, r'D:\Out\clip_small_.mkv');
    });

    test('custom location without a folder falls back to subfolder', () {
      final j = f.convert(
        media: media,
        options: const ConvertOptions(),
        out: const OutputSettings(location: OutputLocation.custom),
        reserved: {},
      );
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip.mp4');
    });

    test('hardware backend gets a CPU fallback; stream copy does not', () {
      final hw = f.convert(
        media: media,
        options: const ConvertOptions(backend: EncoderBackend.nvenc, codec: VideoCodec.hevc),
        out: const OutputSettings(),
        reserved: {},
      );
      expect(hw.fallback, isNotNull);
      expect(hw.fallback!.args, contains('libx265'));
      final copy = f.convert(
        media: media,
        options: const ConvertOptions(quality: QualityMode.lossless, backend: EncoderBackend.nvenc),
        out: const OutputSettings(),
        reserved: {},
      );
      expect(copy.fallback, isNull);
    });

    test('keep-if-larger only applies to whole-file compression', () {
      final whole = f.convert(media: media, options: const ConvertOptions(), out: const OutputSettings(), reserved: {});
      expect(whole.keepOriginalIfLarger, isTrue);
      final trimmed = f.convert(
        media: media,
        options: const ConvertOptions(),
        out: const OutputSettings(),
        reserved: {},
        edit: const EditSpec(trim: TrimRange(Duration.zero, Duration(seconds: 5))),
      );
      expect(trimmed.keepOriginalIfLarger, isFalse);
    });

    test('invalid option combos become failed jobs instead of throwing', () {
      final j = f.convert(
        media: media,
        options: const ConvertOptions(quality: QualityMode.lossless),
        out: const OutputSettings(),
        reserved: {},
        edit: const EditSpec(rotation: 90),
      );
      expect(j.status, JobStatus.failed);
      expect(j.message, contains('stream copy'));
    });

    test('snapshot names include the timestamp and are filesystem safe', () {
      final j = f.snapshot(
        media: media,
        at: const Duration(minutes: 1, seconds: 2, milliseconds: 30),
        format: SnapshotFormat.png,
        out: const OutputSettings(),
        reserved: {},
      );
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip_01-02_030.png');
    });

    test('frames go to their own folder', () {
      final j = f.frames(media: media, every: const Duration(seconds: 1), format: SnapshotFormat.jpg, out: const OutputSettings(), reserved: {});
      expect(j.outputIsDirectory, isTrue);
      expect(j.outputPath, r'C:\Videos\Mp4Files\clip_frames');
      expect(j.command.args.last, r'C:\Videos\Mp4Files\clip_frames\frame_%05d.jpg');
    });

    test('merge output never collides with any input', () {
      final a = Fixtures.media(r'C:\Videos\a.mp4');
      final b = Fixtures.media(r'C:\Videos\a_merged.mp4');
      final j = f.merge(
        inputs: [a, b],
        reencode: false,
        options: const ConvertOptions(),
        out: const OutputSettings(location: OutputLocation.sameFolder),
        reserved: {},
      );
      expect(j.outputPath, isNot(equalsIgnoringCase(b.path)));
      expect(j.command.tempFiles.keys.single, startsWith(r'C:\tmp\concat_'));
    });
  });

  group('Settings persistence', () {
    test('round trip', () {
      final path = '${tmp.path}\\settings.json';
      final store = SettingsStore(path);
      const s = AppSettings(
        convert: ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.av1, quality: QualityMode.targetSize, targetSizeMb: 8),
        output: OutputSettings(location: OutputLocation.custom, customFolder: r'D:\x', suffix: '_s'),
        gif: GifOptions(fps: 20, width: 320, dither: GifDither.bayer, loop: false),
        concurrency: 3,
      );
      store.save(s);
      final l = store.load();
      expect(l.convert.codec, VideoCodec.av1);
      expect(l.convert.targetSizeMb, 8);
      expect(l.output.customFolder, r'D:\x');
      expect(l.gif.dither, GifDither.bayer);
      expect(l.gif.loop, isFalse);
      expect(l.concurrency, 3);
    });

    test('corrupt or hostile values fall back to defaults', () {
      final path = '${tmp.path}\\settings.json';
      File(path).writeAsStringSync('{"convert":{"container":"zip","codec":"h264","customQuality":999},"concurrency":99,"gif":{"fps":-4}}');
      final l = SettingsStore(path).load();
      expect(l.convert.container, OutputContainer.mp4);
      expect(l.convert.customQuality, 63, reason: 'clamped to the widest (AV1/VP9) scale; the builder clamps per codec');
      expect(l.concurrency, 4);
      expect(l.gif.fps, 1);
      File(path).writeAsStringSync('{{{{');
      expect(SettingsStore(path).load().concurrency, 1);
    });

    test('missing file -> defaults (Mp4Files subfolder, visually lossless)', () {
      final l = SettingsStore('${tmp.path}\\nope.json').load();
      expect(l.output.subfolderName, 'Mp4Files');
      expect(l.convert.quality, QualityMode.visuallyLossless);
    });
  });

  group('EditSpec', () {
    const total = Duration(seconds: 60);
    test('validate catches bad trims, speed, crop', () {
      expect(const EditSpec(trim: TrimRange(Duration(seconds: 5), Duration(seconds: 5))).validate(duration: total), isNotEmpty);
      expect(const EditSpec(trim: TrimRange(Duration(seconds: 5), Duration(seconds: 70))).validate(duration: total), isNotEmpty);
      expect(const EditSpec(trim: TrimRange(Duration(seconds: 5), Duration(milliseconds: 5050))).validate(duration: total), isNotEmpty);
      expect(const EditSpec(speed: 8).validate(duration: total), isNotEmpty);
      expect(const EditSpec(crop: CropRect(x: 0, y: 0, width: 2000, height: 10)).validate(duration: total, srcWidth: 1920, srcHeight: 1080), isNotEmpty);
      expect(const EditSpec(trim: TrimRange(Duration(seconds: 5), Duration(seconds: 10)), speed: 2).validate(duration: total), isEmpty);
    });

    test('trim alone does not require a video filter', () {
      expect(const EditSpec(trim: TrimRange(Duration.zero, Duration(seconds: 3))).needsVideoFilter, isFalse);
      expect(const EditSpec(flipH: true).needsVideoFilter, isTrue);
    });

    test('rotation is normalized to 0..270', () {
      expect(EditSpec.empty.copyWith(rotation: -90).rotation, 270);
      expect(EditSpec.empty.copyWith(rotation: 450).rotation, 90);
    });

    test('centeredAspect fits inside and is even', () {
      final r = CropRect.centeredAspect(1920, 1080, 9 / 16);
      expect(r.fitsIn(1920, 1080), isTrue);
      expect(r.height, 1080);
      expect(r.width.isEven && r.x.isEven, isTrue);
    });
  });
}
