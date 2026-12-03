/// User-facing option models. All are immutable value objects with `copyWith`
/// and JSON round-tripping (persisted in settings).
library;

enum VideoCodec {
  h264('H.264 / AVC', 'Best compatibility'),
  hevc('H.265 / HEVC', '~40% smaller than H.264'),
  av1('AV1', 'Smallest files, slowest on CPU'),
  vp9('VP9', 'Web friendly (WebM)');

  const VideoCodec(this.label, this.hint);
  final String label;
  final String hint;
}

enum EncoderBackend {
  cpu('CPU'),
  nvenc('NVIDIA GPU'),
  qsv('Intel GPU'),
  amf('AMD GPU');

  const EncoderBackend(this.label);
  final String label;
  bool get isHardware => this != cpu;
}

enum OutputContainer {
  mp4('MP4', 'mp4'),
  mkv('MKV', 'mkv'),
  mov('MOV', 'mov'),
  webm('WebM', 'webm'),
  avi('AVI', 'avi');

  const OutputContainer(this.label, this.extension);
  final String label;
  final String extension;

  /// Codecs that the container can carry (enforced by the UI and the builder).
  Set<VideoCodec> get supportedCodecs => switch (this) {
    OutputContainer.mp4 => {VideoCodec.h264, VideoCodec.hevc, VideoCodec.av1},
    OutputContainer.mkv => VideoCodec.values.toSet(),
    OutputContainer.mov => {VideoCodec.h264, VideoCodec.hevc},
    OutputContainer.webm => {VideoCodec.vp9, VideoCodec.av1},
    OutputContainer.avi => {VideoCodec.h264},
  };
}

enum QualityMode {
  /// Stream copy: bit-identical video/audio, only container/trim changes.
  lossless('Original (stream copy)', 'No re-encode. Zero quality loss, cuts snap to keyframes.'),
  visuallyLossless('Visually lossless', 'Indistinguishable from source, strong compression.'),
  high('High quality', 'Great quality, smaller files.'),
  balanced('Balanced', 'Good quality, much smaller.'),
  small('Smallest size', 'Noticeable softening on detailed scenes.'),
  custom('Custom CRF/CQ', 'Pick the constant-quality value manually.'),
  targetSize('Target file size', 'Bitrate computed to hit a size in MB.');

  const QualityMode(this.label, this.hint);
  final String label;
  final String hint;
}

enum AudioMode {
  auto('Auto (copy when compatible)'),
  copy('Copy original'),
  aac('AAC'),
  opus('Opus'),
  none('Remove audio');

  const AudioMode(this.label);
  final String label;
}

enum OutputLocation {
  subfolder('Subfolder next to source'),
  sameFolder('Same folder as source'),
  custom('Custom folder');

  const OutputLocation(this.label);
  final String label;
}

enum OverwritePolicy {
  rename('Keep both (auto-rename)'),
  overwrite('Overwrite existing'),
  skip('Skip if exists');

  const OverwritePolicy(this.label);
  final String label;
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

class ConvertOptions {
  const ConvertOptions({
    this.container = OutputContainer.mp4,
    this.codec = VideoCodec.hevc,
    this.backend = EncoderBackend.cpu,
    this.quality = QualityMode.visuallyLossless,
    this.customQuality = 23,
    this.targetSizeMb = 25,
    this.audio = AudioMode.auto,
    this.audioBitrateKbps = 192,
    this.cpuPreset = 'slow',
    this.tenBit = false,
    this.keepMetadata = true,
    this.keepSubtitles = true,
    this.keepOriginalIfLarger = true,
  });

  final OutputContainer container;
  final VideoCodec codec;
  final EncoderBackend backend;
  final QualityMode quality;
  final int customQuality; // CRF (CPU) or CQ (GPU), 0..51 (0..63 for AV1/VP9)
  final double targetSizeMb;
  final AudioMode audio;
  final int audioBitrateKbps;
  final String cpuPreset; // x264/x265 preset name
  final bool tenBit;
  final bool keepMetadata;
  final bool keepSubtitles;
  final bool keepOriginalIfLarger;

  static const cpuPresets = ['ultrafast', 'veryfast', 'faster', 'fast', 'medium', 'slow', 'slower', 'veryslow'];

  /// Returns a copy whose codec is valid for the container (first supported
  /// codec otherwise). Keeps option combinations legal after any edit.
  ConvertOptions normalized() {
    if (container.supportedCodecs.contains(codec)) return this;
    return copyWith(codec: container.supportedCodecs.first);
  }

  ConvertOptions copyWith({
    OutputContainer? container,
    VideoCodec? codec,
    EncoderBackend? backend,
    QualityMode? quality,
    int? customQuality,
    double? targetSizeMb,
    AudioMode? audio,
    int? audioBitrateKbps,
    String? cpuPreset,
    bool? tenBit,
    bool? keepMetadata,
    bool? keepSubtitles,
    bool? keepOriginalIfLarger,
  }) => ConvertOptions(
    container: container ?? this.container,
    codec: codec ?? this.codec,
    backend: backend ?? this.backend,
    quality: quality ?? this.quality,
    customQuality: customQuality ?? this.customQuality,
    targetSizeMb: targetSizeMb ?? this.targetSizeMb,
    audio: audio ?? this.audio,
    audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
    cpuPreset: cpuPreset ?? this.cpuPreset,
    tenBit: tenBit ?? this.tenBit,
    keepMetadata: keepMetadata ?? this.keepMetadata,
    keepSubtitles: keepSubtitles ?? this.keepSubtitles,
    keepOriginalIfLarger: keepOriginalIfLarger ?? this.keepOriginalIfLarger,
  );

  Map<String, Object?> toJson() => {
    'container': container.name,
    'codec': codec.name,
    'backend': backend.name,
    'quality': quality.name,
    'customQuality': customQuality,
    'targetSizeMb': targetSizeMb,
    'audio': audio.name,
    'audioBitrateKbps': audioBitrateKbps,
    'cpuPreset': cpuPreset,
    'tenBit': tenBit,
    'keepMetadata': keepMetadata,
    'keepSubtitles': keepSubtitles,
    'keepOriginalIfLarger': keepOriginalIfLarger,
  };

  factory ConvertOptions.fromJson(Map<String, Object?> j) {
    const d = ConvertOptions();
    return ConvertOptions(
      container: _enumByName(OutputContainer.values, j['container'], d.container),
      codec: _enumByName(VideoCodec.values, j['codec'], d.codec),
      backend: _enumByName(EncoderBackend.values, j['backend'], d.backend),
      quality: _enumByName(QualityMode.values, j['quality'], d.quality),
      // 0..63 covers AV1/VP9; the builder clamps per codec (qualityValue).
      customQuality: ((j['customQuality'] as num?)?.toInt() ?? d.customQuality).clamp(0, 63),
      targetSizeMb: ((j['targetSizeMb'] as num?)?.toDouble() ?? d.targetSizeMb).clamp(0.5, 100000),
      audio: _enumByName(AudioMode.values, j['audio'], d.audio),
      audioBitrateKbps: ((j['audioBitrateKbps'] as num?)?.toInt() ?? d.audioBitrateKbps).clamp(32, 512),
      cpuPreset: cpuPresets.contains(j['cpuPreset']) ? j['cpuPreset']! as String : d.cpuPreset,
      tenBit: j['tenBit'] as bool? ?? d.tenBit,
      keepMetadata: j['keepMetadata'] as bool? ?? d.keepMetadata,
      keepSubtitles: j['keepSubtitles'] as bool? ?? d.keepSubtitles,
      keepOriginalIfLarger: j['keepOriginalIfLarger'] as bool? ?? d.keepOriginalIfLarger,
    ).normalized();
  }
}

class OutputSettings {
  const OutputSettings({
    this.location = OutputLocation.subfolder,
    this.subfolderName = 'Mp4Files',
    this.customFolder,
    this.suffix = '',
    this.overwrite = OverwritePolicy.rename,
  });

  final OutputLocation location;
  final String subfolderName;
  final String? customFolder;
  final String suffix;
  final OverwritePolicy overwrite;

  OutputSettings copyWith({OutputLocation? location, String? subfolderName, String? customFolder, String? suffix, OverwritePolicy? overwrite}) =>
      OutputSettings(
        location: location ?? this.location,
        subfolderName: subfolderName ?? this.subfolderName,
        customFolder: customFolder ?? this.customFolder,
        suffix: suffix ?? this.suffix,
        overwrite: overwrite ?? this.overwrite,
      );

  Map<String, Object?> toJson() => {
    'location': location.name,
    'subfolderName': subfolderName,
    'customFolder': customFolder,
    'suffix': suffix,
    'overwrite': overwrite.name,
  };

  factory OutputSettings.fromJson(Map<String, Object?> j) {
    const d = OutputSettings();
    return OutputSettings(
      location: _enumByName(OutputLocation.values, j['location'], d.location),
      subfolderName: (j['subfolderName'] as String?)?.trim().isNotEmpty == true ? j['subfolderName']! as String : d.subfolderName,
      customFolder: j['customFolder'] as String?,
      suffix: j['suffix'] as String? ?? d.suffix,
      overwrite: _enumByName(OverwritePolicy.values, j['overwrite'], d.overwrite),
    );
  }
}

enum GifDither {
  sierra2_4a('Sierra (smooth)'),
  floydSteinberg('Floyd–Steinberg (detailed)'),
  bayer('Bayer (small files)'),
  none('None (flat colors)');

  const GifDither(this.label);
  final String label;

  String get ffmpegValue => switch (this) {
    GifDither.sierra2_4a => 'sierra2_4a',
    GifDither.floydSteinberg => 'floyd_steinberg',
    GifDither.bayer => 'bayer:bayer_scale=3',
    GifDither.none => 'none',
  };
}

enum AnimatedFormat {
  gif('GIF', 'gif'),
  webp('Animated WebP', 'webp');

  const AnimatedFormat(this.label, this.extension);
  final String label;
  final String extension;
}

class GifOptions {
  const GifOptions({
    this.format = AnimatedFormat.gif,
    this.fps = 15,
    this.width = 640,
    this.maxColors = 256,
    this.dither = GifDither.sierra2_4a,
    this.loop = true,
  });

  final AnimatedFormat format;
  final int fps; // 1..50
  final int width; // -1 keeps source width
  final int maxColors; // 2..256
  final GifDither dither;
  final bool loop;

  GifOptions copyWith({AnimatedFormat? format, int? fps, int? width, int? maxColors, GifDither? dither, bool? loop}) => GifOptions(
    format: format ?? this.format,
    fps: fps ?? this.fps,
    width: width ?? this.width,
    maxColors: maxColors ?? this.maxColors,
    dither: dither ?? this.dither,
    loop: loop ?? this.loop,
  );

  /// Rough size estimate in bytes; only used for a UI hint.
  int estimateBytes({required Duration clip, required double aspect}) {
    final w = width <= 0 ? 640 : width;
    final h = (w / (aspect <= 0 ? 16 / 9 : aspect)).round();
    final frames = (clip.inMilliseconds / 1000 * fps).ceil();
    final bitsPerPixel = format == AnimatedFormat.gif ? (maxColors > 128 ? 1.6 : 1.1) : 0.45;
    return (w * h * frames * bitsPerPixel / 8).round();
  }
}

enum SnapshotFormat {
  png('PNG (lossless)', 'png'),
  jpg('JPEG (max quality)', 'jpg'),
  webp('WebP (lossless)', 'webp');

  const SnapshotFormat(this.label, this.extension);
  final String label;
  final String extension;
}

enum AudioExportFormat {
  mp3('MP3', 'mp3'),
  m4a('AAC (M4A)', 'm4a'),
  wav('WAV (PCM)', 'wav'),
  flac('FLAC (lossless)', 'flac'),
  opus('Opus', 'opus'),
  copy('Original stream (no re-encode)', 'mka');

  const AudioExportFormat(this.label, this.extension);
  final String label;
  final String extension;
}
