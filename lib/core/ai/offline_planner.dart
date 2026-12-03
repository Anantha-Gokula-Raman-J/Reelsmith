/// A keyword planner that speaks the same tool-calling protocol as a real
/// model. It powers the on-device mode (no network at all) and is the
/// fallback when the online service is not set up or unreachable. Its calls
/// go through the same registry validation as a model's.
library;

import 'dart:convert';

import 'providers.dart';
import 'transport.dart';

/// What the planner knows about the clip (parsed from the context message).
class PlanContext {
  const PlanContext({
    this.duration,
    this.trimStart,
    this.trimEnd,
    this.videoFormats = const ['mp4'],
    this.audioFormats = const ['mp3'],
    this.qualities = const ['lossless'],
  });
  final double? duration;
  final double? trimStart;
  final double? trimEnd;
  final List<String> videoFormats;
  final List<String> audioFormats;
  final List<String> qualities;
}

typedef PlannedCall = (String, JsonMap);

class OfflinePlanner implements ChatTransport {
  /// Prefix of the context line carrying the clip JSON (see `AssistantService.buildContext`).
  static const contextMarker = 'CURRENT CLIP (metadata only): ';

  static const helpText =
      'The on-device assistant understands simple requests like "trim from 0:05 to 0:20", "first 10 seconds", '
      '"remove the first 3 seconds", "speed up 2x", "slow motion", "rotate left", "flip", "mute", "volume 150%", '
      '"make it vertical for Reels", "square", "720p", "30 fps", "make a gif", "snapshot at 0:12", '
      '"extract audio as mp3" or "export as mp4". Connect an AI service in Settings for anything else.';

  @override
  String get displayName => 'On-device assistant';

  @override
  bool get isNetwork => false;

  @override
  Future<ChatReply> complete(List<JsonMap> messages, List<JsonMap> tools, String model, {CancelToken? cancel}) async {
    cancel?.throwIfCancelled();
    final last = messages.isEmpty ? const <String, Object?>{} : messages.last;
    if (last['role'] == 'tool') return ChatReply(_summarize(messages), AiProviders.offlineModel);
    final plan = OfflinePlanner.plan(last['content']?.toString() ?? '', contextFrom(messages, tools));
    if (plan.isEmpty) return const ChatReply({'role': 'assistant', 'content': helpText}, AiProviders.offlineModel);
    var i = 0;
    final calls = [
      for (final (tool, args) in plan)
        {
          'id': 'offline_${++i}',
          'type': 'function',
          'function': {'name': tool, 'arguments': jsonEncode(args)},
        },
    ];
    return ChatReply({'role': 'assistant', 'content': '', 'tool_calls': calls}, AiProviders.offlineModel);
  }

  /// Reads the clip JSON from the system message and the enums from the tools.
  static PlanContext contextFrom(List<JsonMap> messages, List<JsonMap> tools) {
    Map? clip;
    for (final m in messages.where((m) => m['role'] == 'system')) {
      final text = m['content']?.toString() ?? '';
      final at = text.indexOf(contextMarker);
      if (at < 0) continue;
      var line = text.substring(at + contextMarker.length);
      final nl = line.indexOf('\n');
      if (nl >= 0) line = line.substring(0, nl);
      try {
        final j = jsonDecode(line);
        if (j is Map) clip = j;
      } catch (_) {}
    }
    List<String> enumOf(String tool, String param, List<String> fallback) {
      for (final t in tools) {
        final f = t['function'];
        if (f is! Map || f['name'] != tool) continue;
        final values = ((f['parameters'] as Map?)?['properties'] as Map?)?[param]?['enum'];
        if (values is List) return [for (final v in values) v.toString()];
      }
      return fallback;
    }

    double? d(Object? v) => v is num ? v.toDouble() : null;
    final trim = (clip?['edit'] as Map?)?['trim'] as Map?;
    return PlanContext(
      duration: d((clip?['clip'] as Map?)?['duration_s']),
      trimStart: d(trim?['start_s']),
      trimEnd: d(trim?['end_s']),
      videoFormats: enumOf('export_video', 'format', const ['mp4']),
      audioFormats: enumOf('extract_audio', 'format', const ['mp3']),
      qualities: enumOf('export_video', 'quality', const ['lossless']),
    );
  }

  static JsonMap _summarize(List<JsonMap> messages) {
    final results = <(bool, String)>[];
    for (var i = messages.length - 1; i >= 0 && messages[i]['role'] == 'tool'; i--) {
      try {
        final r = jsonDecode(messages[i]['content']?.toString() ?? '{}') as Map;
        results.insert(0, (r['ok'] == true, r['message']?.toString() ?? ''));
      } catch (_) {
        results.insert(0, (false, 'unreadable result'));
      }
    }
    final ok = results.where((r) => r.$1).length;
    final text = ok == results.length
        ? 'Done: ${results.map((r) => r.$2).join('; ')}.'
        : '$ok of ${results.length} steps worked. Problems: ${results.where((r) => !r.$1).map((r) => r.$2).join('; ')}.';
    return {'role': 'assistant', 'content': text};
  }

  static bool _has(String c, List<String> words) => words.any(c.contains);

  static const _timeUnit = r'(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)?';
  static final _time = RegExp(r'(?<![a-z0-9.:])(\d+:\d{1,2}(?::\d{1,2})?(?:\.\d+)?|\d+(?:\.\d+)?)\s*' + _timeUnit + r'(?![a-z0-9:%×])');
  static final _firstLast = RegExp(r'\b(first|opening|last|final)\s+(\d+(?:\.\d+)?)?\s*' + _timeUnit + r'(?![a-z0-9])');
  static final _ratio = RegExp(r'(?<![\d:.])(1:1|9:16|16:9|4:5|4:3|21:9)(?![\d:])');
  static final _speedX = RegExp(r'(\d+(?:\.\d+)?)\s*(x|×|times)(?![a-z])');
  static final _percent = RegExp(r'(\d+(?:\.\d+)?)\s*(%|percent)');
  static final _height = RegExp(r'\b(2160|1440|1080|720|480|360)\s*p\b');
  static final _fps = RegExp(r'\b(\d{2})\s*(fps|frames? per second)\b');

  static double? _seconds(RegExpMatch m) {
    final raw = m.group(1)!;
    final unit = m.group(2) ?? '';
    double v;
    if (raw.contains(':')) {
      v = 0;
      for (final p in raw.split(':')) {
        v = v * 60 + double.parse(p);
      }
    } else {
      v = double.parse(raw);
    }
    if (unit.startsWith('h')) return v * 3600;
    if (unit.startsWith('m')) return v * 60;
    return v;
  }

  static List<double> _times(String c) => [for (final m in _time.allMatches(c)) ?_seconds(m)];

  static double _r(double v) => (v * 1000).roundToDouble() / 1000;

  /// Maps plain language to (tool, args) pairs. Clauses split on "and",
  /// "then", commas, semicolons and sentence ends.
  static List<PlannedCall> plan(String input, [PlanContext ctx = const PlanContext()]) {
    var all = input.toLowerCase().replaceAll('’', "'");
    all = all.replaceAll(RegExp(r'slow[\s-]*mo(tion)?'), 'slowmotion');
    all = all.replaceAllMapped(RegExp(r'between\s+(\S+)\s+and\s+'), (m) => 'between ${m[1]} to ');
    all = all.replaceAll('black and white', 'monochrome');
    final clauses = all.split(RegExp(r'\band then\b|\bthen\b|\band\b|,|;|\.(?=\s|$)|\bplus\b|\balso\b')).map((c) => c.trim()).where((c) => c.isNotEmpty);
    final plan = <PlannedCall>[];
    for (final c in clauses) {
      final call = _clause(c, ctx);
      if (call != null) plan.add(call);
    }
    return plan;
  }

  static PlannedCall? _clause(String c, PlanContext ctx) {
    final dur = ctx.duration;
    if (_has(c, ['reset', 'undo all', 'undo everything', 'start over', 'remove all edits', 'clear all edits', 'clear edits', 'revert'])) {
      return ('reset_edits', {});
    }
    if (_has(c, ['gif'])) {
      final fps = _fps.firstMatch(c) ?? RegExp(r'(\d{1,2})\s*frames').firstMatch(c);
      final w = RegExp(r'(\d{3,4})\s*(px|pixels|wide)|width\s*(\d{3,4})').firstMatch(c);
      return (
        'export_gif',
        {if (fps != null) 'fps': int.parse(fps.group(1)!).clamp(5, 30), if (w != null) 'width': int.parse(w.group(1) ?? w.group(3)!).clamp(160, 1280)},
      );
    }
    if (_has(c, ['snapshot', 'screenshot', 'still', 'grab a frame', 'capture a frame', 'save a frame', 'save this frame', 'frame at', 'picture of'])) {
      final t = _times(c);
      return ('snapshot', {if (t.isNotEmpty) 'time_s': _r(t.first)});
    }
    final audioFormat = _audioFormat(c);
    final isExport = _has(c, ['export', 'save as', 'save it', 'convert', 'render', 'compress', 'as mp4', 'as mkv', 'as mov', 'as webm', 'as avi']);
    if (_has(c, ['extract audio', 'extract the audio', 'audio only', 'save the audio', 'save audio', 'rip the audio', 'rip audio']) ||
        (isExport && audioFormat != null && _videoFormat(c) == null)) {
      final formats = ctx.audioFormats;
      final f = audioFormat ?? (formats.contains('mp3') ? 'mp3' : formats.first);
      return ('extract_audio', {'format': f});
    }
    if (isExport) {
      final formats = ctx.videoFormats;
      final f = _videoFormat(c) ?? (formats.contains('mp4') ? 'mp4' : formats.first);
      final q = _has(c, ['original quality', 'no re-encode', 'without re-encod', 'stream copy'])
          ? 'original'
          : _has(c, ['smallest', 'small', 'tiny', 'low quality'])
          ? 'small'
          : _has(c, ['balanced', 'medium'])
          ? 'balanced'
          : _has(c, ['high quality', 'high'])
          ? 'high'
          : 'lossless';
      return ('export_video', {'format': f, if (ctx.qualities.contains(q)) 'quality': q});
    }
    final pct = _percent.firstMatch(c);
    if (_has(c, ['volume', 'louder', 'quieter', 'softer']) || RegExp(r'\bturn( it)? (up|down)\b').hasMatch(c)) {
      if (pct != null) return ('set_volume', {'percent': double.parse(pct.group(1)!).clamp(0, 300)});
      final up = _has(c, ['louder', 'up', 'increase', 'boost', 'raise']);
      final big = _has(c, ['much', 'a lot', 'very', 'way ', 'double']);
      return ('set_volume', {'percent': up ? (big ? 200 : 150) : (big ? 25 : 50)});
    }
    if (_has(c, ['unmute', 'keep the audio', 'restore the audio', 'restore audio', 'bring back the audio'])) return ('mute', {'muted': false});
    if (_has(c, [
      'mute',
      'remove audio',
      'remove the audio',
      'remove sound',
      'remove the sound',
      'no audio',
      'no sound',
      'without audio',
      'without sound',
      'silent',
      'silence',
    ])) {
      return ('mute', {'muted': true});
    }
    final speed = _speed(c);
    if (speed != null) return ('set_speed', {'speed': speed});
    if (_has(c, ['flip', 'mirror'])) {
      final vertical = _has(c, ['vertical', 'upside']);
      return ('flip', {'direction': vertical ? 'vertical' : 'horizontal'});
    }
    if (RegExp(r'\b(rotate|turn)\b').hasMatch(c) || c.contains('upside down')) {
      final deg = _has(c, ['left', 'counter', 'anti']) ? 270 : (_has(c, ['180', 'upside']) ? 180 : 90);
      return ('rotate', {'degrees': deg});
    }
    final aspect = _aspect(c);
    if (aspect != null) return ('crop_aspect', {'aspect': aspect});
    final h =
        _height.firstMatch(c)?.group(1) ??
        (RegExp(r'\b(4k|uhd)\b').hasMatch(c)
            ? '2160'
            : RegExp(r'\b(2k|qhd)\b').hasMatch(c)
            ? '1440'
            : RegExp(r'\b(full hd|fhd)\b').hasMatch(c)
            ? '1080'
            : RegExp(r'\bhd\b').hasMatch(c)
            ? '720'
            : _has(c, ['original resolution', 'original size', 'full resolution'])
            ? 'original'
            : null);
    if (h != null) return ('set_resolution', {'height': h});
    final fps = _fps.firstMatch(c)?.group(1) ?? (_has(c, ['original frame rate', 'original fps']) ? 'original' : null);
    if (fps != null) return ('set_frame_rate', {'fps': fps});
    if (_has(c, ['interlac'])) {
      final off = _has(c, ["don't", 'do not', 'no ', 'turn off', 'disable', 'stop']);
      return ('deinterlace', {'enabled': !off});
    }
    if (_has(c, [
      'remove the trim',
      'clear trim',
      'clear the trim',
      'undo trim',
      'undo the trim',
      'whole clip',
      'full length',
      'entire clip',
      'full clip',
      'untrim',
    ])) {
      return ('clear_trim', {});
    }
    if (RegExp(r'\b(go|jump|seek|skip|move)( the playhead| playhead)? to\b').hasMatch(c)) {
      final t = _times(c);
      if (t.isNotEmpty) return ('seek', {'time_s': _r(t.first)});
    }
    return _trim(c, ctx, dur);
  }

  static PlannedCall? _trim(String c, PlanContext ctx, double? dur) {
    PlannedCall range(double s, double e) {
      final end = dur != null && e > dur ? dur : e;
      return ('trim', {'start_s': _r(s < 0 ? 0 : s), 'end_s': _r(end)});
    }

    final remove =
        _has(c, ['remove', 'delete', 'drop', 'skip', 'chop', 'cut off', 'cut out', 'trim off', 'get rid of', 'cut the', 'trim the']) &&
        !_has(c, ['to the first', 'to the last', 'keep', 'only']);
    final fl = _firstLast.firstMatch(c);
    if (fl != null && (fl.group(2) != null || (fl.group(3) ?? '').startsWith('m'))) {
      final n = (fl.group(2) == null ? 1.0 : double.parse(fl.group(2)!)) * ((fl.group(3) ?? '').startsWith('m') ? 60 : 1);
      final first = fl.group(1) == 'first' || fl.group(1) == 'opening';
      if (first) {
        if (!remove) return range(0, n);
        return dur == null ? null : range(n, dur);
      }
      if (dur == null) return null;
      return remove ? range(0, dur - n) : range(dur - n, dur);
    }
    final t = _times(c);
    final trimWord = _has(c, ['trim', 'cut', 'clip', 'keep', 'from', 'between', 'only', 'range']);
    if (t.length >= 2 && trimWord) {
      final (a, b) = (t[0], t[1]);
      if (!remove) return range(a, b);
      if (a <= 0.05 && dur != null) return range(b, dur);
      if (dur != null && b >= dur - 0.05) return range(0, a);
      return null;
    }
    if (t.length == 1 && RegExp(r'\b(start|begin)s?( it)?( at| from)\b').hasMatch(c)) {
      final end = ctx.trimEnd ?? dur;
      return end == null ? null : range(t.first, end);
    }
    if (t.length == 1 && RegExp(r'\b(end|stop|finish)s?( it)?( at)\b|\buntil\b').hasMatch(c)) return range(ctx.trimStart ?? 0, t.first);
    return null;
  }

  static double? _speed(String c) {
    if (_has(c, ['slowmotion', 'half speed', 'slow down', 'slow it down', 'slower'])) {
      final m = _speedX.firstMatch(c);
      if (m != null && _has(c, ['slower'])) return (1 / double.parse(m.group(1)!)).clamp(0.25, 4);
      return 0.5;
    }
    if (_has(c, ['quarter speed'])) return 0.25;
    if (_has(c, ['normal speed', 'real time', 'realtime', 'original speed'])) return 1;
    final m = _speedX.firstMatch(c);
    if (m != null && (_has(c, ['speed', 'fast', 'quick', 'times']) || RegExp(r'^\d+(\.\d+)?\s*(x|×)$').hasMatch(c))) {
      return double.parse(m.group(1)!).clamp(0.25, 4);
    }
    final explicit = RegExp(r'speed\s*(?:to|of|at)?\s*(\d+(?:\.\d+)?)').firstMatch(c);
    if (explicit != null) return double.parse(explicit.group(1)!).clamp(0.25, 4);
    if (_has(c, ['speed up', 'speed it up', 'double speed', 'twice as fast', 'faster', 'fast forward', 'timelapse', 'time-lapse'])) return 2;
    return null;
  }

  static String? _aspect(String c) {
    final r = _ratio.firstMatch(c);
    if (r != null) return r.group(1);
    if (_has(c, ['remove the crop', 'remove crop', 'no crop', 'uncrop', 'clear crop', 'clear the crop', 'undo crop', 'undo the crop'])) return 'none';
    if (_has(c, ['vertical', 'portrait', 'reel', 'tiktok', 'shorts', 'story', 'stories'])) return '9:16';
    if (_has(c, ['square'])) return '1:1';
    if (_has(c, ['instagram'])) return '4:5';
    if (_has(c, ['ultrawide', 'ultra wide', 'cinemascope', 'cinematic'])) return '21:9';
    if (_has(c, ['landscape', 'widescreen', 'youtube'])) return '16:9';
    return null;
  }

  static String? _videoFormat(String c) => RegExp(r'\b(mp4|mkv|mov|webm|avi)\b').firstMatch(c)?.group(1);

  static String? _audioFormat(String c) {
    final m = RegExp(r'\b(mp3|m4a|aac|wav|flac|opus)\b').firstMatch(c)?.group(1);
    return m == 'aac' ? 'm4a' : m;
  }
}
