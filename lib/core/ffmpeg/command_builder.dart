import '../models/edit_spec.dart';
import '../models/media_info.dart';
import '../models/options.dart';
import '../util/time_format.dart';

/// Thrown when an option combination cannot produce a valid FFmpeg command.
/// The message is shown to the user verbatim.
class CommandException implements Exception {
  const CommandException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A ready-to-run FFmpeg invocation.
class BuiltCommand {
  const BuiltCommand({required this.args, required this.expectedDuration, this.warnings = const [], this.tempFiles = const {}, this.task});

  /// Arguments passed to ffmpeg.exe directly (never through a shell).
  /// Empty for engines that do not use FFmpeg (Android).
  final List<String> args;

  /// Platform-neutral operation description consumed by non-FFmpeg engines
  /// (Android Media3). Produced by `AndroidTaskBuilder`; null for FFmpeg.
  final Map<String, Object?>? task;

  /// True when there is something to execute.
  bool get isRunnable => args.isNotEmpty || task != null;

  /// Output duration, used as the denominator of progress %.
  final Duration expectedDuration;

  /// Non-fatal adjustments made by the builder (shown in the job log).
  final List<String> warnings;

  /// Files that must be written before running (e.g. concat lists): path -> content.
  final Map<String, String> tempFiles;
}

/// What `JobFactory` needs from an engine to turn intent into a runnable
/// [BuiltCommand]. Implemented by [CommandBuilder] (FFmpeg args, Windows) and
/// `AndroidTaskBuilder` (Media3 task maps, Android).
abstract interface class MediaCommandFactory {
  BuiltCommand convert({required MediaInfo media, required ConvertOptions options, required String output, EditSpec edit = EditSpec.empty});
  BuiltCommand animated({required MediaInfo media, required GifOptions gif, required String output, EditSpec edit = EditSpec.empty});
  BuiltCommand snapshot({required String input, required Duration at, required SnapshotFormat format, required String output, EditSpec edit = EditSpec.empty});
  BuiltCommand frameSequence({
    required MediaInfo media,
    required Duration every,
    required SnapshotFormat format,
    required String outputPattern,
    EditSpec edit = EditSpec.empty,
  });
  BuiltCommand extractAudio({
    required MediaInfo media,
    required AudioExportFormat format,
    required String output,
    int bitrateKbps = 192,
    EditSpec edit = EditSpec.empty,
  });
  BuiltCommand mergeCopy({required List<MediaInfo> inputs, required String listFile, required String output});
  BuiltCommand mergeReencode({required List<MediaInfo> inputs, required ConvertOptions options, required String output});

  /// Numbered-image output pattern inside [dir] (`frame_%05d.ext`).
  String sequencePattern(String dir, String extension);
}

/// Pure functions that turn options into FFmpeg argument lists.
///
/// Every command:
///  * runs with `-nostdin` so ffmpeg never waits for console input,
///  * writes machine-readable progress to stdout (`-progress pipe:1`),
///  * writes diagnostics to stderr at `warning` level,
///  * receives paths as discrete arguments (no shell quoting issues with
///    `&`, `%`, `^`, spaces or unicode in file names).
class CommandBuilder implements MediaCommandFactory {
  const CommandBuilder();

  static const _common = ['-hide_banner', '-nostdin', '-y', '-loglevel', 'warning', '-stats_period', '0.5', '-progress', 'pipe:1', '-nostats'];

  // ---------------------------------------------------------------------------
  // Encoder selection
  // ---------------------------------------------------------------------------

  /// FFmpeg encoder name, or null when the backend cannot encode the codec.
  static String? encoderName(VideoCodec codec, EncoderBackend backend) => switch ((codec, backend)) {
    (VideoCodec.h264, EncoderBackend.cpu) => 'libx264',
    (VideoCodec.hevc, EncoderBackend.cpu) => 'libx265',
    (VideoCodec.av1, EncoderBackend.cpu) => 'libsvtav1',
    (VideoCodec.vp9, EncoderBackend.cpu) => 'libvpx-vp9',
    (VideoCodec.h264, EncoderBackend.nvenc) => 'h264_nvenc',
    (VideoCodec.hevc, EncoderBackend.nvenc) => 'hevc_nvenc',
    (VideoCodec.av1, EncoderBackend.nvenc) => 'av1_nvenc',
    (VideoCodec.h264, EncoderBackend.qsv) => 'h264_qsv',
    (VideoCodec.hevc, EncoderBackend.qsv) => 'hevc_qsv',
    (VideoCodec.av1, EncoderBackend.qsv) => 'av1_qsv',
    (VideoCodec.vp9, EncoderBackend.qsv) => 'vp9_qsv',
    (VideoCodec.h264, EncoderBackend.amf) => 'h264_amf',
    (VideoCodec.hevc, EncoderBackend.amf) => 'hevc_amf',
    (VideoCodec.av1, EncoderBackend.amf) => 'av1_amf',
    _ => null,
  };

  /// Constant-quality value (CRF for CPU, CQ/QP for hardware) for a preset.
  static int qualityValue(VideoCodec codec, EncoderBackend backend, QualityMode mode, {int custom = 23}) {
    final wideScale = codec == VideoCodec.av1 || codec == VideoCodec.vp9;
    if (mode == QualityMode.custom) return custom.clamp(0, wideScale ? 63 : 51);
    final idx = switch (mode) {
      QualityMode.visuallyLossless => 0,
      QualityMode.high => 1,
      QualityMode.balanced => 2,
      _ => 3,
    };
    final table = backend == EncoderBackend.cpu
        ? switch (codec) {
            VideoCodec.h264 => const [18, 21, 24, 28],
            VideoCodec.hevc => const [20, 23, 26, 30],
            VideoCodec.av1 => const [24, 30, 35, 42],
            VideoCodec.vp9 => const [24, 31, 35, 41],
          }
        : switch (codec) {
            VideoCodec.h264 => const [19, 22, 25, 29],
            VideoCodec.hevc => const [21, 24, 27, 31],
            VideoCodec.av1 => const [26, 32, 37, 44],
            VideoCodec.vp9 => const [26, 32, 37, 44],
          };
    return table[idx];
  }

  static const _nvencPresets = {
    'ultrafast': 'p1',
    'veryfast': 'p2',
    'faster': 'p3',
    'fast': 'p4',
    'medium': 'p5',
    'slow': 'p6',
    'slower': 'p7',
    'veryslow': 'p7',
  };
  static const _svtPresets = {'ultrafast': '12', 'veryfast': '10', 'faster': '9', 'fast': '8', 'medium': '7', 'slow': '6', 'slower': '5', 'veryslow': '4'};
  static const _vpxCpuUsed = {'ultrafast': '8', 'veryfast': '6', 'faster': '5', 'fast': '4', 'medium': '3', 'slow': '2', 'slower': '1', 'veryslow': '0'};

  // ---------------------------------------------------------------------------
  // Container compatibility
  // ---------------------------------------------------------------------------

  /// Whether a *source* video codec can be stream-copied into [c].
  static bool containerAcceptsVideo(OutputContainer c, String codec) => switch (c) {
    OutputContainer.mkv => true,
    OutputContainer.mp4 => const {'h264', 'hevc', 'av1', 'mpeg4', 'vp9', 'mpeg2video', 'mpeg1video'}.contains(codec),
    OutputContainer.mov => const {'h264', 'hevc', 'mpeg4', 'prores', 'mjpeg', 'dnxhd'}.contains(codec),
    OutputContainer.webm => const {'vp8', 'vp9', 'av1'}.contains(codec),
    OutputContainer.avi => const {'h264', 'mpeg4', 'mjpeg', 'msmpeg4v3', 'mpeg2video', 'mpeg1video', 'rawvideo'}.contains(codec),
  };

  /// Whether a *source* audio codec can be stream-copied into [c].
  static bool containerAcceptsAudio(OutputContainer c, String codec) => switch (c) {
    OutputContainer.mkv => true,
    OutputContainer.mp4 => const {'aac', 'mp3', 'ac3', 'eac3', 'opus', 'flac', 'alac'}.contains(codec),
    OutputContainer.mov => const {'aac', 'mp3', 'ac3', 'eac3', 'alac', 'pcm_s16le', 'pcm_s24le'}.contains(codec),
    OutputContainer.webm => const {'opus', 'vorbis'}.contains(codec),
    OutputContainer.avi => const {'mp3', 'ac3', 'pcm_s16le'}.contains(codec),
  };

  // ---------------------------------------------------------------------------
  // Filters
  // ---------------------------------------------------------------------------

  /// Video filter chain for [edit] (without trailing comma). Empty if none.
  static List<String> videoFilters(EditSpec edit) {
    final f = <String>[];
    if (edit.deinterlace) f.add('yadif=deint=interlaced');
    final c = edit.crop?.evenAligned();
    if (c != null) f.add('crop=${c.width}:${c.height}:${c.x}:${c.y}');
    // Flip first, then rotate: matches the editor preview
    // (RotatedBox(Transform.flip(video))) and Android (Media3
    // ScaleAndRotateTransformation / Matrix postScale then postRotate).
    if (edit.flipH) f.add('hflip');
    if (edit.flipV) f.add('vflip');
    switch (edit.rotation % 360) {
      case 90:
        f.add('transpose=clock');
      case 180:
        f
          ..add('hflip')
          ..add('vflip');
      case 270:
        f.add('transpose=cclock');
    }
    if (edit.scaleHeight != null) f.add('scale=-2:${edit.scaleHeight}:flags=lanczos');
    if (edit.fps != null) f.add('fps=${_num(edit.fps!)}');
    if (edit.speed != 1.0) f.add('setpts=PTS/${_num(edit.speed)}');
    return f;
  }

  /// `atempo` only accepts 0.5..2.0 (older builds) so larger factors are chained.
  static List<String> atempoChain(double speed) {
    final out = <String>[];
    var s = speed;
    while (s > 2.0 + 1e-9) {
      out.add('atempo=2.0');
      s /= 2.0;
    }
    while (s < 0.5 - 1e-9) {
      out.add('atempo=0.5');
      s /= 0.5;
    }
    if ((s - 1.0).abs() > 1e-9) out.add('atempo=${_num(s)}');
    return out;
  }

  static List<String> audioFilters(EditSpec edit) {
    if (edit.mute) return const [];
    return [if (edit.speed != 1.0) ...atempoChain(edit.speed), if (edit.volume != 1.0) 'volume=${_num(edit.volume)}'];
  }

  static String _num(double v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '');
  }

  static List<String> _inputTrim(TrimRange? trim, Duration total) {
    if (trim == null || trim.coversAll(total)) return const [];
    return ['-ss', ffmpegTimestamp(trim.start), '-t', ffmpegTimestamp(trim.length)];
  }

  // ---------------------------------------------------------------------------
  // Convert / compress
  // ---------------------------------------------------------------------------

  @override
  BuiltCommand convert({required MediaInfo media, required ConvertOptions options, required String output, EditSpec edit = EditSpec.empty}) {
    final o = options.normalized();
    final warnings = <String>[];
    final problems = edit.validate(duration: media.duration, srcWidth: media.displaySize?.$1, srcHeight: media.displaySize?.$2);
    if (problems.isNotEmpty) throw CommandException(problems.first);
    if (!media.hasVideo && !media.hasAudio) throw const CommandException('The file has no video or audio stream.');

    final copyVideo = o.quality == QualityMode.lossless;
    final expected = edit.outputDuration(media.duration);
    final args = <String>[..._common, ..._inputTrim(edit.trim, media.duration), '-i', media.path];

    // ---- stream mapping
    final dropAudio = edit.mute || o.audio == AudioMode.none || !media.hasAudio;
    if (media.hasVideo) args.addAll(['-map', '0:v:0']);
    if (!dropAudio) args.addAll(['-map', '0:a?']);
    final keepSubs = o.keepSubtitles && media.subtitleCount > 0 && o.container == OutputContainer.mkv;
    if (keepSubs) {
      args.addAll(['-map', '0:s?']);
      // Matroska cannot hold MP4 timed text (mov_text); convert those to SRT
      // per stream and copy the rest. Unknown codecs (older MediaInfo) copy.
      final codecs = media.subtitleCodecs;
      if (codecs.length == media.subtitleCount && codecs.contains('mov_text')) {
        for (var i = 0; i < codecs.length; i++) {
          args.addAll(['-c:s:$i', codecs[i] == 'mov_text' ? 'srt' : 'copy']);
        }
      } else {
        args.addAll(['-c:s', 'copy']);
      }
    }
    if (o.keepSubtitles && media.subtitleCount > 0 && !keepSubs) {
      warnings.add('Subtitles are only preserved in MKV output; they were dropped.');
    }

    // ---- video
    if (media.hasVideo) {
      if (copyVideo) {
        if (edit.needsVideoFilter) {
          throw const CommandException('"Original (stream copy)" cannot crop, rotate, resize or change speed. Pick a quality preset instead.');
        }
        if (!containerAcceptsVideo(o.container, media.video!.codec)) {
          throw CommandException(
            '${media.video!.codec.toUpperCase()} video cannot be stream-copied into ${o.container.label}. Choose MKV or a quality preset.',
          );
        }
        args.addAll(['-c:v', 'copy']);
        if (edit.trim != null && !edit.trim!.coversAll(media.duration)) {
          warnings.add('Stream copy cuts on keyframes; the clip may start slightly earlier than the selected point.');
          args.addAll(['-avoid_negative_ts', 'make_zero']);
        }
        if (o.container == OutputContainer.mp4 && media.video!.codec == 'hevc') args.addAll(['-tag:v', 'hvc1']);
      } else {
        final filters = videoFilters(edit);
        if (filters.isNotEmpty) args.addAll(['-vf', filters.join(',')]);
        args.addAll(_videoEncoderArgs(o, media, expected, warnings));
      }
    } else {
      args.add('-vn');
    }

    // ---- audio
    if (dropAudio) {
      args.add('-an');
    } else {
      final aFilters = audioFilters(edit);
      final srcAudio = media.audioStreams.first.codec;
      final compatible = media.audioStreams.every((a) => containerAcceptsAudio(o.container, a.codec));
      var mode = o.audio;
      if (mode == AudioMode.auto) mode = (compatible && aFilters.isEmpty) ? AudioMode.copy : _defaultAudioFor(o.container);
      if (mode == AudioMode.copy && aFilters.isNotEmpty) {
        warnings.add('Audio is re-encoded because speed/volume changes were requested.');
        mode = _defaultAudioFor(o.container);
      }
      if (mode == AudioMode.copy && !compatible) {
        warnings.add('${srcAudio.toUpperCase()} audio is not supported by ${o.container.label}; re-encoding.');
        mode = _defaultAudioFor(o.container);
      }
      if (o.container == OutputContainer.webm && mode == AudioMode.aac) {
        warnings.add('WebM requires Opus/Vorbis audio; using Opus.');
        mode = AudioMode.opus;
      }
      if (mode == AudioMode.opus && (o.container == OutputContainer.mov || o.container == OutputContainer.avi)) {
        warnings.add('${o.container.label} cannot hold Opus audio; using ${o.container == OutputContainer.avi ? 'MP3' : 'AAC'}.');
        mode = _defaultAudioFor(o.container);
      }
      final af = [...aFilters, if (mode == AudioMode.opus) opusChannelLayouts];
      if (af.isNotEmpty) args.addAll(['-af', af.join(',')]);
      switch (mode) {
        case AudioMode.copy:
          args.addAll(['-c:a', 'copy']);
        case AudioMode.opus:
          args.addAll(['-c:a', 'libopus', '-b:a', '${o.audioBitrateKbps}k']);
        default:
          if (o.container == OutputContainer.avi) {
            args.addAll(['-c:a', 'libmp3lame', '-b:a', '${o.audioBitrateKbps}k']);
          } else {
            args.addAll(['-c:a', 'aac', '-b:a', '${o.audioBitrateKbps}k']);
          }
      }
    }

    // ---- container / metadata
    args.addAll(['-map_metadata', o.keepMetadata ? '0' : '-1', '-map_chapters', o.keepMetadata ? '0' : '-1']);
    if (o.container == OutputContainer.mp4 || o.container == OutputContainer.mov) args.addAll(['-movflags', '+faststart']);
    args.addAll(['-max_muxing_queue_size', '9999', output]);
    return BuiltCommand(args: args, expectedDuration: expected, warnings: warnings);
  }

  static AudioMode _defaultAudioFor(OutputContainer c) => c == OutputContainer.webm ? AudioMode.opus : AudioMode.aac;

  /// libopus only accepts the Vorbis channel layouts (mapping family -1/1);
  /// `5.1(side)` from AC3/EAC3/DTS would fail with "Invalid channel layout".
  /// Always the last stage of an Opus audio chain.
  static const opusChannelLayouts = 'aformat=channel_layouts=7.1|5.1|5.0|quad|3.0|stereo|mono';

  List<String> _videoEncoderArgs(ConvertOptions o, MediaInfo media, Duration expected, List<String> warnings) {
    var backend = o.backend;
    var encoder = encoderName(o.codec, backend);
    if (encoder == null) {
      warnings.add('${backend.label} cannot encode ${o.codec.label}; using CPU.');
      backend = EncoderBackend.cpu;
      encoder = encoderName(o.codec, backend)!;
    }
    final tenBit = o.tenBit && o.codec != VideoCodec.h264;
    if (o.tenBit && o.codec == VideoCodec.h264) warnings.add('10-bit is not used for H.264 (poor player support).');
    final q = qualityValue(o.codec, backend, o.quality, custom: o.customQuality);
    final args = <String>['-c:v', encoder];

    // Target-size mode: compute an average bitrate.
    int? targetKbps;
    if (o.quality == QualityMode.targetSize) {
      final seconds = expected.inMilliseconds / 1000;
      if (seconds <= 0) throw const CommandException('Target size needs a known duration.');
      final audioKbps = (o.audio == AudioMode.none || !media.hasAudio) ? 0 : o.audioBitrateKbps;
      final totalKbits = o.targetSizeMb * 8 * 1024 * 1024 / 1000 * 0.97; // 3% mux overhead
      targetKbps = (totalKbits / seconds - audioKbps).floor();
      if (targetKbps < 100) {
        warnings.add('Target size is very small for this duration; quality will be poor.');
        targetKbps = 100;
      }
    }

    switch (backend) {
      case EncoderBackend.cpu:
        switch (o.codec) {
          case VideoCodec.h264:
            args.addAll(['-preset', o.cpuPreset]);
          case VideoCodec.hevc:
            args.addAll(['-preset', o.cpuPreset, '-x265-params', 'log-level=error']);
          case VideoCodec.av1:
            args.addAll(['-preset', _svtPresets[o.cpuPreset] ?? '6']);
          case VideoCodec.vp9:
            args.addAll(['-deadline', 'good', '-cpu-used', _vpxCpuUsed[o.cpuPreset] ?? '2', '-row-mt', '1']);
        }
        if (targetKbps != null) {
          args.addAll(['-b:v', '${targetKbps}k', '-maxrate', '${(targetKbps * 1.5).round()}k', '-bufsize', '${targetKbps * 2}k']);
        } else {
          args.addAll(['-crf', '$q']);
          if (o.codec == VideoCodec.vp9) args.addAll(['-b:v', '0']);
        }
        args.addAll(['-pix_fmt', tenBit ? 'yuv420p10le' : 'yuv420p']);
      case EncoderBackend.nvenc:
        args.addAll(['-preset', _nvencPresets[o.cpuPreset] ?? 'p6', '-tune', 'hq']);
        if (targetKbps != null) {
          args.addAll(['-rc', 'vbr', '-b:v', '${targetKbps}k', '-maxrate', '${(targetKbps * 1.5).round()}k', '-bufsize', '${targetKbps * 2}k']);
        } else {
          args.addAll(['-rc', 'vbr', '-cq', '$q', '-b:v', '0']);
        }
        args.addAll(['-spatial-aq', '1', '-rc-lookahead', '20']);
        if (o.codec != VideoCodec.av1) args.addAll(['-temporal-aq', '1']);
        args.addAll(['-pix_fmt', tenBit ? 'p010le' : 'yuv420p']);
      case EncoderBackend.qsv:
        const qsvPresets = {'ultrafast', 'veryfast', 'faster', 'fast', 'medium', 'slow', 'slower', 'veryslow'};
        final preset = o.cpuPreset == 'ultrafast' ? 'veryfast' : (qsvPresets.contains(o.cpuPreset) ? o.cpuPreset : 'slow');
        args.addAll(['-preset', preset]);
        if (targetKbps != null) {
          args.addAll(['-b:v', '${targetKbps}k', '-maxrate', '${(targetKbps * 1.5).round()}k']);
        } else {
          args.addAll(['-global_quality', '$q']);
        }
        args.addAll(['-pix_fmt', tenBit ? 'p010le' : 'nv12']);
      case EncoderBackend.amf:
        final quality = switch (o.cpuPreset) {
          'ultrafast' || 'veryfast' || 'faster' => 'speed',
          'fast' || 'medium' => 'balanced',
          _ => 'quality',
        };
        args.addAll(['-quality', quality]);
        if (targetKbps != null) {
          args.addAll(['-rc', 'vbr_peak', '-b:v', '${targetKbps}k', '-maxrate', '${(targetKbps * 1.5).round()}k']);
        } else {
          args.addAll(['-rc', 'cqp', '-qp_i', '$q', '-qp_p', '$q']);
          if (o.codec == VideoCodec.h264) args.addAll(['-qp_b', '$q']);
        }
        args.addAll(['-pix_fmt', tenBit ? 'p010le' : 'nv12']);
    }
    if (o.codec == VideoCodec.hevc && (o.container == OutputContainer.mp4 || o.container == OutputContainer.mov)) {
      args.addAll(['-tag:v', 'hvc1']); // QuickTime / Apple players need hvc1
    }
    return args;
  }

  // ---------------------------------------------------------------------------
  // GIF / animated WebP
  // ---------------------------------------------------------------------------

  @override
  BuiltCommand animated({required MediaInfo media, required GifOptions gif, required String output, EditSpec edit = EditSpec.empty}) {
    if (!media.hasVideo) throw const CommandException('The file has no video stream.');
    final problems = edit.validate(duration: media.duration, srcWidth: media.displaySize?.$1, srcHeight: media.displaySize?.$2);
    if (problems.isNotEmpty) throw CommandException(problems.first);
    final warnings = <String>[];
    final expected = edit.outputDuration(media.duration);
    if (expected > const Duration(seconds: 60)) {
      warnings.add('Clips longer than 60 s make very large animated files; consider trimming.');
    }
    final fps = gif.fps.clamp(1, 50);
    final base = [
      ...videoFilters(edit.copyWith(clearFps: true, clearScale: true)),
      'fps=$fps',
      if (gif.width > 0) "scale=w='min(${gif.width},iw)':h=-2:flags=lanczos",
    ].join(',');
    final args = <String>[..._common, ..._inputTrim(edit.trim, media.duration), '-i', media.path];
    if (gif.format == AnimatedFormat.gif) {
      final colors = gif.maxColors.clamp(2, 256);
      final graph =
          '[0:v]$base,split[a][b];'
          '[a]palettegen=max_colors=$colors:stats_mode=diff[p];'
          '[b][p]paletteuse=dither=${gif.dither.ffmpegValue}:diff_mode=rectangle[out]';
      args.addAll(['-filter_complex', graph, '-map', '[out]', '-an', '-loop', gif.loop ? '0' : '-1', '-f', 'gif', output]);
    } else {
      args.addAll([
        '-vf',
        base,
        '-an',
        '-c:v',
        'libwebp',
        '-lossless',
        '0',
        '-q:v',
        '82',
        '-compression_level',
        '6',
        '-loop',
        gif.loop ? '0' : '1',
        '-f',
        'webp',
        output,
      ]);
    }
    return BuiltCommand(args: args, expectedDuration: expected, warnings: warnings);
  }

  // ---------------------------------------------------------------------------
  // Snapshots
  // ---------------------------------------------------------------------------

  /// Single full-resolution frame at [at]. Applies geometry edits (crop,
  /// rotate, flip) so the snapshot matches the edited preview if requested.
  @override
  BuiltCommand snapshot({required String input, required Duration at, required SnapshotFormat format, required String output, EditSpec edit = EditSpec.empty}) {
    final geometry = videoFilters(EditSpec(crop: edit.crop, rotation: edit.rotation, flipH: edit.flipH, flipV: edit.flipV, deinterlace: edit.deinterlace));
    final args = <String>[..._common, '-ss', ffmpegTimestamp(at), '-i', input, '-frames:v', '1', '-an'];
    if (geometry.isNotEmpty) args.addAll(['-vf', geometry.join(',')]);
    switch (format) {
      case SnapshotFormat.png:
        args.addAll(['-c:v', 'png', '-compression_level', '6']);
      case SnapshotFormat.jpg:
        args.addAll(['-c:v', 'mjpeg', '-q:v', '1', '-pix_fmt', 'yuvj444p']);
      case SnapshotFormat.webp:
        args.addAll(['-c:v', 'libwebp', '-lossless', '1']);
    }
    args.addAll(['-update', '1', output]);
    return BuiltCommand(args: args, expectedDuration: const Duration(milliseconds: 1));
  }

  /// One frame every [every] across the (trimmed) clip into a numbered sequence.
  @override
  BuiltCommand frameSequence({
    required MediaInfo media,
    required Duration every,
    required SnapshotFormat format,
    required String outputPattern,
    EditSpec edit = EditSpec.empty,
  }) {
    if (every <= Duration.zero) throw const CommandException('Interval must be greater than zero.');
    final seconds = every.inMicroseconds / 1e6;
    final filters = [
      ...videoFilters(EditSpec(crop: edit.crop, rotation: edit.rotation, flipH: edit.flipH, flipV: edit.flipV, deinterlace: edit.deinterlace)),
      'fps=1/${_num(seconds)}',
    ];
    final args = <String>[..._common, ..._inputTrim(edit.trim, media.duration), '-i', media.path, '-vf', filters.join(','), '-an'];
    switch (format) {
      case SnapshotFormat.png:
        args.addAll(['-c:v', 'png']);
      case SnapshotFormat.jpg:
        args.addAll(['-c:v', 'mjpeg', '-q:v', '2']);
      case SnapshotFormat.webp:
        args.addAll(['-c:v', 'libwebp', '-lossless', '1']);
    }
    args.add(outputPattern);
    return BuiltCommand(args: args, expectedDuration: edit.trim?.length ?? media.duration);
  }

  /// Output pattern for numbered image sequences. FFmpeg's image2 muxer
  /// treats every `%` in the path as a pattern specifier, so a `%` in a
  /// folder name (e.g. "100% done") must be doubled.
  static String imageSequencePattern(String dir, String extension) => '${dir.replaceAll('%', '%%')}\\frame_%05d.$extension';

  @override
  String sequencePattern(String dir, String extension) => imageSequencePattern(dir, extension);

  /// Small JPEG for the timeline filmstrip.
  List<String> thumbnail({required String input, required Duration at, required int height, required String output}) => [
    '-hide_banner',
    '-nostdin',
    '-y',
    '-loglevel',
    'error',
    '-ss',
    ffmpegTimestamp(at),
    '-i',
    input,
    '-frames:v',
    '1',
    '-an',
    '-vf',
    'scale=-2:$height',
    '-q:v',
    '5',
    output,
  ];

  // ---------------------------------------------------------------------------
  // Audio extraction
  // ---------------------------------------------------------------------------

  @override
  BuiltCommand extractAudio({
    required MediaInfo media,
    required AudioExportFormat format,
    required String output,
    int bitrateKbps = 192,
    EditSpec edit = EditSpec.empty,
  }) {
    if (!media.hasAudio) throw const CommandException('The file has no audio track.');
    final aFilters = audioFilters(edit.copyWith(mute: false));
    final args = <String>[..._common, ..._inputTrim(edit.trim, media.duration), '-i', media.path, '-map', '0:a:0', '-vn', '-sn'];
    final af = format == AudioExportFormat.copy ? const <String>[] : [...aFilters, if (format == AudioExportFormat.opus) opusChannelLayouts];
    if (af.isNotEmpty) args.addAll(['-af', af.join(',')]);
    final warnings = <String>[];
    if (aFilters.isNotEmpty && format == AudioExportFormat.copy) warnings.add('Speed/volume edits are ignored when copying the original audio stream.');
    switch (format) {
      case AudioExportFormat.mp3:
        args.addAll(['-c:a', 'libmp3lame', '-b:a', '${bitrateKbps}k']);
      case AudioExportFormat.m4a:
        args.addAll(['-c:a', 'aac', '-b:a', '${bitrateKbps}k', '-movflags', '+faststart']);
      case AudioExportFormat.wav:
        args.addAll(['-c:a', 'pcm_s16le']);
      case AudioExportFormat.flac:
        args.addAll(['-c:a', 'flac', '-compression_level', '8']);
      case AudioExportFormat.opus:
        args.addAll(['-c:a', 'libopus', '-b:a', '${bitrateKbps}k']);
      case AudioExportFormat.copy:
        args.addAll(['-c:a', 'copy']);
    }
    args.addAll(['-map_metadata', '0', output]);
    final expected = format == AudioExportFormat.copy ? (edit.trim?.length ?? media.duration) : edit.copyWith(mute: false).outputDuration(media.duration);
    return BuiltCommand(args: args, expectedDuration: expected, warnings: warnings);
  }

  // ---------------------------------------------------------------------------
  // Merge (concatenate)
  // ---------------------------------------------------------------------------

  /// Escapes a path for an FFmpeg concat list (`file '...'`).
  static String concatListEntry(String path) => "file '${path.replaceAll("'", r"'\''")}'";

  static const fastMergeAudioMessage =
      'Fast merge needs the same audio in every file (all with or all without audio, same codec, channels and sample rate). Use "Re-encode" merge instead.';

  /// Whether two files can be stream-copy concatenated audio-wise: both
  /// without audio, or the same first-audio codec, channel count and sample
  /// rate (unknown sample rates are not compared). The concat demuxer takes
  /// its streams from the first file only, so a mismatch loses or corrupts
  /// audio. Shared with AndroidTaskBuilder.
  static bool sameAudioLayout(MediaInfo a, MediaInfo b) {
    if (a.hasAudio != b.hasAudio) return false;
    if (!a.hasAudio) return true;
    final x = a.audioStreams.first, y = b.audioStreams.first;
    if (x.codec != y.codec || x.channels != y.channels) return false;
    return x.sampleRate == null || y.sampleRate == null || x.sampleRate == y.sampleRate;
  }

  /// Lossless join: requires every input to share codecs/resolution and audio layout.
  @override
  BuiltCommand mergeCopy({required List<MediaInfo> inputs, required String listFile, required String output}) {
    if (inputs.length < 2) throw const CommandException('Select at least two videos to merge.');
    final first = inputs.first;
    for (final m in inputs.skip(1)) {
      final a = first.video, b = m.video;
      if ((a == null) != (b == null) || (a != null && (a.codec != b!.codec || a.width != b.width || a.height != b.height))) {
        throw const CommandException('Fast merge needs identical codec and resolution in every file. Use "Re-encode" merge instead.');
      }
      if (!sameAudioLayout(first, m)) throw const CommandException(fastMergeAudioMessage);
    }
    final total = inputs.fold(Duration.zero, (s, m) => s + m.duration);
    final list = inputs.map((m) => concatListEntry(m.path)).join('\n');
    return BuiltCommand(
      args: [..._common, '-f', 'concat', '-safe', '0', '-i', listFile, '-map', '0:v?', '-map', '0:a?', '-c', 'copy', '-movflags', '+faststart', output],
      expectedDuration: total,
      tempFiles: {listFile: '$list\n'},
    );
  }

  /// Re-encoding join: normalizes resolution, fps, SAR and audio layout so
  /// any mix of sources works. Inputs without audio get generated silence.
  @override
  BuiltCommand mergeReencode({required List<MediaInfo> inputs, required ConvertOptions options, required String output}) {
    if (inputs.length < 2) throw const CommandException('Select at least two videos to merge.');
    if (inputs.any((m) => !m.hasVideo)) throw const CommandException('Every file in a merge must contain video.');
    final ref = inputs.first;
    final (w0, h0) = ref.displaySize!;
    final w = w0 & ~1, h = h0 & ~1;
    final fps = (ref.video!.fps > 0 ? ref.video!.fps : 30).clamp(1, 120);
    final args = <String>[..._common];
    for (final m in inputs) {
      args.addAll(['-i', m.path]);
    }
    final silentIndex = <int, int>{};
    var next = inputs.length;
    for (var i = 0; i < inputs.length; i++) {
      if (!inputs[i].hasAudio) {
        args.addAll(['-f', 'lavfi', '-t', ffmpegTimestamp(inputs[i].duration), '-i', 'anullsrc=r=48000:cl=stereo']);
        silentIndex[i] = next++;
      }
    }
    final graph = StringBuffer();
    for (var i = 0; i < inputs.length; i++) {
      graph.write(
        '[$i:v:0]scale=$w:$h:force_original_aspect_ratio=decrease:flags=lanczos,'
        'pad=$w:$h:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=${_num(fps.toDouble())},format=yuv420p[v$i];',
      );
      final aSrc = silentIndex.containsKey(i) ? '${silentIndex[i]}:a:0' : '$i:a:0';
      graph.write('[$aSrc]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a$i];');
    }
    for (var i = 0; i < inputs.length; i++) {
      graph.write('[v$i][a$i]');
    }
    graph.write('concat=n=${inputs.length}:v=1:a=1[v][a]');
    final o = options.normalized().copyWith(quality: options.quality == QualityMode.lossless ? QualityMode.visuallyLossless : options.quality);
    final total = inputs.fold(Duration.zero, (s, m) => s + m.duration);
    final warnings = <String>[];
    args.addAll(['-filter_complex', graph.toString(), '-map', '[v]', '-map', '[a]']);
    args.addAll(_videoEncoderArgs(o, ref, total, warnings));
    args.addAll([
      '-c:a',
      o.container == OutputContainer.webm ? 'libopus' : 'aac',
      '-b:a',
      '${o.audioBitrateKbps}k',
      if (o.container == OutputContainer.mp4 || o.container == OutputContainer.mov) ...['-movflags', '+faststart'],
      output,
    ]);
    return BuiltCommand(args: args, expectedDuration: total, warnings: warnings);
  }
}
