import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/models/edit_spec.dart';

import 'ai_fakes.dart';

void main() {
  AssistantService service(FakeHost host, ChatTransport t, {int maxRounds = 6, int maxCalls = 12, int history = 24}) =>
      AssistantService(host: host, transport: () => t, model: () => 'gpt-test', maxRounds: maxRounds, maxToolCallsPerTurn: maxCalls, historyLimit: history);

  List<AiEntryKind> kinds(AssistantService s) => s.entries.map((e) => e.kind).toList();

  test('multi-round turn: tool calls run, results go back, final answer shown', () async {
    final host = FakeHost();
    final t = ScriptedTransport([
      toolCalls([
        ('trim', {'start_s': 0, 'end_s': 15}),
        ('mute', {'muted': true}),
      ]),
      toolCalls([
        ('export_video', {'format': 'mp4'}),
      ]),
      say('Trimmed, muted and queued.'),
    ]);
    final s = service(host, t);
    var notified = 0;
    s.addListener(() => notified++);
    await s.send('  Trim to 15 s, mute and export  ');
    expect(kinds(s), [AiEntryKind.user, AiEntryKind.step, AiEntryKind.step, AiEntryKind.step, AiEntryKind.assistant]);
    expect(s.entries[1].text, 'Trim: kept 0:00–0:15 (15 s)');
    expect(s.entries[1].tool, 'trim');
    expect(s.entries[3].text, 'Export video: added to the queue as job 1');
    expect(s.entries.last.text, 'Trimmed, muted and queued.');
    expect(host.exports, ['video:mp4:visuallyLossless']);
    expect(t.requests, hasLength(3));
    expect(t.models, everyElement('gpt-test'));
    expect(s.activeModel, 'gpt-test');
    // Round 2 carries the tool exchange.
    final round2 = t.requests[1];
    expect(round2.first['role'], 'system');
    expect(round2.map((m) => m['role']), ['system', 'user', 'assistant', 'tool', 'tool']);
    expect(jsonDecode(round2.last['content'] as String), {'ok': true, 'message': 'audio removed'});
    expect(s.sentPayloadLog, hasLength(3));
    expect(s.lastSentPayload, s.sentPayloadLog.last);
    expect(s.running, isFalse);
    expect(s.hasPendingReview, isTrue);
    expect(notified, greaterThan(4));
  });

  test('payload never contains the file name or a path; context is metadata only', () async {
    final host = FakeHost()..exportResult = 'queued Holiday Trip 2026_edit.mp4';
    final t = ScriptedTransport([
      toolCalls([
        ('export_video', {'format': 'mp4'}),
      ]),
      say('ok'),
    ]);
    final s = service(host, t);
    await s.send('export it');
    final all = s.sentPayloadLog.join('\n');
    expect(all, isNot(contains('Holiday')));
    for (final p in s.sentPayloadLog) {
      PrivacyGuard.assertTextOnly(jsonDecode(p));
    }
    final ctx = s.buildContext();
    expect(ctx, contains(OfflinePlanner.contextMarker));
    expect(ctx, contains('"duration_s":60.0'));
    expect(ctx, isNot(contains('Holiday')));
  });

  test('invalid calls fail safely and nothing runs', () async {
    final host = FakeHost();
    final t = ScriptedTransport([
      {
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          {
            'id': 'a',
            'function': {'name': 'set_speed', 'arguments': '{"speed": 10}'},
          },
          {
            'id': 'b',
            'function': {'name': 'format_disk', 'arguments': '{}'},
          },
          {
            'id': 'c',
            'function': {'name': 'trim', 'arguments': '{oops'},
          },
        ],
      },
      say('Sorry.'),
    ]);
    final s = service(host, t);
    await s.send('do weird things');
    final steps = s.entries.where((e) => e.kind == AiEntryKind.step).toList();
    expect(steps.map((e) => e.ok), [false, false, false]);
    expect(steps[0].text, 'Speed failed: invalid call: speed: must be at most 4');
    expect(steps[1].text, "Format disk failed: invalid call: unknown tool 'format_disk'");
    expect(steps[2].text, contains('not valid JSON'));
    expect(host.applied, isEmpty);
    expect(s.hasPendingReview, isFalse);
  });

  test('limits: max tool calls per turn and max rounds', () async {
    final host = FakeHost();
    final many = toolCalls([
      for (var i = 0; i < 5; i++) ('seek', {'time_s': i}),
    ]);
    final s = service(host, ScriptedTransport([many, many, many, many]), maxCalls: 12, maxRounds: 3);
    await s.send('seek around');
    final steps = s.entries.where((e) => e.kind == AiEntryKind.step).toList();
    expect(steps, hasLength(15));
    expect(steps.where((e) => e.ok), hasLength(12));
    expect(steps.last.text, contains('too many tool calls'));
    expect(s.entries.last.text, contains('stopped after several steps'));
  });

  test('cancel during a round stops the turn and keeps history clean', () async {
    final host = FakeHost();
    final gate = Completer<JsonMap>();
    final t = ScriptedTransport([() => gate.future, say('next answer')]);
    final s = service(host, t);
    final turn = s.send('slow request');
    await Future<void>.delayed(Duration.zero);
    expect(s.running, isTrue);
    await s.send('ignored while running');
    s.cancel();
    gate.complete(say('late'));
    await turn;
    expect(s.entries.last.kind, AiEntryKind.info);
    expect(s.entries.last.text, 'Stopped.');
    await s.send('again');
    // The cancelled user message was dropped.
    expect(t.requests.last.where((m) => m['role'] == 'user').map((m) => m['content']), ['again']);
  });

  test('cancel between tool calls marks the rest cancelled', () async {
    late AssistantService s;
    final host = _CancellingHost(() => s.cancel());
    final t = ScriptedTransport([
      toolCalls([
        ('export_video', {'format': 'mp4'}),
        ('mute', {'muted': true}),
      ]),
    ]);
    s = service(host, t);
    await s.send('export then mute');
    final steps = s.entries.where((e) => e.kind == AiEntryKind.step).toList();
    expect(steps.map((e) => e.ok), [true, false]);
    expect(steps[1].text, contains('cancelled'));
    expect(s.entries.last.text, 'Stopped.');
  });

  test('service not set up → on-device assistant, nothing logged as sent', () async {
    final host = FakeHost();
    final t = ScriptedTransport([const AiException('api_key_missing', 'no key')], displayName: 'OpenAI');
    final s = service(host, t);
    await s.send('mute');
    expect(s.entries[1].text, 'OpenAI is not set up yet; using the on-device assistant');
    expect(s.entries[1].tool, 'model');
    expect(s.entries.where((e) => e.kind == AiEntryKind.step && e.tool == 'mute').single.ok, isTrue);
    expect(s.entries.last.text, startsWith('Done: audio removed'));
    expect(s.sentPayloadLog, isEmpty);
    expect(s.activeModel, AiProviders.offlineModel);
    expect(t.requests, hasLength(1));
  });

  test('network error → finishing on the device', () async {
    final host = FakeHost();
    final t = ScriptedTransport([const AiException('network', 'down')]);
    final s = service(host, t);
    await s.send('rotate left');
    expect(s.entries[1].text, 'Online models unavailable (network); finishing on the device');
    expect(host.state.edit.rotation, 270);
  });

  test('non-retryable errors are shown and the user message dropped', () async {
    final host = FakeHost();
    final t = ScriptedTransport([const AiException('invalid_api_key', 'bad'), say('hi')]);
    final s = service(host, t);
    await s.send('first');
    expect(s.entries.last.kind, AiEntryKind.error);
    expect(s.entries.last.text, contains('rejected'));
    expect(s.entries.last.ok, isFalse);
    await s.send('second');
    expect(t.requests.last.where((m) => m['role'] == 'user').map((m) => m['content']), ['second']);
  });

  test('offline transport errors are not retried; unexpected errors are reported', () async {
    final s1 = service(FakeHost(), ScriptedTransport([const AiException('network', 'x')], isNetwork: false));
    await s1.send('x');
    expect(s1.entries.last.kind, AiEntryKind.error);
    final s2 = service(FakeHost(), ScriptedTransport([StateError('boom')]));
    await s2.send('x');
    expect(s2.entries.last.text, contains('Something went wrong'));
  });

  test('privacy: a path in the message is blocked before anything happens', () async {
    final t = ScriptedTransport([]);
    final s = service(FakeHost(), t);
    await s.send(r'trim C:\Users\me\Videos\holiday.mp4');
    expect(s.entries.single.kind, AiEntryKind.error);
    expect(s.entries.single.text, contains('Only plain text'));
    expect(t.requests, isEmpty);
    await s.send('   ');
    expect(s.entries, hasLength(1));
  });

  test('privacy: a payload that fails the guard is never handed to a network transport', () async {
    final host = _LeakyHost();
    final t = ScriptedTransport([]);
    final s = service(host, t);
    await s.send('hello');
    expect(t.requests, isEmpty);
    expect(s.entries.last.text, contains('privacy guard'));
  });

  test('review: reject restores, accept keeps, new send accepts', () async {
    final host = FakeHost();
    final t = ScriptedTransport([
      toolCalls([
        ('set_speed', {'speed': 2}),
      ]),
      say('Faster.'),
      toolCalls([
        ('mute', {'muted': true}),
      ]),
      say('Muted.'),
      toolCalls([
        ('rotate', {'degrees': 90}),
      ]),
      say('Rotated.'),
    ]);
    final s = service(host, t);
    await s.send('faster');
    expect(s.hasPendingReview, isTrue);
    s.rejectReview();
    expect(host.state.edit.speed, 1.0);
    expect(s.hasPendingReview, isFalse);
    expect(s.entries.last.text, 'Changes undone.');
    s.rejectReview(); // no-op

    await s.send('mute');
    expect(s.hasPendingReview, isTrue);
    s.acceptReview();
    expect(s.hasPendingReview, isFalse);
    expect(host.state.edit.mute, isTrue);

    await s.send('rotate');
    expect(s.hasPendingReview, isTrue);
    await s.send('thanks'); // implicitly accepts
    expect(s.hasPendingReview, isFalse);
    expect(host.state.edit.rotation, 90);
    expect(host.state.edit.mute, isTrue);
  });

  test('a turn whose edits cancel out leaves no pending review', () async {
    final host = FakeHost();
    final s = service(
      host,
      ScriptedTransport([
        toolCalls([
          ('flip', {'direction': 'horizontal'}),
          ('flip', {'direction': 'horizontal'}),
        ]),
        say('ok'),
      ]),
    );
    await s.send('flip twice');
    expect(host.applied, hasLength(2));
    expect(s.hasPendingReview, isFalse);
  });

  test('history is trimmed and never starts inside a tool exchange', () async {
    final host = FakeHost();
    final script = <Object>[];
    for (var i = 0; i < 6; i++) {
      script
        ..add(
          toolCalls([
            ('seek', {'time_s': i}),
          ]),
        )
        ..add(say('turn $i'));
    }
    final t = ScriptedTransport(script);
    final s = service(host, t, history: 6);
    for (var i = 0; i < 6; i++) {
      await s.send('turn $i');
    }
    final last = t.requests.last;
    expect(last[1]['role'], 'user');
    expect(last.length - 1, lessThanOrEqualTo(6));
    expect(last.where((m) => m['role'] == 'tool').every((m) => last.any((a) => (a['tool_calls'] as List?)?.isNotEmpty ?? false)), isTrue);
  });

  test('history with one huge exchange falls back to the last user message', () async {
    final host = FakeHost();
    final big = toolCalls([
      for (var i = 0; i < 8; i++) ('seek', {'time_s': i}),
    ]);
    final t = ScriptedTransport([big, say('done')]);
    final s = service(host, t, history: 4);
    await s.send('lots of seeks');
    expect(t.requests.last[1], {'role': 'user', 'content': 'lots of seeks'});
  });

  test('empty final answer → Done.; clear() resets', () async {
    final s = service(FakeHost(), ScriptedTransport([say('  ')]));
    await s.send('hi');
    expect(s.entries.last.text, 'Done.');
    s.clear();
    expect(s.entries, isEmpty);
  });

  test('offline mode end to end with the real planner (nothing logged)', () async {
    final host = FakeHost();
    final s = service(host, OfflinePlanner());
    await s.send('trim from 0:05 to 0:20, speed up 2x and make it vertical for reels');
    expect(host.state.edit.trim, const TrimRange(Duration(seconds: 5), Duration(seconds: 20)));
    expect(host.state.edit.speed, 2);
    expect(host.state.edit.crop, isNotNull);
    expect(s.entries.last.text, startsWith('Done:'));
    expect(s.sentPayloadLog, isEmpty);
    await s.send('what is the meaning of life');
    expect(s.entries.last.text, OfflinePlanner.helpText);
    await s.send('upscale to 4k');
    expect(s.entries.last.text, contains('0 of 1 steps worked'));
  });

  test('entry kinds expose a timestamp', () {
    final e = AiChatEntry(AiEntryKind.info, 'x');
    expect(e.time.isBefore(DateTime.now().add(const Duration(seconds: 1))), isTrue);
  });
}

class _CancellingHost extends FakeHost {
  _CancellingHost(this.onExport);
  final void Function() onExport;
  @override
  String exportVideo(container, quality) {
    onExport();
    return 'added to the queue as job 1';
  }
}

class _LeakyHost extends FakeHost {
  @override
  AiClipState get state => _Leaky(super.state);
}

class _Leaky extends AiClipState {
  _Leaky(AiClipState s) : super(caps: s.caps, duration: s.duration, width: s.width, height: s.height);
  @override
  Map<String, Object?> describe() => {'note': r'C:\secret\x.mp4'};
}
