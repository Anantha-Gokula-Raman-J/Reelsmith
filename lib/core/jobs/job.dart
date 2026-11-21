import '../ffmpeg/command_builder.dart';

enum JobKind {
  convert('Convert'),
  gif('Animated'),
  snapshot('Snapshot'),
  frames('Frames'),
  audio('Audio'),
  merge('Merge');

  const JobKind(this.label);
  final String label;
}

enum JobStatus {
  queued,
  running,
  done,
  failed,
  cancelled,
  skipped;

  bool get isFinished => this == done || this == failed || this == cancelled || this == skipped;
  bool get isActive => this == queued || this == running;
}

/// A unit of work in the queue. Mutable on purpose: the queue updates
/// progress in place and notifies listeners (throttled).
class Job {
  Job({
    required this.id,
    required this.kind,
    required this.title,
    required this.inputPaths,
    required this.outputPath,
    required this.command,
    this.fallback,
    this.sourceSize,
    this.keepOriginalIfLarger = false,
    this.outputIsDirectory = false,
    this.subtitle = '',
    JobStatus status = JobStatus.queued,
    String message = '',
  }) : _status = status,
       _message = message;

  final String id;
  final JobKind kind;
  final String title;
  final String subtitle;
  final List<String> inputPaths;
  final String outputPath;
  final BuiltCommand command;

  /// CPU command used when a hardware encoder fails (driver too old, GPU busy,
  /// unsupported resolution...). Preserves the legacy NVENC -> CPU retry.
  final BuiltCommand? fallback;

  /// Source size, for the "keep original if output is larger" rule.
  final int? sourceSize;
  final bool keepOriginalIfLarger;

  /// Frame sequences write into a folder rather than a single file.
  final bool outputIsDirectory;

  JobStatus _status;
  String _message;
  double progress = 0;
  double? speed;
  Duration? eta;
  int? outputSize;
  DateTime? startedAt;
  DateTime? finishedAt;
  bool usedFallback = false;
  final List<String> log = [];

  JobStatus get status => _status;
  String get message => _message;

  void setStatus(JobStatus s, [String message = '']) {
    _status = s;
    _message = message;
  }

  void addLog(String line) {
    log.add(line);
    if (log.length > 400) log.removeRange(0, log.length - 400);
  }

  Duration get expectedDuration => command.expectedDuration;

  /// Weight of this job in the overall batch percentage (seconds of output).
  double get weight {
    final s = expectedDuration.inMilliseconds / 1000;
    return s < 1 ? 1 : s;
  }

  Duration? get elapsed {
    final s = startedAt;
    if (s == null) return null;
    return (finishedAt ?? DateTime.now()).difference(s);
  }

  /// Fraction saved relative to the source (positive = smaller).
  double? get savings {
    final src = sourceSize, out = outputSize;
    if (src == null || out == null || src <= 0) return null;
    return 1 - out / src;
  }
}
