import '../ffmpeg/command_builder.dart';
import '../ffmpeg/ffmpeg_runner.dart';
import '../models/media_info.dart';
import '../models/options.dart';

/// Thrown when an engine cannot start (FFmpeg missing, native init failed).
class EngineException implements Exception {
  const EngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What an engine can do. The UI only offers choices listed here and
/// [sanitize] clamps persisted settings to them.
class EngineCapabilities {
  const EngineCapabilities({
    required this.containers,
    required this.codecs,
    required this.qualities,
    required this.audioModes,
    required this.animatedFormats,
    required this.audioFormats,
    required this.snapshotFormats,
    this.backendChoice = true,
    this.cpuPresets = true,
    this.tenBit = true,
    this.subtitles = true,
    this.metadataToggle = true,
    this.deinterlace = true,
    this.customOutputFolder = true,
    this.revealInFolder = true,
    this.share = false,
    this.audioBitrate = true,
    this.gifDither = true,
  });

  final Set<OutputContainer> containers;
  final Set<VideoCodec> codecs;
  final Set<QualityMode> qualities;
  final Set<AudioMode> audioModes;
  final Set<AnimatedFormat> animatedFormats;
  final Set<AudioExportFormat> audioFormats;
  final Set<SnapshotFormat> snapshotFormats;

  /// Whether the user picks CPU vs GPU encoders (Windows). Android always
  /// uses the device's MediaCodec encoders.
  final bool backendChoice;
  final bool cpuPresets;
  final bool tenBit;
  final bool subtitles;
  final bool metadataToggle;
  final bool deinterlace;
  final bool customOutputFolder;
  final bool revealInFolder;
  final bool share;
  final bool audioBitrate;
  final bool gifDither;

  /// Everything the FFmpeg engine supports (Windows).
  static final ffmpeg = EngineCapabilities(
    containers: OutputContainer.values.toSet(),
    codecs: VideoCodec.values.toSet(),
    qualities: QualityMode.values.toSet(),
    audioModes: AudioMode.values.toSet(),
    animatedFormats: AnimatedFormat.values.toSet(),
    audioFormats: AudioExportFormat.values.toSet(),
    snapshotFormats: SnapshotFormat.values.toSet(),
  );

  /// Clamp persisted options to what this engine can produce.
  ConvertOptions sanitize(ConvertOptions o) {
    var r = o;
    if (!containers.contains(r.container)) r = r.copyWith(container: containers.first);
    if (!codecs.contains(r.codec) || !r.container.supportedCodecs.contains(r.codec)) {
      final legal = r.container.supportedCodecs.where(codecs.contains);
      r = r.copyWith(codec: legal.isEmpty ? codecs.first : legal.first);
    }
    if (!qualities.contains(r.quality)) r = r.copyWith(quality: QualityMode.visuallyLossless);
    if (!audioModes.contains(r.audio)) r = r.copyWith(audio: AudioMode.auto);
    if (!tenBit && r.tenBit) r = r.copyWith(tenBit: false);
    return r;
  }

  GifOptions sanitizeGif(GifOptions g) => animatedFormats.contains(g.format) ? g : g.copyWith(format: animatedFormats.first);
}

/// Fixed output folders for platforms where the user doesn't choose one
/// (Android shared storage: Movies/Pictures/Music/Reelsmith).
class OutputRoots {
  const OutputRoots({required this.videos, required this.pictures, required this.music});
  final String videos;
  final String pictures;
  final String music;
}

/// A media back-end: probing, thumbnails, job execution and file actions.
/// Implementations: `FfmpegEngine` (Windows), `AndroidEngine` (Android).
abstract class MediaEngine {
  /// Short label for the status line, e.g. `FFmpeg 2023-07-13`, `Media3 · Android 17`.
  String get label;
  EngineCapabilities get caps;
  MediaExecutor get executor;
  MediaCommandFactory get commands;

  /// Non-null when outputs go to fixed platform folders.
  OutputRoots? get outputRoots;

  /// Directory for scratch files (concat lists, thumbnails).
  String get tempDir;

  Future<MediaInfo> probe(String path);

  /// Cached JPEG of one frame, or null on failure.
  Future<String?> thumbnail(String input, Duration at, {int height = 90});

  /// Evenly spaced frames for the editor timeline.
  Future<List<String?>> filmstrip(String input, Duration duration, int count, {int height = 72});

  bool isAvailable(VideoCodec codec, EncoderBackend backend);
  bool get anyHardware;

  /// Re-run hardware/encoder detection.
  Future<void> redetect();

  Future<void> open(String path);
  Future<void> reveal(String path);
  Future<void> share(String path);
}
