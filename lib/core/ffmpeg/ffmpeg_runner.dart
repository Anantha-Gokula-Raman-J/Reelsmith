import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'command_builder.dart';
import 'progress_parser.dart';

/// Cooperative cancellation handle shared between the queue and a running
/// process.
class CancelToken {
  final _completer = Completer<void>();
  bool get isCancelled => _completer.isCompleted;
  Future<void> get whenCancelled => _completer.future;
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

class RunResult {
  const RunResult({required this.exitCode, required this.stderrTail, this.cancelled = false});
  final int exitCode;
  final String stderrTail;
  final bool cancelled;
  bool get ok => exitCode == 0 && !cancelled;
}

/// Executes a [BuiltCommand] for the job queue. Implementations:
/// [ProcessFfmpegExecutor] (Windows, `cmd.args`), `AndroidMediaExecutor`
/// (Android, `cmd.task` over a platform channel), `FakeExecutor` (tests).
abstract class MediaExecutor {
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel});
}

/// Runs the real ffmpeg.exe as a direct child process (no shell, so paths
/// containing `&`, `^`, `%` or unicode are passed safely).
class ProcessFfmpegExecutor implements MediaExecutor {
  ProcessFfmpegExecutor(this.ffmpegPath);
  final String ffmpegPath;

  @override
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel}) =>
      runArgs(cmd.args, onProgress: onProgress, onLog: onLog, cancel: cancel);

  Future<RunResult> runArgs(
    List<String> args, {
    void Function(ProgressSample sample)? onProgress,
    void Function(String line)? onLog,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return const RunResult(exitCode: -1, stderrTail: 'Cancelled', cancelled: true);
    final Process proc;
    try {
      proc = await Process.start(ffmpegPath, args, runInShell: false);
    } on ProcessException catch (e) {
      return RunResult(exitCode: -1, stderrTail: 'Could not start FFmpeg: ${e.message}');
    }
    final parser = ProgressParser();
    final tail = <String>[];
    var cancelled = false;

    final outDone = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) {
      final sample = parser.addLine(line);
      if (sample != null) onProgress?.call(sample);
    }).asFuture<void>();
    final errDone = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) {
      if (line.trim().isEmpty) return;
      tail.add(line);
      if (tail.length > 40) tail.removeAt(0);
      onLog?.call(line);
    }).asFuture<void>();

    cancel?.whenCancelled.then((_) {
      cancelled = true;
      killTree(proc.pid);
      proc.kill(ProcessSignal.sigkill);
    });

    final code = await proc.exitCode;
    await Future.wait([outDone, errDone]).catchError((_) => <void>[]);
    return RunResult(exitCode: code, stderrTail: tail.join('\n'), cancelled: cancelled);
  }

  /// FFmpeg has no children normally, but `taskkill /T` guarantees nothing is
  /// left holding a file lock on the partially written output.
  static void killTree(int pid) {
    try {
      Process.runSync('taskkill', ['/PID', '$pid', '/T', '/F']);
    } catch (_) {}
  }
}
