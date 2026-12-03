/// The assistant's tool catalog and validating registry. One definition drives
/// the OpenAI tool JSON (strict object schema), the Anthropic `input_schema`,
/// validation, the offline planner and the step texts. Tools the engine can't
/// run are left out of the catalog (rule 4).
library;

import '../models/options.dart';
import '../util/time_format.dart';
import 'editor_host.dart';
import 'transport.dart';

enum AiParamType { number, integer, boolean, choice, time }

enum AiToolKind { edit, view, export }

class AiParam {
  const AiParam(this.name, this.type, this.description, {this.required = true, this.min, this.max, this.choices = const [], this.aliases = const []});
  final String name;
  final AiParamType type;
  final String description;
  final bool required;
  final double? min;
  final double? max;

  /// Allowed values for [AiParamType.choice] (canonical spelling).
  final List<String> choices;

  /// Other names models use for this parameter (`start` for `start_s`).
  final List<String> aliases;

  bool get _numericChoices => choices.isNotEmpty && choices.every((c) => int.tryParse(c) != null);

  JsonMap schema() => switch (type) {
    AiParamType.number || AiParamType.time => {'type': 'number', 'description': description, 'minimum': ?min, 'maximum': ?max},
    AiParamType.integer => {'type': 'integer', 'description': description, 'minimum': ?min?.round(), 'maximum': ?max?.round()},
    AiParamType.boolean => {'type': 'boolean', 'description': description},
    AiParamType.choice =>
      _numericChoices
          ? {
              'type': 'integer',
              'description': description,
              'enum': [for (final c in choices) int.parse(c)],
            }
          : {'type': 'string', 'description': description, 'enum': choices},
  };
}

class AiToolDef {
  const AiToolDef(this.name, this.label, this.description, this.kind, [this.params = const []]);
  final String name;

  /// Step text prefix, e.g. "Trim".
  final String label;
  final String description;
  final AiToolKind kind;
  final List<AiParam> params;

  /// Edit tools change the reviewable edit state.
  bool get mutates => kind == AiToolKind.edit;

  JsonMap toOpenAi() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': {
        'type': 'object',
        'properties': {for (final p in params) p.name: p.schema()},
        'required': [for (final p in params.where((p) => p.required)) p.name],
        'additionalProperties': false,
      },
    },
  };
}

/// A call that passed validation: canonical names, typed values.
class AiValidCall {
  const AiValidCall(this.tool, this.args);
  final AiToolDef tool;

  /// number/time → double, integer → int, boolean → bool, choice → String.
  final Map<String, Object> args;

  double? num(String k) => args[k] as double?;
  int? integer(String k) => args[k] as int?;
  bool? flag(String k) => args[k] as bool?;
  String? choice(String k) => args[k] as String?;
}

/// `(call, null)` or `(null, error)`.
typedef AiValidation = (AiValidCall?, String?);

/// Export qualities offered to the model → [QualityMode].
const aiQualities = {
  'original': QualityMode.lossless,
  'lossless': QualityMode.visuallyLossless,
  'high': QualityMode.high,
  'balanced': QualityMode.balanced,
  'small': QualityMode.small,
};

const aiAspects = {'1:1': 1.0, '9:16': 9 / 16, '16:9': 16 / 9, '4:5': 4 / 5, '4:3': 4 / 3, '21:9': 21 / 9};

/// Every tool name the app knows (also those an engine may leave out).
const aiAllToolNames = {
  'trim',
  'clear_trim',
  'set_speed',
  'rotate',
  'flip',
  'crop_aspect',
  'set_resolution',
  'set_frame_rate',
  'set_volume',
  'mute',
  'deinterlace',
  'reset_edits',
  'seek',
  'export_video',
  'export_gif',
  'snapshot',
  'extract_audio',
};

class AiToolRegistry {
  AiToolRegistry._(this.state, this.tools);

  /// Catalog for [state]'s engine capabilities.
  factory AiToolRegistry.forState(AiClipState state) => AiToolRegistry._(state, List.unmodifiable(_catalog(state)));

  final AiClipState state;
  final List<AiToolDef> tools;

  AiToolDef? operator [](String name) => tools.where((t) => t.name == name).firstOrNull;

  List<JsonMap> openAiTools() => [for (final t in tools) t.toOpenAi()];

  static List<AiToolDef> _catalog(AiClipState s) {
    final caps = s.caps;
    const time = 'Seconds from the start of the clip (decimals allowed).';
    final qualities = [
      for (final e in aiQualities.entries)
        if (caps.qualities.contains(e.value)) e.key,
    ];
    return [
      const AiToolDef('trim', 'Trim', 'Keep only the part of the clip between start_s and end_s (seconds).', AiToolKind.edit, [
        AiParam('start_s', AiParamType.time, time, min: 0, aliases: ['start', 'start_seconds', 'from', 'begin']),
        AiParam('end_s', AiParamType.time, '$time Must be after start_s and not past the end.', min: 0, aliases: ['end', 'end_seconds', 'to', 'stop']),
      ]),
      const AiToolDef('clear_trim', 'Clear trim', 'Use the whole clip again (remove the trim).', AiToolKind.edit),
      const AiToolDef('set_speed', 'Speed', 'Playback speed of the export (0.5 = half speed / slow motion, 2 = twice as fast).', AiToolKind.edit, [
        AiParam('speed', AiParamType.number, 'Speed factor, 0.25 to 4.', min: 0.25, max: 4),
      ]),
      const AiToolDef('rotate', 'Rotate', 'Rotate the picture clockwise, relative to the current rotation.', AiToolKind.edit, [
        AiParam('degrees', AiParamType.choice, 'Clockwise degrees (270 = 90° counter-clockwise).', choices: ['90', '180', '270']),
      ]),
      const AiToolDef('flip', 'Flip', 'Mirror the picture (toggles).', AiToolKind.edit, [
        AiParam('direction', AiParamType.choice, 'horizontal = mirror left/right, vertical = upside-down mirror.', choices: ['horizontal', 'vertical']),
      ]),
      AiToolDef('crop_aspect', 'Crop', 'Centred crop to an aspect ratio of the final picture (none removes the crop).', AiToolKind.edit, [
        AiParam(
          'aspect',
          AiParamType.choice,
          '9:16 = vertical (Reels/TikTok/Shorts), 1:1 = square.',
          choices: [...aiAspects.keys, 'none'],
          aliases: const ['ratio'],
        ),
      ]),
      const AiToolDef('set_resolution', 'Resolution', 'Output height in pixels (width keeps the aspect). Never above the source.', AiToolKind.edit, [
        AiParam('height', AiParamType.choice, 'original keeps the source size.', choices: ['original', '2160', '1440', '1080', '720', '480', '360']),
      ]),
      const AiToolDef('set_frame_rate', 'Frame rate', 'Output frame rate.', AiToolKind.edit, [
        AiParam('fps', AiParamType.choice, 'original keeps the source rate.', choices: ['original', '24', '25', '30', '50', '60'], aliases: ['frame_rate']),
      ]),
      const AiToolDef('set_volume', 'Volume', 'Audio volume in percent (100 = unchanged).', AiToolKind.edit, [
        AiParam('percent', AiParamType.number, '0 to 300.', min: 0, max: 300, aliases: ['volume']),
      ]),
      const AiToolDef('mute', 'Mute', 'Remove (true) or keep (false) the audio in the export.', AiToolKind.edit, [
        AiParam('muted', AiParamType.boolean, 'true removes the audio.', aliases: ['mute', 'enabled']),
      ]),
      if (caps.deinterlace)
        const AiToolDef('deinterlace', 'Deinterlace', 'Remove interlacing combs (for TV/camcorder footage).', AiToolKind.edit, [
          AiParam('enabled', AiParamType.boolean, 'true turns deinterlacing on.'),
        ]),
      const AiToolDef('reset_edits', 'Reset', 'Undo every edit: whole clip, no crop, normal speed and volume.', AiToolKind.edit),
      const AiToolDef('seek', 'Seek', 'Move the playhead (preview only, changes nothing).', AiToolKind.view, [
        AiParam('time_s', AiParamType.time, time, min: 0, aliases: ['time', 't', 'position']),
      ]),
      if (caps.containers.isNotEmpty && qualities.isNotEmpty)
        AiToolDef('export_video', 'Export video', 'Add a conversion of the clip with the current edits to the queue.', AiToolKind.export, [
          AiParam('format', AiParamType.choice, 'Output container.', choices: [for (final c in caps.containers) c.name], aliases: const ['container']),
          AiParam(
            'quality',
            AiParamType.choice,
            'lossless = visually lossless (default), original = no re-encode (no edits), small = smallest file.',
            required: false,
            choices: qualities,
          ),
        ]),
      if (caps.animatedFormats.contains(AnimatedFormat.gif))
        const AiToolDef('export_gif', 'GIF', 'Add an animated GIF of the trimmed clip to the queue.', AiToolKind.export, [
          AiParam('fps', AiParamType.integer, 'Frames per second, 5 to 30.', required: false, min: 5, max: 30),
          AiParam('width', AiParamType.integer, 'Width in pixels, 160 to 1280.', required: false, min: 160, max: 1280),
        ]),
      if (caps.snapshotFormats.isNotEmpty)
        const AiToolDef('snapshot', 'Snapshot', 'Save a still picture of one frame (default: the playhead).', AiToolKind.export, [
          AiParam('time_s', AiParamType.time, time, required: false, min: 0, aliases: ['time', 't', 'at']),
        ]),
      if (caps.audioFormats.isNotEmpty)
        AiToolDef('extract_audio', 'Extract audio', 'Add an audio-only export of the clip to the queue.', AiToolKind.export, [
          AiParam('format', AiParamType.choice, 'Audio format.', choices: [for (final f in caps.audioFormats) f.name]),
        ]),
    ];
  }

  /// Validates one call: tool exists, params known and typed, ranges and
  /// cross-field rules. Nothing runs here.
  AiValidation validate(String name, JsonMap? rawArgs) {
    final tool = this[name];
    if (tool == null) {
      return (null, aiAllToolNames.contains(name) ? "'$name' is not available with this engine." : "unknown tool '$name'");
    }
    final args = <String, Object>{};
    for (final e in (rawArgs ?? const {}).entries) {
      if (e.value == null) continue; // optional params sent as null
      final p = tool.params.where((p) => p.name == e.key || p.aliases.contains(e.key)).firstOrNull;
      if (p == null) return (null, "unknown parameter '${e.key}' for $name");
      if (args.containsKey(p.name)) return (null, "parameter '${p.name}' given twice");
      final (v, err) = _coerce(p, e.value!);
      if (err != null) return (null, '${p.name}: $err');
      args[p.name] = v!;
    }
    for (final p in tool.params) {
      if (p.required && !args.containsKey(p.name)) return (null, "missing parameter '${p.name}'");
    }
    final cross = _crossCheck(tool, args);
    return cross == null ? (AiValidCall(tool, args), null) : (null, cross);
  }

  static final _numSuffix = RegExp(r'\s*(x|×|%|fps|p|sec|secs|seconds?|s)$', caseSensitive: false);

  static double? _number(Object v) {
    if (v is num) return v.toDouble();
    if (v is String) {
      final s = v.trim().replaceFirst(_numSuffix, '').trim().replaceAll(',', '.');
      final d = double.tryParse(s);
      return d == null || d.isNaN || d.isInfinite ? null : d;
    }
    return null;
  }

  (Object?, String?) _coerce(AiParam p, Object v) {
    switch (p.type) {
      case AiParamType.boolean:
        if (v is bool) return (v, null);
        final s = v.toString().trim().toLowerCase();
        if (const {'true', 'yes', 'on', '1'}.contains(s)) return (true, null);
        if (const {'false', 'no', 'off', '0'}.contains(s)) return (false, null);
        return (null, 'must be true or false');
      case AiParamType.number:
      case AiParamType.integer:
      case AiParamType.time:
        double? d;
        if (p.type == AiParamType.time && v is String && v.contains(':')) {
          d = parseClock(v.replaceFirst(_numSuffix, ''))?.inMicroseconds.toDouble();
          if (d != null) d /= 1e6;
        } else {
          d = _number(v);
        }
        if (d == null) return (null, 'must be a number');
        if (p.type == AiParamType.integer && d != d.roundToDouble()) return (null, 'must be a whole number');
        if (p.min != null && d < p.min!) return (null, 'must be at least ${_fmt(p.min!)}');
        if (p.max != null && d > p.max!) return (null, 'must be at most ${_fmt(p.max!)}');
        return (p.type == AiParamType.integer ? d.round() : d, null);
      case AiParamType.choice:
        var s = v is num ? _fmt(v.toDouble()) : v.toString().trim().toLowerCase();
        if (p.name == 'degrees') {
          final d = int.tryParse(s);
          if (d != null) s = '${(d % 360 + 360) % 360}';
        }
        if (p.name == 'aspect') s = s.replaceAll('/', ':').replaceAll('x', ':').replaceAll(' ', '');
        if (p.name == 'height' || p.name == 'fps') s = s.replaceFirst(_numSuffix, '');
        if (p.name == 'height' && s == '4k') s = '2160';
        final match = p.choices.where((c) => c.toLowerCase() == s).firstOrNull;
        return match == null ? (null, 'must be one of ${p.choices.join(', ')}') : (match, null);
    }
  }

  static String _fmt(double d) => d == d.roundToDouble() ? d.round().toString() : d.toString();

  String? _crossCheck(AiToolDef tool, Map<String, Object> a) {
    final s = state;
    if (!s.hasClip) return 'No clip is open in the editor.';
    final dur = s.durationS;
    String? pastEnd(double t, String what) =>
        dur > 0 && t > dur + 0.05 ? '$what ${formatSeconds(t)} is past the end of the clip (${formatSeconds(dur)}).' : null;
    switch (tool.name) {
      case 'trim':
        final start = a['start_s'] as double;
        final end = a['end_s'] as double;
        if (end <= start) return 'end_s must be after start_s.';
        if (pastEnd(start, 'start_s') case final e?) return e;
        if (pastEnd(end, 'end_s') case final e?) return e;
        if ((dur > 0 && end > dur ? dur : end) - start < 0.1) return 'The trimmed part is too short (minimum 0.1 s).';
      case 'seek' || 'snapshot':
        final t = a['time_s'] as double?;
        if (t != null) return pastEnd(t, 'time_s');
      case 'set_volume':
        if (!s.hasAudio) return 'The clip has no audio track.';
      case 'extract_audio':
        if (!s.hasAudio) return 'The clip has no audio track.';
      case 'crop_aspect':
        if (a['aspect'] != 'none' && (s.width <= 0 || s.height <= 0)) return 'The clip size is unknown, so it cannot be cropped.';
      case 'set_resolution':
        final h = a['height'] as String;
        if (h != 'original') {
          final (_, srcH) = s.preScaleSize;
          if (srcH > 0 && int.parse(h) > srcH) return 'Upscaling is not supported: the picture is ${srcH}p, so ${h}p would be larger.';
        }
      case 'export_video':
        final q = aiQualities[a['quality'] ?? 'lossless'];
        if (q == QualityMode.lossless && (s.edit.needsVideoFilter || s.edit.needsAudioFilter)) {
          return 'quality "original" copies the streams and cannot apply crop/rotate/speed/volume edits; choose lossless or another quality.';
        }
    }
    return null;
  }
}
