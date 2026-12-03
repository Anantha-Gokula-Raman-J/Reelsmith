import 'dart:math' as math;

import '../ffmpeg/command_builder.dart';
import '../models/edit_spec.dart';
import '../models/media_info.dart';
import '../models/options.dart';

/// Pure translation of options + edits into task maps executed by the
/// Android engine (Kotlin, `ReelsmithEngine.kt`) with Media3 Transformer,
/// MediaMetadataRetriever and a built-in GIF encoder.
///
/// Mirrors [CommandBuilder]'s contract: invalid combinations throw
/// [CommandException] with a user-readable message; the returned
/// [BuiltCommand] has empty `args` and a `task` map plus `expectedDuration`.
///
/// Task ops: `transform` (convert, audio-only export, merge), `gif`,
/// `snapshot`, `frames`. Keys are documented in specs/core/android-tasks.md.
class AndroidTaskBuilder implements MediaCommandFactory {
  const AndroidTaskBuilder({this.encoders = const {VideoCodec.h264, VideoCodec.hevc}});

  /// Video codecs the device can encode (from MediaCodecList).
  final Set<VideoCodec> encoders;

  static const mp4Codecs = {VideoCodec.h264, VideoCodec.hevc, VideoCodec.av1};

  static String videoMime(VideoCodec c) => switch (c) {
    VideoCodec.h264 => 'video/avc',
    VideoCodec.hevc => 'video/hevc',
    VideoCodec.av1 => 'video/av01',
    VideoCodec.vp9 => 'video/x-vnd.on2.vp9',
  };

  static const aacMime = 'audio/mp4a-latm';

  /// Bits per pixel per frame for H.264 at each preset; HEVC/AV1 need less.
  static const _bppH264 = {QualityMode.visuallyLossless: 0.14, QualityMode.high: 0.09, QualityMode.balanced: 0.06, QualityMode.small: 0.035};

  static double _codecFactor(VideoCodec c) => switch (c) {
    VideoCodec.h264 => 1.0,
    VideoCodec.hevc => 0.62,
    VideoCodec.av1 => 0.5,
    VideoCodec.vp9 => 0.65,
  };

  /// Constant-quality presets mapped to an average bitrate (bps). Android
  /// MediaCodec encoders do not expose CRF uniformly, so quality is
  /// expressed as bits-per-pixel × pixels × fps. `custom` maps a CRF-like
  /// value (18 ≈ visually lossless, +6 ≈ half the bitrate).
  static int qualityBitrate(VideoCodec codec, QualityMode mode, {required int width, required int height, required double fps, int custom = 23}) {
    final vl = _bppH264[QualityMode.visuallyLossless]!;
    final bpp = mode == QualityMode.custom ? vl * math.pow(2, (18 - custom) / 6) : (_bppH264[mode] ?? vl);
    final bits = bpp * _codecFactor(codec) * width * height * (fps <= 0 ? 30 : fps);
    return bits.round().clamp(250000, 100000000);
  }

  /// Output frame size after crop, rotation and scaling (even dimensions).
  static (int, int) outputSize(MediaInfo media, EditSpec edit) {
    final (sw, sh) = media.displaySize ?? (1280, 720);
    var w = edit.crop?.width ?? sw;
    var h = edit.crop?.height ?? sh;
    if (edit.rotation % 180 == 90) (w, h) = (h, w);
    if (edit.scaleHeight != null && h > 0) {
      w = (w * edit.scaleHeight! / h).round();
      h = edit.scaleHeight!;
    }
    return (w & ~1, h & ~1);
  }

  /// Crop rect in Media3 normalized device coordinates (−1..1, y up).
  static Map<String, double>? cropNdc(CropRect? c, MediaInfo media) {
    if (c == null) return null;
    final (w, h) = media.displaySize ?? (0, 0);
    if (w <= 0 || h <= 0) return null;
    final e = c.evenAligned();
    double r(double v) => double.parse(v.toStringAsFixed(6));
    return {'left': r(e.x / w * 2 - 1), 'right': r((e.x + e.width) / w * 2 - 1), 'top': r(1 - e.y / h * 2), 'bottom': r(1 - (e.y + e.height) / h * 2)};
  }

  static Map<String, int>? _cropPx(CropRect? c) {
    if (c == null) return null;
    final e = c.evenAligned();
    return {'x': e.x, 'y': e.y, 'w': e.width, 'h': e.height};
  }

  static Map<String, Object?> _trim(EditSpec edit, Duration total) {
    final t = edit.trim;
    if (t == null || t.coversAll(total)) return const {};
    return {'startMs': t.start.inMilliseconds, 'endMs': t.end.inMilliseconds};
  }

  static Map<String, Object?> _geometry(EditSpec edit) => {
    'rotation': edit.rotation % 360, // clockwise degrees
    'flipH': edit.flipH,
    'flipV': edit.flipV,
  };

  void _validate(MediaInfo media, EditSpec edit) {
    final problems = edit.validate(duration: media.duration, srcWidth: media.displaySize?.$1, srcHeight: media.displaySize?.$2);
    if (problems.isNotEmpty) throw CommandException(problems.first);
  }

  void _requireEncoder(VideoCodec codec) {
    if (!mp4Codecs.contains(codec)) throw CommandException('${codec.label} can’t be saved in MP4 on Android. Choose H.264, H.265 or AV1.');
    if (!encoders.contains(codec)) throw CommandException('This device has no ${codec.label} encoder. Choose ${encoders.map((e) => e.label).join(' or ')}.');
  }

  // ---------------------------------------------------------------------------

  @override
  BuiltCommand convert({required MediaInfo media, required ConvertOptions options, required String output, EditSpec edit = EditSpec.empty}) {
    _validate(media, edit);
    if (!media.hasVideo && !media.hasAudio) throw const CommandException('The file has no video or audio stream.');
    if (options.container != OutputContainer.mp4) throw const CommandException('Android saves videos as MP4.');
    final warnings = <String>[];
    final expected = edit.outputDuration(media.duration);
    final copy = options.quality == QualityMode.lossless;
    final removeAudio = edit.mute || options.audio == AudioMode.none || !media.hasAudio;
    String? mime;
    int? outHeight;
    int? bitrate;

    if (media.hasVideo) {
      if (copy) {
        if (edit.needsVideoFilter) {
          throw const CommandException('"Original (stream copy)" cannot crop, rotate, resize or change speed. Pick a quality preset instead.');
        }
        if (!CommandBuilder.containerAcceptsVideo(OutputContainer.mp4, media.video!.codec)) {
          throw CommandException('${media.video!.codec.toUpperCase()} video cannot be stream-copied into MP4. Pick a quality preset to re-encode.');
        }
        if (edit.trim != null && !edit.trim!.coversAll(media.duration)) {
          warnings.add('Stream copy cuts on keyframes; only the first group of pictures is re-encoded.');
        }
      } else {
        _requireEncoder(options.codec);
        mime = videoMime(options.codec);
        final (w, h) = outputSize(media, edit);
        outHeight = h;
        final fps = math.min(edit.fps ?? media.video!.fps, media.video!.fps > 0 ? media.video!.fps : 30).toDouble();
        if (options.quality == QualityMode.targetSize) {
          final seconds = expected.inMilliseconds / 1000;
          if (seconds <= 0) throw const CommandException('Target size needs a known duration.');
          final audioKbps = removeAudio ? 0 : 128;
          final totalKbits = options.targetSizeMb * 8 * 1024 * 1024 / 1000 * 0.97;
          var kbps = (totalKbits / seconds - audioKbps).floor();
          if (kbps < 100) {
            warnings.add('Target size is very small for this duration; quality will be poor.');
            kbps = 100;
          }
          bitrate = kbps * 1000;
        } else {
          bitrate = qualityBitrate(options.codec, options.quality, width: w, height: h, fps: fps, custom: options.customQuality);
        }
      }
    }
    if (edit.deinterlace) warnings.add('Deinterlacing is done by the device decoder on Android.');
    final task = <String, Object?>{
      'op': 'transform',
      'inputs': [
        {'uri': media.path, ..._trim(edit, media.duration)},
      ],
      'output': output,
      'videoMime': mime,
      'videoBitrate': bitrate,
      'bitrateMode': options.quality == QualityMode.targetSize ? 'cbr' : 'vbr',
      'targetBytes': options.quality == QualityMode.targetSize ? (options.targetSizeMb * 1024 * 1024).round() : null,
      'audioMime': removeAudio || options.audio == AudioMode.auto || options.audio == AudioMode.copy ? null : aacMime,
      'removeAudio': removeAudio,
      'removeVideo': !media.hasVideo,
      'transmux': copy,
      'crop': cropNdc(edit.crop, media),
      ..._geometry(edit),
      'scaleHeight': edit.scaleHeight,
      'outHeight': outHeight,
      'fps': edit.fps,
      'speed': edit.speed,
      'volume': edit.volume,
      'durationMs': expected.inMilliseconds,
    };
    return BuiltCommand(args: const [], task: task, expectedDuration: expected, warnings: warnings);
  }

  /// Upper bound for the raw ARGB frames the native GIF encoder decodes
  /// (spilled to the cache folder between its two passes).
  static const gifBudgetBytes = 1024 * 1024 * 1024;

  /// Raw ARGB bytes of every GIF frame: output size (crop/rotate, width
  /// capped at the source) × 4 × frame count (output seconds × fps).
  static int gifWorkingBytes(MediaInfo media, GifOptions gif, EditSpec edit) {
    var (w, h) = outputSize(media, edit.copyWith(clearScale: true));
    if (gif.width > 0 && gif.width < w && w > 0) {
      h = (h * gif.width / w).round();
      w = gif.width;
    }
    final frames = (edit.outputDuration(media.duration).inMilliseconds / 1000 * gif.fps.clamp(1, 50)).round().clamp(1, 1 << 30);
    return w * h * 4 * frames;
  }

  @override
  BuiltCommand animated({required MediaInfo media, required GifOptions gif, required String output, EditSpec edit = EditSpec.empty}) {
    if (!media.hasVideo) throw const CommandException('The file has no video stream.');
    if (gif.format != AnimatedFormat.gif) throw const CommandException('Animated WebP isn’t available on Android; choose GIF.');
    _validate(media, edit);
    final expected = edit.outputDuration(media.duration);
    final warnings = <String>[if (expected > const Duration(seconds: 30)) 'Long GIFs take a while on a phone and make very large files; consider trimming.'];
    final rawMb = gifWorkingBytes(media, gif, edit) / (1024 * 1024);
    if (rawMb > gifBudgetBytes / (1024 * 1024)) {
      throw CommandException(
        'This GIF is too large for the phone (about ${rawMb.round()} MB of frames). Trim the clip or choose a smaller width or frame rate.',
      );
    }
    final start = edit.trim?.start ?? Duration.zero;
    final end = edit.trim?.end ?? media.duration;
    return BuiltCommand(
      args: const [],
      expectedDuration: expected,
      warnings: warnings,
      task: {
        'op': 'gif',
        'input': media.path,
        'output': output,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'fps': gif.fps.clamp(1, 50),
        'width': gif.width,
        'maxColors': gif.maxColors.clamp(2, 256),
        'dither': gif.dither.name,
        'loop': gif.loop,
        'cropRect': _cropPx(edit.crop),
        ..._geometry(edit),
        'speed': edit.speed,
        'durationMs': expected.inMilliseconds,
      },
    );
  }

  @override
  BuiltCommand snapshot({required String input, required Duration at, required SnapshotFormat format, required String output, EditSpec edit = EditSpec.empty}) {
    return BuiltCommand(
      args: const [],
      expectedDuration: const Duration(milliseconds: 1),
      task: {
        'op': 'snapshot',
        'input': input,
        'output': output,
        'atMs': at.inMilliseconds,
        'format': format.name,
        'cropRect': _cropPx(edit.crop),
        ..._geometry(edit),
      },
    );
  }

  @override
  BuiltCommand frameSequence({
    required MediaInfo media,
    required Duration every,
    required SnapshotFormat format,
    required String outputPattern,
    EditSpec edit = EditSpec.empty,
  }) {
    if (every <= Duration.zero) throw const CommandException('Interval must be greater than zero.');
    if (!media.hasVideo) throw const CommandException('The file has no video stream.');
    final start = edit.trim?.start ?? Duration.zero;
    final end = edit.trim?.end ?? media.duration;
    return BuiltCommand(
      args: const [],
      expectedDuration: end - start,
      task: {
        'op': 'frames',
        'input': media.path,
        'pattern': outputPattern,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'everyMs': every.inMilliseconds,
        'format': format.name,
        'cropRect': _cropPx(edit.crop),
        ..._geometry(edit),
      },
    );
  }

  @override
  String sequencePattern(String dir, String extension) => '$dir/frame_%05d.$extension';

  @override
  BuiltCommand extractAudio({
    required MediaInfo media,
    required AudioExportFormat format,
    required String output,
    int bitrateKbps = 192,
    EditSpec edit = EditSpec.empty,
  }) {
    if (!media.hasAudio) throw const CommandException('The file has no audio track.');
    if (format != AudioExportFormat.m4a) throw const CommandException('Android exports audio as AAC (M4A).');
    _validate(media, edit.copyWith(mute: false));
    final e = edit.copyWith(mute: false);
    final expected = e.outputDuration(media.duration);
    return BuiltCommand(
      args: const [],
      expectedDuration: expected,
      task: {
        'op': 'transform',
        'inputs': [
          {'uri': media.path, ..._trim(e, media.duration)},
        ],
        'output': output,
        'removeVideo': true,
        'removeAudio': false,
        'audioMime': aacMime,
        'speed': e.speed,
        'volume': e.volume,
        'rotation': 0,
        'flipH': false,
        'flipV': false,
        'durationMs': expected.inMilliseconds,
      },
    );
  }

  @override
  BuiltCommand mergeCopy({required List<MediaInfo> inputs, required String listFile, required String output}) {
    if (inputs.length < 2) throw const CommandException('Select at least two videos to merge.');
    final first = inputs.first;
    for (final m in inputs.skip(1)) {
      final a = first.video, b = m.video;
      if ((a == null) != (b == null) || (a != null && (a.codec != b!.codec || a.width != b.width || a.height != b.height))) {
        throw const CommandException('Fast merge needs identical codec and resolution in every file. Use "Re-encode" merge instead.');
      }
      // Transmuxing a sequence needs one audio format throughout; a silent
      // pad track (mono 44.1 kHz AAC) never matches real audio.
      if (!CommandBuilder.sameAudioLayout(first, m)) throw const CommandException(CommandBuilder.fastMergeAudioMessage);
    }
    final total = inputs.fold(Duration.zero, (s, m) => s + m.duration);
    return BuiltCommand(args: const [], expectedDuration: total, task: _sequenceTask(inputs, output, total, null, null));
  }

  @override
  BuiltCommand mergeReencode({required List<MediaInfo> inputs, required ConvertOptions options, required String output}) {
    if (inputs.length < 2) throw const CommandException('Select at least two videos to merge.');
    if (inputs.any((m) => !m.hasVideo)) throw const CommandException('Every file in a merge must contain video.');
    final codec = mp4Codecs.contains(options.codec) && encoders.contains(options.codec) ? options.codec : VideoCodec.h264;
    _requireEncoder(codec);
    final ref = inputs.first;
    final (w, h) = ref.displaySize!;
    final quality = options.quality == QualityMode.lossless || options.quality == QualityMode.targetSize ? QualityMode.visuallyLossless : options.quality;
    final bitrate = qualityBitrate(codec, quality, width: w, height: h, fps: ref.video!.fps, custom: options.customQuality);
    final total = inputs.fold(Duration.zero, (s, m) => s + m.duration);
    return BuiltCommand(
      args: const [],
      expectedDuration: total,
      task: _sequenceTask(inputs, output, total, videoMime(codec), bitrate)
        ..['width'] = w & ~1
        ..['height'] = h & ~1,
    );
  }

  Map<String, Object?> _sequenceTask(List<MediaInfo> inputs, String output, Duration total, String? mime, int? bitrate) => {
    'op': 'transform',
    'inputs': [
      for (final m in inputs) {'uri': m.path},
    ],
    'output': output,
    'videoMime': mime,
    'videoBitrate': bitrate,
    'audioMime': mime == null ? null : aacMime,
    'removeAudio': false,
    'removeVideo': false,
    'transmux': mime == null,
    'forceAudioTrack': true,
    'rotation': 0,
    'flipH': false,
    'flipV': false,
    'speed': 1.0,
    'volume': 1.0,
    'durationMs': total.inMilliseconds,
  };
}
