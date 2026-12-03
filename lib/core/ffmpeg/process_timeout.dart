import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Outcome of [runWithTimeout].
class TimedProcessResult {
  const TimedProcessResult(this.exitCode, this.stdout, this.stderr);
  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Like `Process.run(...).timeout(...)`, but a timeout **kills the child**
/// (the plain `.timeout` only abandons the future and leaves ffprobe/ffmpeg
/// running, e.g. on a hung network share or GPU driver). Never uses a shell
/// (rule 2). Throws [TimeoutException] after the kill; output is decoded as
/// UTF-8 with malformed bytes allowed. [onStarted] exposes the process (tests).
Future<TimedProcessResult> runWithTimeout(String executable, List<String> args, {required Duration timeout, void Function(Process process)? onStarted}) async {
  final p = await Process.start(executable, args, runInShell: false);
  onStarted?.call(p);
  const codec = Utf8Codec(allowMalformed: true);
  final out = p.stdout.transform(codec.decoder).join();
  final err = p.stderr.transform(codec.decoder).join();
  final int code;
  try {
    code = await p.exitCode.timeout(timeout);
  } on TimeoutException {
    p.kill(ProcessSignal.sigkill);
    // Drain the pipes so the streams close; ignore what was collected.
    unawaited(out.catchError((_) => ''));
    unawaited(err.catchError((_) => ''));
    rethrow;
  }
  return TimedProcessResult(code, await out, await err);
}
