/// Non-destructive edit description applied when exporting a clip.
///
/// Order of the filter graph (see `CommandBuilder.videoFilters`):
///   deinterlace -> crop -> flip -> rotate -> scale -> fps -> speed
/// (flip before rotate, like the editor preview `RotatedBox(Transform.flip)`
/// and the Android engine).
/// Crop coordinates are always in *source* pixel space (before rotation),
/// which is what the editor overlay shows.
library;

class TrimRange {
  const TrimRange(this.start, this.end);
  final Duration start;
  final Duration end;

  Duration get length => end - start;

  bool isValidFor(Duration total) => start >= Duration.zero && end > start && (total == Duration.zero || end <= total + const Duration(milliseconds: 50));

  /// True when the range covers (almost) the whole media, so no trim args are
  /// needed. Tolerance absorbs frame rounding from the slider.
  bool coversAll(Duration total) => start <= const Duration(milliseconds: 20) && (total - end).abs() <= const Duration(milliseconds: 40);

  @override
  bool operator ==(Object other) => other is TrimRange && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => 'TrimRange($start, $end)';
}

class CropRect {
  const CropRect({required this.x, required this.y, required this.width, required this.height});
  final int x;
  final int y;
  final int width;
  final int height;

  /// Codecs using 4:2:0 subsampling need even dimensions/offsets.
  CropRect evenAligned() => CropRect(x: x & ~1, y: y & ~1, width: width & ~1, height: height & ~1);

  bool fitsIn(int srcW, int srcH) => x >= 0 && y >= 0 && width >= 2 && height >= 2 && x + width <= srcW && y + height <= srcH;

  /// Largest centered rect of [aspect] (w/h) inside the source frame.
  static CropRect centeredAspect(int srcW, int srcH, double aspect) {
    var w = srcW;
    var h = (srcW / aspect).round();
    if (h > srcH) {
      h = srcH;
      w = (srcH * aspect).round();
    }
    return CropRect(x: (srcW - w) ~/ 2, y: (srcH - h) ~/ 2, width: w, height: h).evenAligned();
  }

  @override
  bool operator ==(Object other) => other is CropRect && other.x == x && other.y == y && other.width == width && other.height == height;
  @override
  int get hashCode => Object.hash(x, y, width, height);
}

class EditSpec {
  const EditSpec({
    this.trim,
    this.crop,
    this.rotation = 0,
    this.flipH = false,
    this.flipV = false,
    this.scaleHeight,
    this.fps,
    this.speed = 1.0,
    this.volume = 1.0,
    this.mute = false,
    this.deinterlace = false,
  });

  final TrimRange? trim;
  final CropRect? crop;
  final int rotation; // 0, 90, 180, 270 clockwise
  final bool flipH;
  final bool flipV;
  final int? scaleHeight; // e.g. 1080, 720; width keeps aspect
  final double? fps;
  final double speed; // 0.25 .. 4.0
  final double volume; // 0 .. 3 (1 = unchanged)
  final bool mute;
  final bool deinterlace;

  static const empty = EditSpec();

  /// True when the spec requires decoding+filtering video (so stream copy is
  /// impossible). Trim alone does NOT require re-encoding.
  bool get needsVideoFilter => crop != null || rotation % 360 != 0 || flipH || flipV || scaleHeight != null || fps != null || speed != 1.0 || deinterlace;

  bool get needsAudioFilter => !mute && (speed != 1.0 || volume != 1.0);

  bool get isIdentity => trim == null && !needsVideoFilter && !needsAudioFilter && !mute;

  /// Expected output duration — used for progress % and target-size bitrate.
  Duration outputDuration(Duration source) {
    final base = trim?.length ?? source;
    if (speed == 1.0) return base;
    return Duration(microseconds: (base.inMicroseconds / speed).round());
  }

  /// Returns human readable problems; empty list means the spec is usable.
  List<String> validate({required Duration duration, int? srcWidth, int? srcHeight}) {
    final errors = <String>[];
    final t = trim;
    if (t != null) {
      if (t.start < Duration.zero) errors.add('Trim start cannot be negative.');
      if (t.end <= t.start) errors.add('Trim end must be after trim start.');
      if (duration > Duration.zero && t.end > duration + const Duration(milliseconds: 50)) {
        errors.add('Trim end is past the end of the video.');
      }
      if (t.length < const Duration(milliseconds: 100)) errors.add('Clip is too short (minimum 0.1 s).');
    }
    if (rotation % 90 != 0) errors.add('Rotation must be a multiple of 90°.');
    if (speed < 0.25 || speed > 4.0) errors.add('Speed must be between 0.25× and 4×.');
    if (volume < 0 || volume > 3) errors.add('Volume must be between 0% and 300%.');
    if (fps != null && (fps! < 1 || fps! > 240)) errors.add('Frame rate must be between 1 and 240.');
    if (scaleHeight != null && (scaleHeight! < 16 || scaleHeight! > 8640)) errors.add('Output height is out of range.');
    final c = crop;
    if (c != null && srcWidth != null && srcHeight != null && srcWidth > 0 && srcHeight > 0 && !c.fitsIn(srcWidth, srcHeight)) {
      errors.add('Crop area is outside the video frame.');
    }
    return errors;
  }

  EditSpec copyWith({
    TrimRange? trim,
    bool clearTrim = false,
    CropRect? crop,
    bool clearCrop = false,
    int? rotation,
    bool? flipH,
    bool? flipV,
    int? scaleHeight,
    bool clearScale = false,
    double? fps,
    bool clearFps = false,
    double? speed,
    double? volume,
    bool? mute,
    bool? deinterlace,
  }) => EditSpec(
    trim: clearTrim ? null : (trim ?? this.trim),
    crop: clearCrop ? null : (crop ?? this.crop),
    rotation: ((rotation ?? this.rotation) % 360 + 360) % 360,
    flipH: flipH ?? this.flipH,
    flipV: flipV ?? this.flipV,
    scaleHeight: clearScale ? null : (scaleHeight ?? this.scaleHeight),
    fps: clearFps ? null : (fps ?? this.fps),
    speed: speed ?? this.speed,
    volume: volume ?? this.volume,
    mute: mute ?? this.mute,
    deinterlace: deinterlace ?? this.deinterlace,
  );
}
