/// Runs validated tool calls against the [AiEditorHost]. Edit tools build the
/// next [EditSpec] from the current one, check it with `EditSpec.validate`
/// and apply it; export tools queue jobs with the edit at that moment.
library;

import '../models/edit_spec.dart';
import '../models/options.dart';
import 'editor_host.dart';
import 'privacy_guard.dart';
import 'tools.dart';

abstract final class AiToolExecutor {
  static Duration _dur(double s) => Duration(microseconds: (s * 1e6).round());

  /// Never throws: host exceptions become failed results.
  static Future<AiToolResult> run(AiEditorHost host, AiValidCall call) async {
    try {
      final result = await _run(host, call);
      return AiToolResult.ok(scrub(result, host.state.sourceName));
    } on _Fail catch (f) {
      return AiToolResult.fail(f.message);
    } catch (e) {
      return AiToolResult.fail(scrub(_describe(e), host.state.sourceName));
    }
  }

  static String _describe(Object e) {
    final text = switch (e) {
      StateError(:final message) => message,
      ArgumentError(:final message) => '$message',
      _ => e.toString().replaceFirst(RegExp(r'^(Exception|[A-Za-z]+Exception): '), ''),
    };
    return text.trim().isEmpty ? 'the editor could not do that' : text.trim();
  }

  /// Removes the source name and anything path-like from a result text.
  static String scrub(String text, String? sourceName) {
    var t = text;
    final name = sourceName?.trim() ?? '';
    if (name.isNotEmpty) {
      t = t.replaceAll(name, 'the current clip');
      final dot = name.lastIndexOf('.');
      if (dot > 0) t = t.replaceAll(name.substring(0, dot), 'the current clip');
    }
    if (t.length > 300) t = '${t.substring(0, 300)}…';
    return PrivacyGuard.isClean(t) ? t : 'done';
  }

  static Future<String> _run(AiEditorHost host, AiValidCall c) async {
    final s = host.state;
    final e = s.edit;
    switch (c.tool.name) {
      case 'trim':
        final start = c.num('start_s')!;
        var end = c.num('end_s')!;
        if (s.durationS > 0 && end > s.durationS) end = s.durationS;
        _apply(host, e.copyWith(trim: TrimRange(_dur(start), _dur(end))));
        return 'kept ${formatSeconds(start)}–${formatSeconds(end)} (${_secs(end - start)})';
      case 'clear_trim':
        _apply(host, e.copyWith(clearTrim: true));
        return 'using the whole clip (${_secs(s.durationS)})';
      case 'set_speed':
        final v = c.num('speed')!;
        _apply(host, e.copyWith(speed: v));
        return 'speed ${_x(v)}';
      case 'rotate':
        final r = (e.rotation + int.parse(c.choice('degrees')!)) % 360;
        _apply(host, e.copyWith(rotation: r));
        return 'rotated to $r°';
      case 'flip':
        final h = c.choice('direction') == 'horizontal';
        final next = h ? e.copyWith(flipH: !e.flipH) : e.copyWith(flipV: !e.flipV);
        _apply(host, next);
        final on = h ? next.flipH : next.flipV;
        return '${h ? 'horizontal' : 'vertical'} flip ${on ? 'on' : 'off'}';
      case 'crop_aspect':
        final a = c.choice('aspect')!;
        if (a == 'none') {
          _apply(host, e.copyWith(clearCrop: true));
          return 'crop removed';
        }
        var ratio = aiAspects[a]!;
        // Crop happens before rotation: aim at the aspect of the final picture.
        if (e.rotation % 180 != 0) ratio = 1 / ratio;
        final crop = CropRect.centeredAspect(s.width, s.height, ratio);
        _apply(host, e.copyWith(crop: crop));
        return 'cropped to $a (${crop.width}×${crop.height})';
      case 'set_resolution':
        final h = c.choice('height')!;
        if (h == 'original') {
          _apply(host, e.copyWith(clearScale: true));
          return 'original size';
        }
        final (_, srcH) = s.preScaleSize;
        final v = int.parse(h);
        if (v == srcH) {
          _apply(host, e.copyWith(clearScale: true));
          return 'already ${v}p: original size kept';
        }
        _apply(host, e.copyWith(scaleHeight: v));
        return '${v}p';
      case 'set_frame_rate':
        final f = c.choice('fps')!;
        if (f == 'original') {
          _apply(host, e.copyWith(clearFps: true));
          return 'original frame rate';
        }
        _apply(host, e.copyWith(fps: double.parse(f)));
        return '$f fps';
      case 'set_volume':
        final p = c.num('percent')!;
        _apply(host, e.copyWith(volume: p / 100, mute: p == 0 ? e.mute : false));
        return 'volume ${p.round()}%';
      case 'mute':
        final m = c.flag('muted')!;
        _apply(host, e.copyWith(mute: m));
        if (!s.hasAudio) return 'the clip has no audio track, nothing to change';
        return m ? 'audio removed' : 'audio kept';
      case 'deinterlace':
        final on = c.flag('enabled')!;
        _apply(host, e.copyWith(deinterlace: on));
        return 'deinterlace ${on ? 'on' : 'off'}';
      case 'reset_edits':
        _apply(host, EditSpec.empty);
        return 'all edits cleared';
      case 'seek':
        final t = c.num('time_s')!;
        host.seek(_dur(t));
        return 'playhead at ${formatSeconds(t)}';
      case 'export_video':
        final container = OutputContainer.values.byName(c.choice('format')!);
        final quality = aiQualities[c.choice('quality') ?? 'lossless']!;
        _checkEdit(e, s);
        return await host.exportVideo(container, quality);
      case 'export_gif':
        _checkEdit(e, s);
        return await host.exportGif(fps: c.integer('fps'), width: c.integer('width'));
      case 'snapshot':
        final t = c.num('time_s');
        return await host.snapshot(t == null ? s.playhead : _dur(t));
      case 'extract_audio':
        _checkEdit(e, s);
        return await host.extractAudio(AudioExportFormat.values.byName(c.choice('format')!));
    }
    throw _Fail('unknown tool ${c.tool.name}');
  }

  static void _checkEdit(EditSpec e, AiClipState s) {
    final errors = e.validate(duration: s.duration, srcWidth: s.width, srcHeight: s.height);
    if (errors.isNotEmpty) throw _Fail(errors.first);
  }

  static void _apply(AiEditorHost host, EditSpec next) {
    _checkEdit(next, host.state);
    host.applyEdit(next);
  }

  static String _secs(double s) => '${s.toStringAsFixed(s >= 10 ? 0 : 1)} s';

  static String _x(double v) => '${v == v.roundToDouble() ? v.round() : v}×';
}

class _Fail implements Exception {
  const _Fail(this.message);
  final String message;
}
