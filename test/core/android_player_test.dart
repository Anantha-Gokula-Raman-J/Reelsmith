import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/platform/android/android_preview_player.dart';

/// Channel contract of the Android ExoPlayer wrapper (`ReelsmithPlayer.kt`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late StreamController<Object?> events;

  setUp(() {
    calls = [];
    events = StreamController<Object?>.broadcast();
    messenger.setMockMethodCallHandler(playerChannel, (call) async {
      calls.add(call);
      if (call.method == 'create') return {'id': 7, 'textureId': 42};
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(playerChannel, null);
    events.close();
  });

  Future<AndroidPreviewPlayer> create() async {
    final p = AndroidPreviewPlayer(events: events.stream);
    await p.open('content://media/1');
    return p;
  }

  test('calls carry the player id; seek passes the fast flag; loop/rate/volume map', () async {
    final p = await create();
    await p.seek(const Duration(seconds: 3), fast: true);
    await p.seek(const Duration(seconds: 4));
    await p.setLooping(true);
    await p.setRate(1.5);
    await p.setVolume(50);
    final byMethod = {for (final c in calls.skip(1)) c.method: c.arguments as Map};
    expect(calls.first.method, 'create');
    expect(byMethod['open'], {'id': 7, 'uri': 'content://media/1'});
    expect(calls.where((c) => c.method == 'seek').map((c) => (c.arguments as Map)['fast']), [true, false]);
    expect(byMethod['loop'], {'id': 7, 'value': true});
    expect(byMethod['rate'], {'id': 7, 'value': 1.5});
    expect(byMethod['volume'], {'id': 7, 'value': 0.5});
    await p.dispose();
    expect(calls.last.method, 'dispose');
  });

  test('events: other ids ignored; display size (rotated) kept; ended and error fire once', () async {
    final p = await create();
    final sizes = <Size>[], errors = <String>[];
    var completed = 0;
    p.videoSizeStream.listen(sizes.add);
    p.errorStream.listen(errors.add);
    p.completedStream.listen((_) => completed++);

    events.add({'id': 99, 'pos': 5000, 'dur': 9000, 'playing': true});
    await pumpEventQueue();
    expect(p.position, Duration.zero, reason: 'another player instance');

    Map<String, Object?> ev({int pos = 1000, bool ended = false, String? error}) => {
      'id': 7,
      'pos': pos,
      'dur': 8000,
      'playing': !ended,
      'rotation': 90,
      'w': 1080,
      'h': 1920,
      'ended': ended,
      'error': ?error,
    };
    events.add(ev());
    events.add(ev(pos: 1080));
    await pumpEventQueue();
    expect(p.duration, const Duration(seconds: 8));
    expect(p.playing, isTrue);
    expect(sizes, [const Size(1080, 1920)], reason: 'native sends the display size; emitted once');

    events.add(ev(pos: 8000, ended: true));
    events.add(ev(pos: 8000, ended: true));
    events.add(ev(pos: 8000, ended: true, error: 'Cannot play'));
    events.add(ev(pos: 8000, ended: true, error: 'Cannot play'));
    await pumpEventQueue();
    expect(completed, 1);
    expect(errors, ['Cannot play']);
    expect(p.playing, isFalse);
    await p.dispose();
  });
}
