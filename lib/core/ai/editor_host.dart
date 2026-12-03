/// The editor seen by the assistant: a text-only snapshot of the clip
/// ([AiClipState]) and the small set of actions the validated tools may run
/// ([AiEditorHost], implemented by the editor UI; a fake in tests).
library;

import 'dart:async';

import '../engine/media_engine.dart';
import '../models/edit_spec.dart';
import '../models/options.dart';

/// Metadata of the clip open in the editor. Never carries a path; [sourceName]
/// is only used locally to scrub tool results and is never sent.
class AiClipState {
  const AiClipState({
    required this.caps,
    this.hasClip = true,
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.hasAudio = true,
    this.rotation = 0,
    this.videoCodec,
    this.audioCodec,
    this.edit = EditSpec.empty,
    this.playhead = Duration.zero,
    this.sourceName,
  });

  /// No clip open: every tool fails with a clear message.
  const AiClipState.none(this.caps)
    : hasClip = false,
      duration = Duration.zero,
      width = 0,
      height = 0,
      fps = 0,
      hasAudio = false,
      rotation = 0,
      videoCodec = null,
      audioCodec = null,
      edit = EditSpec.empty,
      playhead = Duration.zero,
      sourceName = null;

  final EngineCapabilities caps;
  final bool hasClip;
  final Duration duration;

  /// Frame size in the space [EditSpec.crop] uses (what the editor overlay shows).
  final int width;
  final int height;
  final double fps;
  final bool hasAudio;

  /// Rotation metadata of the source (0/90/180/270), informational.
  final int rotation;
  final String? videoCodec;
  final String? audioCodec;

  /// Current edit (trim, crop, rotation, flips, scale, fps, speed, volume, mute, deinterlace).
  final EditSpec edit;
  final Duration playhead;

  /// Display name of the source file. Local only: used to scrub it from tool results.
  final String? sourceName;

  AiClipState copyWith({EditSpec? edit, Duration? playhead}) => AiClipState(
    caps: caps,
    hasClip: hasClip,
    duration: duration,
    width: width,
    height: height,
    fps: fps,
    hasAudio: hasAudio,
    rotation: rotation,
    videoCodec: videoCodec,
    audioCodec: audioCodec,
    edit: edit ?? this.edit,
    playhead: playhead ?? this.playhead,
    sourceName: sourceName,
  );

  double get durationS => duration.inMicroseconds / 1e6;

  /// Width/height of the picture before scaling: crop (or frame), then the edit rotation.
  (int, int) get preScaleSize {
    final c = edit.crop;
    var w = c?.width ?? width;
    var h = c?.height ?? height;
    if (edit.rotation % 180 != 0) (w, h) = (h, w);
    return (w, h);
  }

  /// JSON the model sees (metadata only, no names or paths).
  Map<String, Object?> describe() {
    if (!hasClip) return {'open': false};
    final e = edit;
    final out = e.outputDuration(duration);
    return {
      'open': true,
      'clip': {
        'duration_s': _r(durationS),
        'width': width,
        'height': height,
        'fps': _r(fps),
        'has_audio': hasAudio,
        'rotation_metadata': rotation,
        'video_codec': ?videoCodec,
        'audio_codec': ?audioCodec,
      },
      'edit': {
        'trim': e.trim == null ? null : {'start_s': _r(e.trim!.start.inMicroseconds / 1e6), 'end_s': _r(e.trim!.end.inMicroseconds / 1e6)},
        'crop': e.crop == null ? null : {'x': e.crop!.x, 'y': e.crop!.y, 'width': e.crop!.width, 'height': e.crop!.height},
        'rotation': e.rotation,
        'flip_horizontal': e.flipH,
        'flip_vertical': e.flipV,
        'output_height': e.scaleHeight,
        'fps': e.fps,
        'speed': e.speed,
        'volume_percent': (e.volume * 100).round(),
        'muted': e.mute,
        'deinterlace': e.deinterlace,
      },
      'output_duration_s': _r(out.inMicroseconds / 1e6),
      'playhead_s': _r(playhead.inMicroseconds / 1e6),
      'engine': {
        'video_formats': [for (final c in caps.containers) c.name],
        'audio_export_formats': [for (final f in caps.audioFormats) f.name],
        'gif': caps.animatedFormats.contains(AnimatedFormat.gif),
        'deinterlace': caps.deinterlace,
      },
    };
  }

  static double _r(double v) => (v * 1000).roundToDouble() / 1000;
}

/// Implemented by the editor UI. Methods may throw; the message of a thrown
/// [StateError]/[ArgumentError]/[Exception] becomes the failed tool result.
/// Result texts must be short and must not contain file names or paths
/// (they are scrubbed anyway).
abstract class AiEditorHost {
  AiClipState get state;

  /// Replaces the whole edit (trim and crop included) — reviewable.
  void applyEdit(EditSpec edit);

  void seek(Duration position);

  /// Queue a convert job with the current edit; returns e.g. "added to the queue as job 3".
  FutureOr<String> exportVideo(OutputContainer container, QualityMode quality);

  FutureOr<String> exportGif({int? fps, int? width});

  FutureOr<String> snapshot(Duration at);

  FutureOr<String> extractAudio(AudioExportFormat format);
}

/// Outcome of one tool call (sent back to the model as `{"ok":…,"message":…}`).
class AiToolResult {
  const AiToolResult.ok(this.message) : ok = true;
  const AiToolResult.fail(this.message) : ok = false;
  final bool ok;
  final String message;

  Map<String, Object?> toJson() => {'ok': ok, 'message': message};
}

/// Field-by-field equality (EditSpec has no `==`).
bool sameEdit(EditSpec a, EditSpec b) =>
    a.trim == b.trim &&
    a.crop == b.crop &&
    a.rotation == b.rotation &&
    a.flipH == b.flipH &&
    a.flipV == b.flipV &&
    a.scaleHeight == b.scaleHeight &&
    a.fps == b.fps &&
    a.speed == b.speed &&
    a.volume == b.volume &&
    a.mute == b.mute &&
    a.deinterlace == b.deinterlace;

/// `0:05`, `1:02.5`, `1:00:03` — compact clock for step texts.
String formatSeconds(double s) {
  final ms = (s * 1000).round();
  final h = ms ~/ 3600000;
  final m = (ms ~/ 60000) % 60;
  final sec = (ms ~/ 1000) % 60;
  final frac = ms % 1000;
  final head = h > 0 ? '$h:${m.toString().padLeft(2, '0')}' : '$m';
  var tail = ':${sec.toString().padLeft(2, '0')}';
  if (frac != 0) tail += '.${frac.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '')}';
  return head + tail;
}
