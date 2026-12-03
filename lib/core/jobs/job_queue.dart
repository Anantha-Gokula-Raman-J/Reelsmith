import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ffmpeg/command_builder.dart';
import '../ffmpeg/ffmpeg_runner.dart';
import '../ffmpeg/progress_parser.dart';
import '../util/path_utils.dart';
import 'job.dart';

/// Snapshot of the whole queue for progress UIs and the taskbar.
class QueueStats {
  const QueueStats({required this.total, required this.finished, required this.failed, required this.running, required this.overall});
  final int total;
  final int finished;
  final int failed;
  final int running;

  /// Duration-weighted 0..1 progress of every job currently in the list.
  final double overall;

  bool get isBusy => running > 0 || finished < total;
}

/// Runs [Job]s through an [MediaExecutor] with bounded concurrency.
///
/// Invariants (covered by test/core/job_queue_test.dart):
///  * at most [concurrency] jobs are `running` at any time,
///  * a job reaches exactly one terminal status,
///  * failed/cancelled jobs never leave a partial output file behind,
///  * a hardware failure retries once with the CPU fallback command,
///  * listeners are notified at most every [notifyInterval] for progress.
class JobQueue extends ChangeNotifier {
  JobQueue(this._executor, {this.concurrency = 1, this.notifyInterval = const Duration(milliseconds: 120)});

  MediaExecutor _executor;
  int concurrency;
  final Duration notifyInterval;

  final List<Job> _jobs = [];
  final Map<String, CancelToken> _tokens = {};
  bool _paused = false;
  Timer? _notifyTimer;
  bool _disposed = false;

  /// Called once per job when it reaches a terminal status.
  void Function(Job job)? onJobFinished;

  /// Called when the queue goes from busy to idle.
  void Function(QueueStats stats)? onQueueDrained;

  List<Job> get jobs => List.unmodifiable(_jobs);
  bool get paused => _paused;

  set executor(MediaExecutor e) => _executor = e;

  /// Output paths that are claimed by unfinished jobs (so the planner can
  /// avoid two jobs writing to the same file).
  Set<String> get reservedOutputs => _jobs.where((j) => j.status.isActive).map((j) => j.outputPath).toSet();

  /// Source paths read by unfinished jobs: a new job must never write to one
  /// of them (rule 3), even when its own input is a different file.
  Set<String> get activeInputs => {for (final j in _jobs.where((j) => j.status.isActive)) ...j.inputPaths};

  QueueStats get stats {
    var finished = 0, failed = 0, running = 0;
    double weightSum = 0, done = 0;
    for (final j in _jobs) {
      weightSum += j.weight;
      if (j.status.isFinished) {
        finished++;
        done += j.weight;
        if (j.status == JobStatus.failed) failed++;
      } else {
        if (j.status == JobStatus.running) running++;
        done += j.weight * j.progress;
      }
    }
    return QueueStats(total: _jobs.length, finished: finished, failed: failed, running: running, overall: weightSum == 0 ? 0 : (done / weightSum).clamp(0, 1));
  }

  bool get isBusy => _jobs.any((j) => j.status.isActive);

  void addAll(Iterable<Job> jobs) {
    _jobs.addAll(jobs);
    _notifyNow();
    _pump();
  }

  void add(Job job) => addAll([job]);

  void setPaused(bool value) {
    _paused = value;
    _notifyNow();
    if (!value) _pump();
  }

  void cancel(Job job) {
    if (job.status == JobStatus.queued) {
      _finish(job, JobStatus.cancelled, 'Cancelled');
      _pump();
    } else if (job.status == JobStatus.running) {
      _tokens[job.id]?.cancel();
    }
  }

  void cancelAll() {
    for (final j in _jobs.toList()) {
      cancel(j);
    }
  }

  /// Re-queues a finished job (same command, same output path).
  ///
  /// Refused (returns false, job message explains) when another job now owns
  /// that output: an unfinished job reserves it, or a finished job produced
  /// it. Running both would write one file twice, and a failure of either
  /// would delete the other's result.
  bool retry(Job job) {
    if (!job.status.isFinished) return false;
    if (job.outputPath.isNotEmpty) {
      final owner = _jobs.where((o) => !identical(o, job) && samePath(o.outputPath, job.outputPath) && (o.status.isActive || o.status == JobStatus.done));
      if (owner.isNotEmpty) {
        job.setStatus(job.status, 'Can’t retry: a newer job writes ${fileName(job.outputPath)}. Start the export again instead.');
        _notifyNow();
        return false;
      }
    }
    job
      ..progress = 0
      ..speed = null
      ..eta = null
      ..outputSize = null
      ..startedAt = null
      ..finishedAt = null
      ..usedFallback = false
      ..setStatus(JobStatus.queued);
    _notifyNow();
    _pump();
    return true;
  }

  void remove(Job job) {
    if (job.status == JobStatus.running) return;
    _jobs.remove(job);
    _notifyNow();
  }

  void clearFinished() {
    _jobs.removeWhere((j) => j.status.isFinished);
    _notifyNow();
  }

  void _pump() {
    if (_paused || _disposed) return;
    var running = _jobs.where((j) => j.status == JobStatus.running).length;
    for (final job in _jobs) {
      if (running >= concurrency) break;
      if (job.status != JobStatus.queued) continue;
      running++;
      job.setStatus(JobStatus.running, 'Starting…');
      unawaited(_run(job));
    }
  }

  Future<void> _run(Job job) async {
    final token = CancelToken();
    _tokens[job.id] = token;
    job.startedAt = DateTime.now();
    _notifyNow();
    try {
      final outDir = job.outputIsDirectory ? job.outputPath : dirName(job.outputPath);
      Directory(outDir).createSync(recursive: true);

      var result = await _runCommand(job, job.command, token);
      if (!result.ok && !result.cancelled && job.fallback != null) {
        job.addLog('Hardware encoder failed (exit ${result.exitCode}). Retrying with CPU encoder…');
        job.usedFallback = true;
        job.progress = 0;
        _deletePartial(job);
        result = await _runCommand(job, job.fallback!, token);
      }

      if (result.cancelled) {
        _deletePartial(job);
        _finish(job, JobStatus.cancelled, 'Cancelled');
      } else if (!result.ok) {
        _deletePartial(job);
        _finish(job, JobStatus.failed, _summarizeError(result.stderrTail, result.exitCode));
      } else {
        _completeSuccess(job);
      }
    } catch (e) {
      _deletePartial(job);
      _finish(job, JobStatus.failed, 'Error: $e');
    } finally {
      _tokens.remove(job.id);
      _pump();
      if (!isBusy) onQueueDrained?.call(stats);
    }
  }

  Future<RunResult> _runCommand(Job job, BuiltCommand cmd, CancelToken token) async {
    for (final w in cmd.warnings) {
      job.addLog('Note: $w');
    }
    final temps = <File>[];
    cmd.tempFiles.forEach((path, content) {
      final f = File(path)..writeAsStringSync(content);
      temps.add(f);
    });
    job.addLog(cmd.task != null ? 'task ${cmd.task}' : 'ffmpeg ${cmd.args.map(_quote).join(' ')}');
    try {
      return await _executor.run(
        cmd,
        cancel: token,
        onLog: (line) {
          job.addLog(line);
          _scheduleNotify();
        },
        onProgress: (ProgressSample s) {
          final f = s.fraction != null ? s.fraction!.clamp(0.0, 0.995) : progressFraction(s.outTime, cmd.expectedDuration);
          if (f > job.progress) job.progress = f;
          job.speed = s.speed;
          if (s.speed != null && s.speed! > 0 && s.outTime != null) {
            final remaining = cmd.expectedDuration - s.outTime!;
            job.eta = remaining.isNegative ? Duration.zero : Duration(microseconds: (remaining.inMicroseconds / s.speed!).round());
          }
          job.setStatus(JobStatus.running, s.done ? 'Finalizing…' : 'Processing');
          _scheduleNotify();
        },
      );
    } finally {
      for (final f in temps) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  void _completeSuccess(Job job) {
    if (job.outputIsDirectory) {
      final dir = Directory(job.outputPath);
      final count = dir.existsSync() ? dir.listSync().whereType<File>().length : 0;
      if (count == 0) {
        _finish(job, JobStatus.failed, 'No frames were written.');
      } else {
        _finish(job, JobStatus.done, '$count frames');
      }
      return;
    }
    final out = File(job.outputPath);
    if (!out.existsSync() || out.lengthSync() == 0) {
      _deletePartial(job);
      _finish(job, JobStatus.failed, 'FFmpeg finished but produced no output.');
      return;
    }
    job.outputSize = out.lengthSync();
    final src = job.sourceSize;
    if (job.keepOriginalIfLarger && src != null && src > 0 && job.outputSize! >= src) {
      _deletePartial(job);
      final size = job.outputSize;
      job.outputSize = null;
      _finish(job, JobStatus.skipped, 'Output (${_mb(size!)}) was not smaller than the source (${_mb(src)}); kept original.');
      return;
    }
    _finish(job, JobStatus.done, job.usedFallback ? 'Done (CPU fallback)' : 'Done');
  }

  static String _mb(int b) => '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';

  void _finish(Job job, JobStatus status, String message) {
    if (job.status.isFinished) return; // exactly one terminal transition
    job.setStatus(status, message);
    job.finishedAt = DateTime.now();
    if (status == JobStatus.done) job.progress = 1;
    job.eta = null;
    _notifyNow();
    onJobFinished?.call(job);
  }

  void _deletePartial(Job job) {
    try {
      if (job.outputIsDirectory) {
        // The frames folder is unique per job (JobFactory.frames), so the
        // numbered frames in it are this job's partial output. Only files
        // named like the sequence are removed; anything else keeps the folder.
        final d = Directory(job.outputPath);
        if (!d.existsSync() || job.inputPaths.any((i) => samePath(i, job.outputPath))) return;
        for (final f in d.listSync().whereType<File>()) {
          if (_framePattern.hasMatch(fileName(f.path))) f.deleteSync();
        }
        if (d.listSync().isEmpty) d.deleteSync();
        return;
      }
      final f = File(job.outputPath);
      if (f.existsSync() && !job.inputPaths.any((i) => samePath(i, job.outputPath))) f.deleteSync();
    } catch (_) {
      // File may still be locked for a moment after kill; not fatal.
    }
  }

  /// Picks the most useful line from FFmpeg's stderr for the UI.
  static String _summarizeError(String tail, int code) {
    final lines = tail.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return 'FFmpeg exited with code $code';
    final interesting = lines.lastWhere(
      (l) => RegExp(r'error|invalid|not supported|no such|permission|denied|failed|cannot|unable', caseSensitive: false).hasMatch(l),
      orElse: () => lines.last,
    );
    return interesting.length > 220 ? '${interesting.substring(0, 220)}…' : interesting;
  }

  /// Names written by `sequencePattern` (`frame_%05d.<ext>`, both engines).
  static final _framePattern = RegExp(r'^frame_\d{5,}\.[A-Za-z0-9]+$');

  static String _quote(String a) => a.contains(' ') || a.isEmpty ? '"$a"' : a;

  void _scheduleNotify() {
    if (_notifyTimer != null || _disposed) return;
    _notifyTimer = Timer(notifyInterval, () {
      _notifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  void _notifyNow() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _notifyTimer?.cancel();
    for (final t in _tokens.values) {
      t.cancel();
    }
    super.dispose();
  }
}
