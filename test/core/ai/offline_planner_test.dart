import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/ai.dart';

import 'ai_fakes.dart';

void main() {
  const ctx = PlanContext(
    duration: 60,
    videoFormats: ['mp4', 'mkv', 'mov', 'webm', 'avi'],
    audioFormats: ['mp3', 'm4a', 'wav', 'flac', 'opus', 'copy'],
    qualities: ['original', 'lossless', 'high', 'balanced', 'small'],
  );
  final registry = AiToolRegistry.forState(clip());

  // phrase → expected (tool, args) list
  final table = <String, List<(String, Map<String, Object?>)>>{
    'trim from 0:05 to 0:20': [
      ('trim', {'start_s': 5.0, 'end_s': 20.0}),
    ],
    'cut from 5 to 12.5 seconds': [
      ('trim', {'start_s': 5.0, 'end_s': 12.5}),
    ],
    'keep between 10 and 20 s': [
      ('trim', {'start_s': 10.0, 'end_s': 20.0}),
    ],
    'first 10 seconds': [
      ('trim', {'start_s': 0.0, 'end_s': 10.0}),
    ],
    'Trim to the first 15 seconds': [
      ('trim', {'start_s': 0.0, 'end_s': 15.0}),
    ],
    'keep the first minute': [
      ('trim', {'start_s': 0.0, 'end_s': 60.0}),
    ],
    'last 15 s': [
      ('trim', {'start_s': 45.0, 'end_s': 60.0}),
    ],
    'remove the first 3 seconds': [
      ('trim', {'start_s': 3.0, 'end_s': 60.0}),
    ],
    'cut off the last 5 seconds': [
      ('trim', {'start_s': 0.0, 'end_s': 55.0}),
    ],
    'remove from 0:00 to 0:10': [
      ('trim', {'start_s': 10.0, 'end_s': 60.0}),
    ],
    'delete from 0:50 to 1:00': [
      ('trim', {'start_s': 0.0, 'end_s': 50.0}),
    ],
    'start at 0:30': [
      ('trim', {'start_s': 30.0, 'end_s': 60.0}),
    ],
    'end at 0:40': [
      ('trim', {'start_s': 0.0, 'end_s': 40.0}),
    ],
    'use the whole clip': [('clear_trim', {})],
    'speed up 2x': [
      ('set_speed', {'speed': 2.0}),
    ],
    '2x faster': [
      ('set_speed', {'speed': 2.0}),
    ],
    'make it 3 times faster': [
      ('set_speed', {'speed': 3.0}),
    ],
    'speed up': [
      ('set_speed', {'speed': 2}),
    ],
    'slow motion': [
      ('set_speed', {'speed': 0.5}),
    ],
    'half speed': [
      ('set_speed', {'speed': 0.5}),
    ],
    '4x slower': [
      ('set_speed', {'speed': 0.25}),
    ],
    'quarter speed': [
      ('set_speed', {'speed': 0.25}),
    ],
    'normal speed': [
      ('set_speed', {'speed': 1}),
    ],
    'set speed to 1.5': [
      ('set_speed', {'speed': 1.5}),
    ],
    'rotate left': [
      ('rotate', {'degrees': 270}),
    ],
    'rotate right': [
      ('rotate', {'degrees': 90}),
    ],
    'turn it upside down': [
      ('rotate', {'degrees': 180}),
    ],
    'flip horizontally': [
      ('flip', {'direction': 'horizontal'}),
    ],
    'mirror it': [
      ('flip', {'direction': 'horizontal'}),
    ],
    'flip vertically': [
      ('flip', {'direction': 'vertical'}),
    ],
    'mute': [
      ('mute', {'muted': true}),
    ],
    'remove audio': [
      ('mute', {'muted': true}),
    ],
    'unmute': [
      ('mute', {'muted': false}),
    ],
    'louder': [
      ('set_volume', {'percent': 150}),
    ],
    'much louder': [
      ('set_volume', {'percent': 200}),
    ],
    'quieter': [
      ('set_volume', {'percent': 50}),
    ],
    'volume 150%': [
      ('set_volume', {'percent': 150.0}),
    ],
    'square': [
      ('crop_aspect', {'aspect': '1:1'}),
    ],
    'make it vertical for reels': [
      ('crop_aspect', {'aspect': '9:16'}),
    ],
    'for tiktok': [
      ('crop_aspect', {'aspect': '9:16'}),
    ],
    'youtube shorts': [
      ('crop_aspect', {'aspect': '9:16'}),
    ],
    'crop to 16:9': [
      ('crop_aspect', {'aspect': '16:9'}),
    ],
    '9:16': [
      ('crop_aspect', {'aspect': '9:16'}),
    ],
    'instagram post': [
      ('crop_aspect', {'aspect': '4:5'}),
    ],
    'ultrawide': [
      ('crop_aspect', {'aspect': '21:9'}),
    ],
    'landscape': [
      ('crop_aspect', {'aspect': '16:9'}),
    ],
    'remove the crop': [
      ('crop_aspect', {'aspect': 'none'}),
    ],
    '720p': [
      ('set_resolution', {'height': '720'}),
    ],
    'full hd': [
      ('set_resolution', {'height': '1080'}),
    ],
    'hd': [
      ('set_resolution', {'height': '720'}),
    ],
    'original resolution': [
      ('set_resolution', {'height': 'original'}),
    ],
    '30 fps': [
      ('set_frame_rate', {'fps': '30'}),
    ],
    'original frame rate': [
      ('set_frame_rate', {'fps': 'original'}),
    ],
    'deinterlace': [
      ('deinterlace', {'enabled': true}),
    ],
    'disable deinterlacing': [
      ('deinterlace', {'enabled': false}),
    ],
    'reset': [('reset_edits', {})],
    'undo all': [('reset_edits', {})],
    'export as mp4': [
      ('export_video', {'format': 'mp4', 'quality': 'lossless'}),
    ],
    'export as mkv lossless': [
      ('export_video', {'format': 'mkv', 'quality': 'lossless'}),
    ],
    'export as webm small': [
      ('export_video', {'format': 'webm', 'quality': 'small'}),
    ],
    'save as mov in high quality': [
      ('export_video', {'format': 'mov', 'quality': 'high'}),
    ],
    'render balanced': [
      ('export_video', {'format': 'mp4', 'quality': 'balanced'}),
    ],
    'export without re-encoding': [
      ('export_video', {'format': 'mp4', 'quality': 'original'}),
    ],
    'compress': [
      ('export_video', {'format': 'mp4', 'quality': 'lossless'}),
    ],
    'make a gif': [('export_gif', {})],
    'gif at 12 fps 480px wide': [
      ('export_gif', {'fps': 12, 'width': 480}),
    ],
    'snapshot at 0:12': [
      ('snapshot', {'time_s': 12.0}),
    ],
    'take a screenshot': [('snapshot', {})],
    'extract audio as mp3': [
      ('extract_audio', {'format': 'mp3'}),
    ],
    'extract the audio': [
      ('extract_audio', {'format': 'mp3'}),
    ],
    'export as aac': [
      ('extract_audio', {'format': 'm4a'}),
    ],
    'jump to 0:42': [
      ('seek', {'time_s': 42.0}),
    ],
    'Mute and export as MP4': [
      ('mute', {'muted': true}),
      ('export_video', {'format': 'mp4', 'quality': 'lossless'}),
    ],
    'trim to the first 15 seconds, then slow motion. Then make a gif': [
      ('trim', {'start_s': 0.0, 'end_s': 15.0}),
      ('set_speed', {'speed': 0.5}),
      ('export_gif', {}),
    ],
  };

  for (final e in table.entries) {
    test('plans "${e.key}"', () {
      final plan = OfflinePlanner.plan(e.key, ctx);
      expect(
        [
          for (final (t, a) in plan) [t, a],
        ],
        [
          for (final (t, a) in e.value) [t, a],
        ],
      );
      for (final (tool, args) in plan) {
        final (_, err) = registry.validate(tool, args);
        expect(err, isNull, reason: '${e.key}: $tool $args');
      }
    });
  }

  test('without a duration, "last"/"remove first" are not guessed', () {
    expect(OfflinePlanner.plan('last 10 seconds'), isEmpty);
    expect(OfflinePlanner.plan('remove the first 3 seconds'), isEmpty);
    expect(OfflinePlanner.plan('start at 0:10'), isEmpty);
    expect(OfflinePlanner.plan('remove from 0:10 to 0:20', ctx), isEmpty);
    expect(
      [
        for (final (t, a) in OfflinePlanner.plan('first 90 seconds', ctx)) [t, a],
      ],
      [
        [
          'trim',
          {'start_s': 0.0, 'end_s': 60.0},
        ],
      ],
    );
  });

  test('unknown requests get nothing; help text names examples', () {
    expect(OfflinePlanner.plan('write me a poem', ctx), isEmpty);
    expect(OfflinePlanner.helpText, contains('Connect an AI service in Settings for anything else.'));
  });

  group('protocol', () {
    final tools = registry.openAiTools();
    List<JsonMap> convo(String text) => [
      {'role': 'system', 'content': 'x\n${OfflinePlanner.contextMarker}${jsonEncode(clip(seconds: 30).describe())}\nmore'},
      {'role': 'user', 'content': text},
    ];

    test('reads duration and enums from the context and tools', () {
      final c = OfflinePlanner.contextFrom(convo('x'), AiToolRegistry.forState(clip(caps: androidCaps)).openAiTools());
      expect(c.duration, 30);
      expect(c.videoFormats, ['mp4']);
      expect(c.audioFormats, ['m4a']);
      expect(c.qualities, contains('lossless'));
      final none = OfflinePlanner.contextFrom([
        {'role': 'system', 'content': '${OfflinePlanner.contextMarker}{broken'},
      ], const []);
      expect(none.duration, isNull);
      expect(none.videoFormats, ['mp4']);
    });

    test('Android defaults: audio export picks m4a', () async {
      final r = await OfflinePlanner().complete(convo('extract audio'), AiToolRegistry.forState(clip(caps: androidCaps)).openAiTools(), 'x');
      final args = ((r.message['tool_calls'] as List).single as Map)['function'] as Map;
      expect(jsonDecode(args['arguments'] as String), {'format': 'm4a'});
    });

    test('returns tool_calls, then summarises tool results', () async {
      final p = OfflinePlanner();
      expect(p.isNetwork, isFalse);
      expect(p.displayName, isNotEmpty);
      final r1 = await p.complete(convo('last 10 seconds and mute'), tools, AiProviders.offlineModel);
      expect(r1.model, AiProviders.offlineModel);
      final calls = r1.message['tool_calls'] as List;
      expect(calls.map((c) => (c as Map)['id']), ['offline_1', 'offline_2']);
      expect(jsonDecode(((calls.first as Map)['function'] as Map)['arguments'] as String), {'start_s': 20.0, 'end_s': 30.0});

      final ok = await p.complete(
        [
          ...convo('x'),
          {'role': 'tool', 'content': '{"ok":true,"message":"a"}'},
          {'role': 'tool', 'content': '{"ok":true,"message":"b"}'},
        ],
        tools,
        'm',
      );
      expect(ok.message['content'], 'Done: a; b.');
      final mixed = await p.complete(
        [
          {'role': 'tool', 'content': '{"ok":true,"message":"a"}'},
          {'role': 'tool', 'content': '{"ok":false,"message":"bad"}'},
          {'role': 'tool', 'content': 'garbage'},
        ],
        tools,
        'm',
      );
      expect(mixed.message['content'], '1 of 3 steps worked. Problems: bad; unreadable result.');
      final help = await p.complete(const [], tools, 'm');
      expect(help.message['content'], OfflinePlanner.helpText);
      await expectLater(p.complete(convo('mute'), tools, 'm', cancel: CancelToken()..cancel()), throwsA(isA<AiCancelled>()));
    });
  });
}
