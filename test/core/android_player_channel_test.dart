import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/platform/android/android_preview_player.dart';

/// AndroidPreviewPlayer beyond the basic contract (android_player_test.dart):
/// the shared `reelsmith/player_events` EventChannel, transport commands,
/// lifecycle (create failure, dispose) and the texture view.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  void mockPlayer({Object? Function(MethodCall call)? reply}) {
    messenger.setMockMethodCallHandler(playerChannel, (call) async {
      calls.add(call);
      if (reply != null) return reply(call);
      if (call.method == 'create') return {'id': 3, 'textureId': 11};
      return null;
    });
  }

  setUp(() {
    calls = [];
    mockPlayer();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(playerChannel, null);
    messenger.setMockStreamHandler(playerEvents, null);
  });

  test('default constructor listens on the real player_events EventChannel', () async {
    MockStreamHandlerEventSink? sink;
    messenger.setMockStreamHandler(playerEvents, MockStreamHandler.inline(onListen: (_, events) => sink = events));
    final p = AndroidPreviewPlayer();
    final positions = <Duration>[], durations = <Duration>[], playing = <bool>[];
    p.positionStream.listen(positions.add);
    p.durationStream.listen(durations.add);
    p.playingStream.listen(playing.add);
    await p.play(); // waits for create
    await pumpEventQueue();
    expect(sink, isNotNull);
    sink!.success({'id': 3, 'pos': 1200, 'dur': 5000, 'playing': true});
    sink!.success({'id': 3, 'pos': 1500, 'dur': 5000, 'playing': true});
    sink!.success({'id': 4, 'pos': 9999, 'dur': 9999, 'playing': false}); // other player
    sink!.success('garbage');
    await pumpEventQueue();
    expect(positions, [const Duration(milliseconds: 1200), const Duration(milliseconds: 1500)]);
    expect(durations, [const Duration(seconds: 5)], reason: 'duration only re-emitted on change');
    expect(playing, [true]);
    expect(p.position, const Duration(milliseconds: 1500));
    expect(p.videoSize, Size.zero);
    await p.dispose();
  });

  test('play / pause / playOrPause follow the reported playing state; seek updates position at once', () async {
    final events = StreamController<Object?>.broadcast();
    final p = AndroidPreviewPlayer(events: events.stream);
    await p.playOrPause();
    expect(calls.last.method, 'play', reason: 'not playing yet → play');
    events.add({'id': 3, 'playing': true});
    await pumpEventQueue();
    await p.playOrPause();
    expect(calls.last.method, 'pause');
    await p.pause();
    await p.seek(const Duration(seconds: 2));
    expect(p.position, const Duration(seconds: 2));
    expect(calls.last.arguments, {'id': 3, 'ms': 2000, 'fast': false});
    await p.setVolume(250);
    expect((calls.last.arguments as Map)['value'], 1.0, reason: 'volume clamped to 0..1');
    await p.setVolume(-5);
    expect((calls.last.arguments as Map)['value'], 0.0);
    await p.dispose();
    await events.close();
  });

  test('open resets ended/error/size so the next clip reports them again', () async {
    final events = StreamController<Object?>.broadcast();
    final p = AndroidPreviewPlayer(events: events.stream);
    final sizes = <Size>[], errors = <String>[];
    var completed = 0;
    p.videoSizeStream.listen(sizes.add);
    p.errorStream.listen(errors.add);
    p.completedStream.listen((_) => completed++);
    await p.open('content://a');
    final ev = {'id': 3, 'pos': 100, 'dur': 1000, 'w': 640, 'h': 360, 'ended': true, 'error': 'Decoder failed'};
    events.add(ev);
    await pumpEventQueue();
    await p.open('content://b');
    events.add(ev);
    await pumpEventQueue();
    expect(completed, 2);
    expect(errors, ['Decoder failed', 'Decoder failed']);
    expect(sizes, [const Size(640, 360), const Size(640, 360)]);
    // Missing/zero dimensions never produce a size.
    events.add({'id': 3, 'w': 0, 'h': 360});
    await pumpEventQueue();
    expect(sizes, hasLength(2));
    await p.dispose();
    await events.close();
  });

  test('dispose: releases native once, ignores later calls and events, double dispose is a no-op', () async {
    final events = StreamController<Object?>.broadcast();
    final p = AndroidPreviewPlayer(events: events.stream);
    await p.dispose();
    await p.dispose();
    expect(calls.map((c) => c.method), ['create', 'dispose']);
    await p.play();
    await p.seek(const Duration(seconds: 1));
    await p.setRate(2);
    expect(calls.map((c) => c.method), ['create', 'dispose'], reason: 'calls after dispose are dropped');
    events.add({'id': 3, 'pos': 1000});
    await pumpEventQueue();
    expect(p.position, const Duration(seconds: 1), reason: 'only the local seek; no event after dispose');
    await events.close();
  });

  test('dispose still closes the Dart side when the native player is already gone', () async {
    mockPlayer(reply: (call) => call.method == 'create' ? {'id': 3, 'textureId': 11} : throw PlatformException(code: 'no_player'));
    final events = StreamController<Object?>.broadcast();
    final p = AndroidPreviewPlayer(events: events.stream);
    var done = false;
    p.positionStream.listen(null, onDone: () => done = true);
    await p.dispose();
    await pumpEventQueue();
    expect(done, isTrue, reason: 'streams closed');
    await p.dispose(); // no second native call
    expect(calls.where((c) => c.method == 'dispose'), hasLength(1));
    await events.close();
  });

  test('create failure is reported once on errorStream; commands become no-ops (no thrown errors)', () async {
    mockPlayer(
      reply: (call) => call.method == 'create' ? throw PlatformException(code: 'create', message: 'No texture registry') : null,
    );
    final events = StreamController<Object?>.broadcast();
    final p = AndroidPreviewPlayer(events: events.stream);
    final errors = <String>[];
    p.errorStream.listen(errors.add);
    await p.open('content://a');
    await p.play();
    await p.seek(const Duration(seconds: 1), fast: true);
    await pumpEventQueue();
    expect(errors, ['No texture registry']);
    expect(calls.map((c) => c.method), ['create']);
    await p.dispose();
    await events.close();
  });

  test('create failure without a message (missing plugin) still reports something readable', () async {
    messenger.setMockMethodCallHandler(playerChannel, null); // → MissingPluginException
    final p = AndroidPreviewPlayer(events: const Stream.empty());
    final errors = <String>[];
    p.errorStream.listen(errors.add);
    await p.play();
    await pumpEventQueue();
    expect(errors.single, contains('reelsmith/player'));
    await p.dispose();
  });

  group('buildView', () {
    Widget host(AndroidPreviewPlayer p, {BoxFit fit = BoxFit.contain}) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 300,
          child: Builder(builder: (context) => p.buildView(context, fit: fit)),
        ),
      ),
    );

    testWidgets('texture appears after create; letterboxed to the display size; rotation as quarter turns', (tester) async {
      final events = StreamController<Object?>.broadcast();
      late AndroidPreviewPlayer p;
      await tester.runAsync(() async {
        p = AndroidPreviewPlayer(events: events.stream);
        await p.play(); // create done
      });
      await tester.pumpWidget(host(p));
      expect(find.byType(Texture), findsOneWidget);
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 11);
      expect(find.byType(FittedBox), findsNothing, reason: 'no size yet → bare texture');

      // The player subscribed in the real zone (runAsync); deliver there too.
      await tester.runAsync(() async {
        events.add({'id': 3, 'w': 1920, 'h': 1080, 'rotation': 270});
        await pumpEventQueue();
      });
      await tester.pump();
      await tester.pump();
      final fitted = tester.widget<FittedBox>(find.byType(FittedBox));
      expect(fitted.fit, BoxFit.contain);
      expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 3);
      final box = tester.getSize(find.descendant(of: find.byType(FittedBox), matching: find.byType(SizedBox)).first);
      expect(box, const Size(1920, 1080));

      await tester.pumpWidget(host(p, fit: BoxFit.cover));
      expect(tester.widget<FittedBox>(find.byType(FittedBox)).fit, BoxFit.cover);
      await tester.runAsync(() async {
        await p.dispose();
        await events.close();
      });
    });

    testWidgets('before create completes the view is an empty black box', (tester) async {
      final gate = Completer<void>();
      mockPlayer(
        reply: (call) async {
          if (call.method == 'create') {
            await gate.future;
            return {'id': 3, 'textureId': 11};
          }
          return null;
        },
      );
      final p = AndroidPreviewPlayer(events: const Stream.empty());
      await tester.pumpWidget(host(p));
      expect(find.byType(Texture), findsNothing);
      expect(find.byType(ColoredBox), findsWidgets);
      gate.complete();
      await tester.runAsync(() => p.dispose());
    });
  });
}
