import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/models/edit_spec.dart';

import 'ai_fakes.dart';

void main() {
  final reg = AiToolRegistry.forState(clip());
  String? err(String tool, Map<String, Object?>? args, [AiToolRegistry? r]) => (r ?? reg).validate(tool, args).$2;
  AiValidCall ok(String tool, Map<String, Object?>? args, [AiToolRegistry? r]) {
    final (call, e) = (r ?? reg).validate(tool, args);
    expect(e, isNull, reason: '$tool $args');
    return call!;
  }

  group('catalog', () {
    test('FFmpeg engine offers every tool with strict object schemas', () {
      expect(reg.tools.map((t) => t.name).toSet(), aiAllToolNames);
      for (final t in reg.openAiTools()) {
        final params = (t['function'] as Map)['parameters'] as Map;
        expect(params['type'], 'object');
        expect(params['additionalProperties'], false);
      }
      final rotate = reg['rotate']!.toOpenAi();
      final deg = (((rotate['function'] as Map)['parameters'] as Map)['properties'] as Map)['degrees'] as Map;
      expect(deg['type'], 'integer');
      expect(deg['enum'], [90, 180, 270]);
      final gif = reg['export_gif']!.toOpenAi();
      final gp = ((gif['function'] as Map)['parameters'] as Map);
      expect(gp['required'], isEmpty);
      expect((gp['properties'] as Map)['fps'], containsPair('minimum', 5));
      final trim = (reg['trim']!.toOpenAi()['function'] as Map)['parameters'] as Map;
      expect(trim['required'], ['start_s', 'end_s']);
      expect((trim['properties'] as Map)['start_s'], containsPair('type', 'number'));
      expect(reg['nope'], isNull);
      expect(reg['trim']!.mutates, isTrue);
      expect(reg['seek']!.mutates, isFalse);
      expect(reg['export_video']!.mutates, isFalse);
    });

    test('Android caps drop deinterlace and limit format enums', () {
      final r = AiToolRegistry.forState(clip(caps: androidCaps));
      expect(r['deinterlace'], isNull);
      expect(r['export_video']!.params.first.choices, ['mp4']);
      expect(r['extract_audio']!.params.single.choices, ['m4a']);
      expect(err('deinterlace', {'enabled': true}, r), "'deinterlace' is not available with this engine.");
      expect(err('export_video', {'format': 'mkv'}, r), startsWith('format: must be one of mp4'));
      expect(err('teleport', {}), "unknown tool 'teleport'");
    });
  });

  group('validation', () {
    test('trim: ok, aliases, clock strings, cross-field rules', () {
      expect(ok('trim', {'start_s': 5, 'end_s': 20}).num('end_s'), 20.0);
      expect(ok('trim', {'start': '0:05', 'end': '0:52.5'}).num('end_s'), 52.5);
      expect(ok('trim', {'from': '5s', 'to': '10 seconds'}).num('start_s'), 5.0);
      expect(err('trim', {'start_s': 5}), "missing parameter 'end_s'");
      expect(err('trim', {'start_s': 20, 'end_s': 5}), 'end_s must be after start_s.');
      expect(err('trim', {'start_s': -1, 'end_s': 5}), 'start_s: must be at least 0');
      expect(err('trim', {'start_s': 0, 'end_s': 61}), contains('past the end'));
      expect(err('trim', {'start_s': 70, 'end_s': 80}), contains('start_s 1:10 is past the end'));
      expect(err('trim', {'start_s': 1, 'end_s': 1.05}), contains('too short'));
      expect(err('trim', {'start_s': 'abc', 'end_s': 5}), 'start_s: must be a number');
      expect(err('trim', {'start_s': '1:x', 'end_s': 5}), 'start_s: must be a number');
      expect(err('trim', {'start_s': 0, 'end_s': 5, 'speed': 2}), "unknown parameter 'speed' for trim");
      expect(err('trim', {'start_s': 0, 'start': 1, 'end_s': 5}), "parameter 'start_s' given twice");
      ok('trim', {'start_s': 0, 'end_s': 60.04}); // within tolerance
    });

    test('numbers accept "2x", "30%", commas; reject out of range', () {
      expect(ok('set_speed', {'speed': '2x'}).num('speed'), 2.0);
      expect(ok('set_speed', {'speed': '0,5'}).num('speed'), 0.5);
      expect(err('set_speed', {'speed': 5}), 'speed: must be at most 4');
      expect(err('set_speed', {'speed': true}), 'speed: must be a number');
      expect(ok('set_volume', {'percent': '30%'}).num('percent'), 30.0);
      expect(ok('set_volume', {'volume': 150}).num('percent'), 150.0);
      expect(err('set_volume', {'percent': 400}), 'percent: must be at most 300');
      expect(err('set_volume', {'percent': 'NaN'}), 'percent: must be a number');
    });

    test('integers, booleans, nulls', () {
      expect(ok('export_gif', {'fps': 12.0, 'width': null}).integer('fps'), 12);
      expect(err('export_gif', {'fps': 12.5}), 'fps: must be a whole number');
      expect(err('export_gif', {'width': 100}), 'width: must be at least 160');
      expect(ok('mute', {'muted': 'yes'}).flag('muted'), isTrue);
      expect(ok('mute', {'mute': 0}).flag('muted'), isFalse);
      expect(ok('deinterlace', {'enabled': 'off'}).flag('enabled'), isFalse);
      expect(err('mute', {'muted': 'maybe'}), 'muted: must be true or false');
      expect(err('mute', null), "missing parameter 'muted'");
    });

    test('choices: numbers, negatives, suffixes, aliases', () {
      expect(ok('rotate', {'degrees': 90}).choice('degrees'), '90');
      expect(ok('rotate', {'degrees': -90}).choice('degrees'), '270');
      expect(ok('rotate', {'degrees': '180'}).choice('degrees'), '180');
      expect(err('rotate', {'degrees': 45}), startsWith('degrees: must be one of'));
      expect(ok('flip', {'direction': 'Vertical'}).choice('direction'), 'vertical');
      expect(ok('crop_aspect', {'ratio': '16/9'}).choice('aspect'), '16:9');
      expect(ok('crop_aspect', {'aspect': '9x16'}).choice('aspect'), '9:16');
      expect(ok('set_resolution', {'height': '720p'}).choice('height'), '720');
      expect(ok('set_resolution', {'height': '4K'}, AiToolRegistry.forState(clip(width: 3840, height: 2160))).choice('height'), '2160');
      expect(err('set_resolution', {'height': '2160'}), contains('Upscaling is not supported'));
      expect(ok('set_frame_rate', {'frame_rate': 30}).choice('fps'), '30');
      expect(ok('set_frame_rate', {'fps': '60 fps'}).choice('fps'), '60');
      expect(ok('export_video', {'container': 'MKV', 'quality': 'small'}).choice('format'), 'mkv');
      expect(ok('extract_audio', {'format': 'flac'}).choice('format'), 'flac');
    });

    test('cross-field: no clip, no audio, unknown size, stream copy with edits, times past end', () {
      final none = AiToolRegistry.forState(AiClipState.none(androidCaps));
      expect(err('clear_trim', {}, none), 'No clip is open in the editor.');
      expect(none.state.describe(), {'open': false});
      final silent = AiToolRegistry.forState(clip(hasAudio: false));
      expect(err('set_volume', {'percent': 50}, silent), 'The clip has no audio track.');
      expect(err('extract_audio', {'format': 'mp3'}, silent), 'The clip has no audio track.');
      final sizeless = AiToolRegistry.forState(clip(width: 0, height: 0));
      expect(err('crop_aspect', {'aspect': '1:1'}, sizeless), contains('size is unknown'));
      ok('crop_aspect', {'aspect': 'none'}, sizeless);
      final edited = AiToolRegistry.forState(clip(edit: const EditSpec(speed: 2)));
      expect(err('export_video', {'format': 'mp4', 'quality': 'original'}, edited), contains('cannot apply'));
      ok('export_video', {'format': 'mp4', 'quality': 'original'});
      expect(err('seek', {'time_s': 99}), contains('past the end'));
      expect(err('snapshot', {'time_s': 99}), contains('past the end'));
      ok('snapshot', {});
    });
  });

  group('executor', () {
    Future<AiToolResult> run(FakeHost host, String tool, Map<String, Object?> args) {
      final (call, e) = AiToolRegistry.forState(host.state).validate(tool, args);
      expect(e, isNull, reason: e);
      return AiToolExecutor.run(host, call!);
    }

    test('edit tools update the EditSpec', () async {
      final host = FakeHost();
      expect((await run(host, 'trim', {'start_s': 5, 'end_s': 20})).message, 'kept 0:05–0:20 (15 s)');
      expect(host.state.edit.trim, const TrimRange(Duration(seconds: 5), Duration(seconds: 20)));
      await run(host, 'trim', {'start_s': 1.5, 'end_s': 60.03});
      expect(host.state.edit.trim!.end, const Duration(seconds: 60));
      expect((await run(host, 'clear_trim', {})).message, contains('whole clip'));
      expect(host.state.edit.trim, isNull);
      expect((await run(host, 'set_speed', {'speed': 2})).message, 'speed 2×');
      expect((await run(host, 'set_speed', {'speed': 0.5})).message, 'speed 0.5×');
      await run(host, 'rotate', {'degrees': 270});
      expect((await run(host, 'rotate', {'degrees': 180})).message, 'rotated to 90°');
      expect((await run(host, 'flip', {'direction': 'horizontal'})).message, 'horizontal flip on');
      expect((await run(host, 'flip', {'direction': 'vertical'})).message, 'vertical flip on');
      expect((await run(host, 'flip', {'direction': 'vertical'})).message, 'vertical flip off');
      expect(host.state.edit.flipH, isTrue);
      // Rotation 90: a 9:16 final picture is a 16:9 crop in source space.
      final crop = await run(host, 'crop_aspect', {'aspect': '9:16'});
      expect(crop.message, 'cropped to 9:16 (1920×1080)');
      await run(host, 'rotate', {'degrees': 270}); // back to 0
      expect((await run(host, 'crop_aspect', {'aspect': '1:1'})).message, 'cropped to 1:1 (1080×1080)');
      expect((await run(host, 'set_resolution', {'height': 720})).message, '720p');
      expect(host.state.edit.scaleHeight, 720);
      expect((await run(host, 'set_resolution', {'height': 1080})).message, contains('original size kept'));
      expect((await run(host, 'set_resolution', {'height': 'original'})).message, 'original size');
      expect((await run(host, 'crop_aspect', {'aspect': 'none'})).message, 'crop removed');
      expect((await run(host, 'set_frame_rate', {'fps': 30})).message, '30 fps');
      expect(host.state.edit.fps, 30);
      expect((await run(host, 'set_frame_rate', {'fps': 'original'})).message, 'original frame rate');
      expect(host.state.edit.fps, isNull);
      await run(host, 'mute', {'muted': true});
      expect((await run(host, 'set_volume', {'percent': 150})).message, 'volume 150%');
      expect(host.state.edit.mute, isFalse);
      expect(host.state.edit.volume, 1.5);
      expect((await run(host, 'mute', {'muted': true})).message, 'audio removed');
      expect((await run(host, 'mute', {'muted': false})).message, 'audio kept');
      expect((await run(host, 'deinterlace', {'enabled': true})).message, 'deinterlace on');
      expect((await run(host, 'deinterlace', {'enabled': false})).message, 'deinterlace off');
      expect((await run(host, 'reset_edits', {})).message, 'all edits cleared');
      expect(host.state.edit.isIdentity, isTrue);
      expect((await run(host, 'seek', {'time_s': '0:12'})).message, 'playhead at 0:12');
      expect(host.state.playhead, const Duration(seconds: 12));
    });

    test('mute on a silent clip is ok with a note', () async {
      final host = FakeHost(clip(hasAudio: false));
      expect((await run(host, 'mute', {'muted': true})).message, contains('no audio track'));
    });

    test('export tools call the host and scrub names and paths', () async {
      final host = FakeHost();
      expect((await run(host, 'export_video', {'format': 'mkv'})).message, 'added to the queue as job 1');
      expect(host.exports.last, 'video:mkv:visuallyLossless');
      await run(host, 'export_gif', {'fps': 10});
      expect(host.exports.last, 'gif:10:null');
      host.seek(const Duration(seconds: 3));
      await run(host, 'snapshot', {});
      expect(host.exports.last, 'snapshot:3000');
      await run(host, 'snapshot', {'time_s': 1.5});
      expect(host.exports.last, 'snapshot:1500');
      await run(host, 'extract_audio', {'format': 'mp3'});
      expect(host.exports.last, 'audio:mp3');
      host.exportResult = 'queued Holiday Trip 2026_edit.mp4';
      expect((await run(host, 'export_video', {'format': 'mp4'})).message, 'queued the current clip_edit.mp4');
      host.exportResult = r'saved to C:\Users\me\Videos\x.mp4';
      expect((await run(host, 'export_video', {'format': 'mp4'})).message, 'done');
      host.exportResult = 'x' * 400;
      expect((await run(host, 'export_video', {'format': 'mp4'})).message.length, 301);
    });

    test('host exceptions and invalid resulting specs become failures', () async {
      final host = FakeHost();
      host.throwOnExport = StateError('The queue is full.');
      var r = await run(host, 'export_video', {'format': 'mp4'});
      expect(r.ok, isFalse);
      expect(r.message, 'The queue is full.');
      host.throwOnExport = ArgumentError('bad');
      expect((await run(host, 'export_gif', {})).message, 'bad');
      host.throwOnExport = Exception('disk full');
      expect((await run(host, 'extract_audio', {'format': 'mp3'})).message, 'disk full');
      host.throwOnExport = const FormatException('');
      expect((await run(host, 'snapshot', {})).message, isNotEmpty);
      host.throwOnExport = StateError(' ');
      expect((await run(host, 'snapshot', {})).message, 'the editor could not do that');
      // A crop that no longer fits is caught by EditSpec.validate before export.
      host.throwOnExport = null;
      host.state = clip(edit: const EditSpec(crop: CropRect(x: 0, y: 0, width: 4000, height: 4000)));
      r = await run(host, 'export_video', {'format': 'mp4'});
      expect(r.ok, isFalse);
      expect(r.message, 'Crop area is outside the video frame.');
      expect(r.toJson(), {'ok': false, 'message': 'Crop area is outside the video frame.'});
    });

    test('helpers', () {
      expect(formatSeconds(5), '0:05');
      expect(formatSeconds(62.5), '1:02.5');
      expect(formatSeconds(3603.25), '1:00:03.25');
      expect(sameEdit(EditSpec.empty, const EditSpec()), isTrue);
      expect(sameEdit(EditSpec.empty, const EditSpec(mute: true)), isFalse);
      final s = clip(edit: const EditSpec(rotation: 90, crop: CropRect(x: 0, y: 0, width: 800, height: 600)));
      expect(s.preScaleSize, (600, 800));
      final d = s.describe();
      expect((d['clip'] as Map)['duration_s'], 60.0);
      expect((d['edit'] as Map)['crop'], isNotNull);
      expect(d.toString(), isNot(contains('Holiday')));
    });
  });
}
