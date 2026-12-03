import 'dart:convert';
import '../util/path_utils.dart';

/// Result of `ffprobe -print_format json -show_format -show_streams`.
///
/// Parsing is defensive: ffprobe output varies a lot between containers
/// (e.g. MPEG-TS has no per-stream duration, MKV stores it in tags, images
/// report `N/A`). Anything missing becomes null instead of throwing.
class MediaInfo {
  const MediaInfo({
    required this.path,
    required this.duration,
    required this.sizeBytes,
    required this.formatName,
    this.bitRate,
    this.video,
    this.audioStreams = const [],
    this.subtitleCount = 0,
    this.subtitleCodecs = const [],
    this.displayName,
  });

  /// File path (Windows) or `content://` URI (Android).
  final String path;

  /// Human file name when [path] is not a file path (Android content URIs).
  final String? displayName;
  final Duration duration;
  final int sizeBytes;
  final String formatName;
  final int? bitRate;
  final VideoStreamInfo? video;
  final List<AudioStreamInfo> audioStreams;
  final int subtitleCount;

  /// Codec name per subtitle stream in source order (`subrip`, `mov_text`,
  /// `ass`, `hdmv_pgs_subtitle`…). May be empty or shorter than
  /// [subtitleCount] when the prober did not report codecs (older callers,
  /// Android); missing entries mean "unknown".
  final List<String> subtitleCodecs;

  bool get hasVideo => video != null;
  bool get hasAudio => audioStreams.isNotEmpty;

  /// File name used for display and as the stem of output names.
  String get name => displayName ?? fileName(path);

  /// Builds from the map returned by the Android engine's `probe` call
  /// (MediaExtractor + MediaMetadataRetriever). Keys: durationMs, size,
  /// displayName, mime, video{mime,width,height,rotation,fps,bitrate,bitDepth},
  /// audio[{mime,channels,sampleRate,bitrate}].
  static MediaInfo fromAndroid(String path, Map<Object?, Object?> m) {
    final v = (m['video'] as Map?)?.cast<String, Object?>();
    final audio = (m['audio'] as List?)?.whereType<Map>().map((a) => a.cast<String, Object?>()).toList() ?? const [];
    int? i(Object? x) => x is num ? x.toInt() : int.tryParse('${x ?? ''}');
    return MediaInfo(
      path: path,
      displayName: m['displayName'] as String?,
      duration: Duration(milliseconds: i(m['durationMs']) ?? 0),
      sizeBytes: i(m['size']) ?? 0,
      formatName: (m['mime'] ?? '').toString(),
      bitRate: i(m['bitrate']),
      video: v == null
          ? null
          : VideoStreamInfo(
              codec: codecFromMime(v['mime']?.toString()),
              width: i(v['width']) ?? 0,
              height: i(v['height']) ?? 0,
              fps: (v['fps'] is num && (v['fps']! as num) > 0) ? (v['fps']! as num).toDouble() : 30,
              bitRate: i(v['bitrate']),
              rotation: (((i(v['rotation']) ?? 0) % 360) + 360) % 360,
              bitDepth: i(v['bitDepth']) ?? 8,
            ),
      audioStreams: [
        for (final a in audio)
          AudioStreamInfo(
            codec: codecFromMime(a['mime']?.toString()),
            channels: i(a['channels']) ?? 2,
            sampleRate: i(a['sampleRate']),
            bitRate: i(a['bitrate']),
          ),
      ],
    );
  }

  /// Android MIME → FFmpeg-style codec name, so both engines share vocabulary.
  static String codecFromMime(String? mime) => switch (mime) {
    'video/avc' => 'h264',
    'video/hevc' => 'hevc',
    'video/av01' => 'av1',
    'video/x-vnd.on2.vp9' => 'vp9',
    'video/x-vnd.on2.vp8' => 'vp8',
    'video/mp4v-es' => 'mpeg4',
    'video/3gpp' => 'h263',
    'video/mpeg2' => 'mpeg2video',
    'audio/mp4a-latm' => 'aac',
    'audio/mpeg' => 'mp3',
    'audio/opus' => 'opus',
    'audio/vorbis' => 'vorbis',
    'audio/flac' => 'flac',
    'audio/raw' => 'pcm_s16le',
    'audio/ac3' => 'ac3',
    'audio/eac3' => 'eac3',
    null => 'unknown',
    _ => mime.split('/').last,
  };

  /// Display dimensions after applying rotation metadata.
  (int, int)? get displaySize {
    final v = video;
    if (v == null) return null;
    final rotated = v.rotation.abs() % 180 == 90;
    return rotated ? (v.height, v.width) : (v.width, v.height);
  }

  static MediaInfo parse(String path, String ffprobeJson) {
    final root = jsonDecode(ffprobeJson);
    if (root is! Map<String, dynamic>) {
      throw const FormatException('ffprobe output is not a JSON object');
    }
    final format = (root['format'] as Map?)?.cast<String, dynamic>() ?? const {};
    final streams = (root['streams'] as List?)?.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() ?? const [];

    VideoStreamInfo? video;
    final audio = <AudioStreamInfo>[];
    final subs = <String>[];
    Duration? streamDuration;
    for (final s in streams) {
      final type = s['codec_type'];
      final disposition = (s['disposition'] as Map?)?.cast<String, dynamic>() ?? const {};
      if (type == 'video') {
        // Skip embedded cover art (attached_pic) — it is not the real video.
        if (disposition['attached_pic'] == 1) continue;
        video ??= VideoStreamInfo.fromJson(s);
        streamDuration ??= _parseSeconds(s['duration']);
      } else if (type == 'audio') {
        audio.add(AudioStreamInfo.fromJson(s));
        streamDuration ??= _parseSeconds(s['duration']);
      } else if (type == 'subtitle') {
        subs.add((s['codec_name'] ?? 'unknown').toString());
      }
    }

    final duration = _parseSeconds(format['duration']) ?? streamDuration ?? Duration.zero;
    return MediaInfo(
      path: path,
      duration: duration,
      sizeBytes: _parseInt(format['size']) ?? 0,
      formatName: (format['format_name'] ?? '').toString(),
      bitRate: _parseInt(format['bit_rate']),
      video: video,
      audioStreams: audio,
      subtitleCount: subs.length,
      subtitleCodecs: subs,
    );
  }
}

class VideoStreamInfo {
  const VideoStreamInfo({
    required this.codec,
    required this.width,
    required this.height,
    required this.fps,
    this.pixFmt,
    this.bitRate,
    this.rotation = 0,
    this.bitDepth = 8,
    this.interlaced = false,
  });

  final String codec;
  final int width;
  final int height;
  final double fps;
  final String? pixFmt;
  final int? bitRate;
  final int rotation;
  final int bitDepth;
  final bool interlaced;

  bool get isHdrCapable => bitDepth > 8;

  factory VideoStreamInfo.fromJson(Map<String, dynamic> s) {
    final pix = s['pix_fmt']?.toString();
    var rotation = 0;
    final tags = (s['tags'] as Map?)?.cast<String, dynamic>() ?? const {};
    final rotateTag = int.tryParse('${tags['rotate'] ?? ''}');
    if (rotateTag != null) rotation = rotateTag;
    final sideData = s['side_data_list'];
    if (sideData is List) {
      for (final sd in sideData.whereType<Map>()) {
        final r = sd['rotation'];
        if (r is num) rotation = -r.toInt(); // display matrix is counter-clockwise
      }
    }
    final fieldOrder = s['field_order']?.toString() ?? 'progressive';
    return VideoStreamInfo(
      codec: (s['codec_name'] ?? 'unknown').toString(),
      width: _parseInt(s['width']) ?? 0,
      height: _parseInt(s['height']) ?? 0,
      fps: parseFrameRate(s['avg_frame_rate']?.toString()) ?? parseFrameRate(s['r_frame_rate']?.toString()) ?? 0,
      pixFmt: pix,
      bitRate: _parseInt(s['bit_rate']),
      rotation: ((rotation % 360) + 360) % 360,
      bitDepth: _bitDepthFor(pix, s['bits_per_raw_sample']),
      interlaced: fieldOrder != 'progressive' && fieldOrder != 'unknown',
    );
  }

  static int _bitDepthFor(String? pixFmt, Object? raw) {
    final rawInt = _parseInt(raw);
    if (rawInt != null && rawInt > 0) return rawInt;
    if (pixFmt == null) return 8;
    final m = RegExp(r'p(\d{2})(le|be)?$').firstMatch(pixFmt);
    return m == null ? 8 : int.parse(m.group(1)!);
  }
}

class AudioStreamInfo {
  const AudioStreamInfo({required this.codec, this.channels = 2, this.sampleRate, this.bitRate});
  final String codec;
  final int channels;
  final int? sampleRate;
  final int? bitRate;

  factory AudioStreamInfo.fromJson(Map<String, dynamic> s) => AudioStreamInfo(
    codec: (s['codec_name'] ?? 'unknown').toString(),
    channels: _parseInt(s['channels']) ?? 2,
    sampleRate: _parseInt(s['sample_rate']),
    bitRate: _parseInt(s['bit_rate']),
  );
}

/// Parses `30000/1001`, `25/1`, `29.97`. Returns null for `0/0` and junk.
double? parseFrameRate(String? value) {
  if (value == null || value.isEmpty) return null;
  if (value.contains('/')) {
    final parts = value.split('/');
    if (parts.length != 2) return null;
    final n = double.tryParse(parts[0]);
    final d = double.tryParse(parts[1]);
    if (n == null || d == null || d == 0 || n <= 0) return null;
    return n / d;
  }
  final v = double.tryParse(value);
  return (v == null || v <= 0) ? null : v;
}

Duration? _parseSeconds(Object? v) {
  final d = double.tryParse('${v ?? ''}');
  if (d == null || d.isNaN || d.isInfinite || d < 0) return null;
  return Duration(microseconds: (d * 1e6).round());
}

int? _parseInt(Object? v) {
  if (v is int) return v;
  return int.tryParse('${v ?? ''}');
}
