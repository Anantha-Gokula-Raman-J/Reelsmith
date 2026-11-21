import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/player/player_page.dart';

import '../support/fakes.dart';

/// Player page at desktop (1440×920) and phone (412×915) sizes.
void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController controller;
  late List<FakePreviewPlayer> players;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_player_');
    exec = FakeExecutor()..hold = true;
    players = [];
    controller =
        AppController(
            queue: JobQueue(exec, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async {
              if (path.contains('broken')) throw StateError('Invalid data');
              return MediaInfo.parse(path, Fixtures.mp4H264(duration: 60));
            },
          )
          ..toolStatus = ToolStatus.ready
          ..toolMessage = 'Fake engine';
  });

  tearDown(() {
    controller.queue.cancelAll();
    exec.releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ReelsmithApp(
        controller: controller,
        playerFactory: () {
          final p = FakePreviewPlayer();
          players.add(p);
          return p;
        },
      ),
    );
    await tester.pump();
  }

  Future<List<LibraryItem>> addFiles(WidgetTester tester, List<String> names) async {
    final paths = [
      for (final n in names) (File('${tmp.path}\\$n')..writeAsBytesSync([0])).path,
    ];
    await tester.runAsync(() => controller.addPaths(paths));
    await tester.pump();
    return controller.items;
  }

  /// Opens [item] in the player and lets the post-frame open/play run.
  Future<FakePreviewPlayer> play(WidgetTester tester, LibraryItem item) async {
    controller.openInPlayer(item);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    return players.last;
  }

  PlayerPageState state(WidgetTester tester) => tester.state<PlayerPageState>(find.byType(PlayerPage));

  group('desktop', () {
    const desktop = Size(1440, 920);

    testWidgets('empty player explains how to add videos', (tester) async {
      await pump(tester, desktop);
      controller.go(AppPage.player);
      await tester.pump();
      expect(find.text('Nothing to play yet'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add videos'), findsWidgets);
    });

    testWidgets('opens the chosen item, autoplays, lists the library as a playlist', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['one.mp4', 'two.mp4', 'three.mp4', 'broken.mp4']);
      final p = await play(tester, items[1]);
      expect(p.opened, items[1].path);
      expect(p.playing, isTrue);
      expect(find.text('two.mp4'), findsWidgets);
      expect(find.text('Up next'), findsOneWidget);
      // Unreadable files are not in the playlist.
      expect(find.byKey(const ValueKey('playlist-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('playlist-3')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('playlist-0')));
      await tester.pump();
      await tester.pump();
      expect(controller.currentPlayerItem, items[0]);
      expect(p.opened, items[0].path);
    });

    testWidgets('controls: play/pause, mute, speed, loop, fit', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4', 'b.mp4']);
      final p = await play(tester, items[0]);

      await tester.tap(find.byKey(const ValueKey('playerPlay')));
      await tester.pump();
      expect(p.playing, isFalse);

      await tester.tap(find.byKey(const ValueKey('playerMute')));
      await tester.pump();
      expect(p.volume, 0);
      await tester.tap(find.byKey(const ValueKey('playerMute')));
      await tester.pump();
      expect(p.volume, 100);

      await tester.tap(find.byKey(const ValueKey('playerSpeed')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×').last);
      await tester.pumpAndSettle();
      expect(p.rate, 1.5);
      expect(find.text('1.5×'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('playerLoop')));
      await tester.pump();
      expect(p.looping, isTrue);

      await tester.tap(find.byTooltip('Fill'));
      await tester.pump();
      expect(find.byKey(const ValueKey('fakeVideo-cover')), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('keyboard shortcuts seek, change volume and step the playlist', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4', 'b.mp4']);
      final p = await play(tester, items[0]);
      p.emitDuration(const Duration(seconds: 60));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(p.seeks.last, const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(p.seeks.last, const Duration(seconds: 15));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();
      expect(p.seeks.last, const Duration(seconds: 5));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(p.volume, 95);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(p.playing, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pump();
      await tester.pump();
      expect(controller.currentPlayerItem, items[1]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pump();
      expect(controller.currentPlayerItem, items[0], reason: 'wraps around');
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('dragging the seek bar scrubs fast, then seeks exactly', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4']);
      final p = await play(tester, items[0]);
      p.emitDuration(const Duration(seconds: 60));
      await tester.pump();
      final bar = find.byKey(const ValueKey('playerSeek'));
      final box = tester.getRect(bar);
      final g = await tester.startGesture(Offset(box.left + box.width * 0.25, box.center.dy));
      await tester.pump();
      await g.moveTo(Offset(box.left + box.width * 0.5, box.center.dy));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(p.fastSeeks, isNotEmpty);
      expect(p.seeks.last.inSeconds, inInclusiveRange(25, 35));
    });

    testWidgets('autoplay moves to the next item at the end; off keeps the item', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4', 'b.mp4']);
      final p = await play(tester, items[0]);
      p.emitCompleted();
      await tester.pump();
      await tester.pump();
      expect(controller.currentPlayerItem, items[1]);

      await tester.tap(find.byKey(const ValueKey('playerAutoplay')));
      await tester.pump();
      controller.openInPlayer(items[0]);
      await tester.pump();
      p.emitCompleted();
      await tester.pump();
      expect(controller.currentPlayerItem, items[0]);
    });

    testWidgets('fullscreen covers the shell; Esc leaves it', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4']);
      await play(tester, items[0]);
      await tester.tap(find.byKey(const ValueKey('playerFullscreen')));
      await tester.pump();
      expect(state(tester).isFullscreen, isTrue);
      expect(find.byKey(const ValueKey('playerStage')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(state(tester).isFullscreen, isFalse);
      expect(find.text('Up next'), findsOneWidget);
    });

    testWidgets('playback errors are shown on the stage', (tester) async {
      await pump(tester, desktop);
      final items = await addFiles(tester, ['a.mp4']);
      final p = await play(tester, items[0]);
      p.emitError("Can't play this file (ERROR_CODE_DECODING_FAILED)");
      await tester.pump();
      expect(find.byKey(const ValueKey('playerError')), findsOneWidget);
    });

    testWidgets('media tile → Player via the nav; Ctrl+2 shortcut', (tester) async {
      await pump(tester, desktop);
      await addFiles(tester, ['a.mp4']);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();
      expect(controller.page, AppPage.player);
      expect(players.last.opened, controller.items.first.path);

      // The library tile's Play button opens that item.
      await addFiles(tester, ['b.mp4']);
      controller.go(AppPage.library);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Play').last);
      await tester.pump();
      await tester.pump();
      expect(controller.page, AppPage.player);
      expect(controller.currentPlayerItem!.name, 'b.mp4');
    });
  });

  group('phone', () {
    const phone = Size(412, 915);

    testWidgets('Player tab: stage, controls and playlist fit a phone', (tester) async {
      await pump(tester, phone);
      final items = await addFiles(tester, ['first clip with a long name.mp4', 'b.mp4', 'c.mp4']);
      await tester.tap(find.text('Player'));
      await tester.pump();
      await tester.pump();
      expect(controller.page, AppPage.player);
      expect(players.last.opened, items.first.path);
      expect(find.byKey(const ValueKey('playerStage')), findsOneWidget);
      expect(find.byKey(const ValueKey('playerPlay')), findsOneWidget);
      expect(find.byKey(const ValueKey('playerNext')), findsOneWidget);
      expect(find.text('Up next'), findsOneWidget);
      // Portrait video → taller stage.
      players.last.emitSize(const Size(1080, 1920));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('playerFullscreen')));
      await tester.pump();
      expect(state(tester).isFullscreen, isTrue);
      // System back leaves fullscreen instead of the app.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(state(tester).isFullscreen, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('controller', () {
    test('playPath adds and opens; neighbours wrap; removal resets', () async {
      final paths = [
        for (final n in ['x.mp4', 'y.mp4']) (File('${tmp.path}\\$n')..writeAsBytesSync([0])).path,
      ];
      await controller.addPaths([paths[0]]);
      expect(await controller.playPath(paths[1]), isTrue);
      expect(controller.page, AppPage.player);
      expect(controller.currentPlayerItem!.path, paths[1]);
      expect(controller.playerNeighbour(1)!.path, paths[0]);
      expect(controller.playerNeighbour(-1)!.path, paths[0]);
      controller.removeItems([controller.currentPlayerItem!]);
      expect(controller.playerItem, isNull);
      expect(controller.currentPlayerItem!.path, paths[0]);
      expect(controller.playerNeighbour(1), isNull, reason: 'single item');
      expect(await controller.playPath('${tmp.path}\\missing.mp4'), isFalse);
    });
  });
}
