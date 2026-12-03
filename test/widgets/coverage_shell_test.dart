import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';

import 'support/coverage_harness.dart';

/// Adaptive shell: pickers (Add videos, Ctrl+O, Ctrl+Shift+O), Windows drag &
/// drop, sidebar navigation (hover, badges, progress card), engine status,
/// phone navigation badges and the mini progress pill, dark theme.
void main() {
  late Harness h;
  late FakeFilePicker picker;

  setUp(() {
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });
  tearDown(() => h.dispose());

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  /// Lets a picker callback (async, probes files) run to the end.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settleProbes(tester, h.controller);
    await tester.pump();
  }

  group('desktop', () {
    setUp(() => h = Harness());

    testWidgets('Add videos uses the system picker and returns to Media', (tester) async {
      await h.pump(tester);
      h.controller.go(AppPage.settings);
      await tester.pumpAndSettle();
      picker.files = [h.touch('one.mp4'), h.touch('two.mkv')];
      await tester.tap(find.byKey(const ValueKey('sidebarAdd')));
      await settle(tester);
      expect(picker.pickCalls, 1);
      expect(h.controller.page, AppPage.library);
      expect(h.controller.items.map((i) => i.name), ['one.mp4', 'two.mkv']);
    });

    testWidgets('a cancelled picker changes nothing', (tester) async {
      await h.pump(tester);
      h.controller.go(AppPage.queue);
      await tester.pumpAndSettle();
      picker.files = null;
      await ctrl(tester, LogicalKeyboardKey.keyO);
      await settle(tester);
      expect(picker.pickCalls, 1);
      expect(h.controller.page, AppPage.queue);
      expect(h.controller.items, isEmpty);
    });

    testWidgets('Ctrl+Shift+O adds a folder; an empty folder says so', (tester) async {
      await h.pump(tester);
      final dir = Directory('${h.tmp.path}\\clips')..createSync();
      File('${dir.path}\\a.mp4').writeAsBytesSync([0]);
      File('${dir.path}\\b.mov').writeAsBytesSync([0]);
      picker.folder = dir.path;
      await ctrl(tester, LogicalKeyboardKey.keyO, shift: true);
      await settle(tester);
      expect(picker.folderCalls, 1);
      expect(h.controller.items.length, 2);

      final empty = Directory('${h.tmp.path}\\docs')..createSync();
      File('${empty.path}\\notes.txt').writeAsStringSync('x');
      picker.folder = empty.path;
      await ctrl(tester, LogicalKeyboardKey.keyO, shift: true);
      await settle(tester);
      expect(find.text('No new video files found in that folder.'), findsOneWidget);

      picker.folder = null;
      await ctrl(tester, LogicalKeyboardKey.keyO, shift: true);
      await settle(tester);
      expect(picker.folderCalls, 3);
      expect(h.controller.items.length, 2);
    });

    testWidgets('drag & drop shows the overlay and adds dropped videos', (tester) async {
      await h.pump(tester);
      h.controller.go(AppPage.queue);
      await tester.pumpAndSettle();
      await sendDrop(tester, 'entered', <double>[600, 400]);
      await tester.pump();
      expect(find.text('Drop to add'), findsOneWidget);
      await sendDrop(tester, 'exited', <double>[0, 0]);
      await tester.pump();
      expect(find.text('Drop to add'), findsNothing);

      await sendDrop(tester, 'entered', <double>[600, 400]);
      await tester.pump();
      await sendDrop(tester, 'performOperation', [h.touch('dropped.mp4')]);
      await settle(tester);
      expect(find.text('Drop to add'), findsNothing);
      expect(h.controller.page, AppPage.library);
      expect(h.controller.items.single.name, 'dropped.mp4');

      await sendDrop(tester, 'entered', <double>[600, 400]);
      await tester.pump();
      await sendDrop(tester, 'performOperation', [h.touch('readme.txt')]);
      await settle(tester);
      expect(find.textContaining('Nothing new to add'), findsOneWidget);
    });

    testWidgets('sidebar: hover highlights a nav item, tap navigates, library badge counts items', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4', 'b.mp4']);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Settings')));
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(700, 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.settings);
      // The library badge shows the item count.
      expect(find.descendant(of: find.byType(Row), matching: find.text('2')), findsWidgets);
    });

    testWidgets('busy queue: sidebar progress card and running badge; tap opens the queue', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4', 'b.mp4']);
      h.controller.convert(h.controller.items);
      await tester.pump();
      expect(find.text('0/2 jobs'), findsOneWidget);
      await tester.tap(find.text('0/2 jobs'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.queue);
      await h.drain(tester);
      expect(find.text('0/2 jobs'), findsNothing);
      expect(h.controller.queue.jobs.every((j) => j.status == JobStatus.done), isTrue);
    });

    testWidgets('dark theme renders the shell', (tester) async {
      h.controller.updateSettings(h.controller.settings.copyWith(themeMode: ThemeMode.dark));
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4']);
      expect(Theme.of(tester.element(find.text('Video toolkit'))).brightness, Brightness.dark);
      await sendDrop(tester, 'entered', <double>[600, 400]);
      await tester.pump();
      expect(find.text('Drop to add'), findsOneWidget);
      await sendDrop(tester, 'exited', <double>[0, 0]);
      await tester.pump();
    });
  });

  group('engine status line', () {
    testWidgets('initializing shows the message; Add videos waits', (tester) async {
      h = Harness(attachEngine: false);
      h.controller
        ..toolStatus = ToolStatus.initializing
        ..toolMessage = 'Extracting FFmpeg…';
      await h.pump(tester);
      expect(find.text('Extracting FFmpeg…'), findsOneWidget);
      final add = tester.widget<FilledButton>(find.byKey(const ValueKey('sidebarAdd')));
      expect(add.onPressed, isNull);
    });

    testWidgets('error shows the message and the FFmpeg-unavailable empty state', (tester) async {
      h = Harness(attachEngine: false);
      h.controller
        ..toolStatus = ToolStatus.error
        ..toolMessage = 'ffmpeg.exe is missing';
      await h.pump(tester);
      expect(find.text('FFmpeg unavailable'), findsOneWidget);
      expect(find.text('ffmpeg.exe is missing'), findsWidgets);
    });

    testWidgets('GPU encoders are flagged next to the engine name', (tester) async {
      h = Harness(gpu: true);
      await h.pump(tester);
      expect(find.text('Fake engine · GPU'), findsOneWidget);
    });
  });

  group('phone', () {
    setUp(() => h = Harness(android: true));

    testWidgets('nav badges count media and active jobs; mini progress opens the queue', (tester) async {
      await h.pump(tester, size: phoneSize);
      await tester.runAsync(() => h.controller.addPaths(['content://media/video/1', 'content://media/video/2', 'content://media/video/3']));
      // The selected destination shows its plain selected icon, so leave Media.
      h.controller.go(AppPage.settings);
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(Badge), matching: find.text('3')), findsOneWidget);
      h.controller.convert(h.controller.items);
      await tester.pump();
      expect(
        find.descendant(of: find.byType(Badge), matching: find.text('3')),
        findsNWidgets(2),
        reason: '3 media and 3 active jobs',
      );
      await tester.tap(find.byKey(const ValueKey('miniProgress')));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.queue);
      expect(find.byKey(const ValueKey('miniProgress')), findsNothing, reason: 'hidden on the queue page');
    });

    testWidgets('dark theme renders the phone shell', (tester) async {
      h.controller.updateSettings(h.controller.settings.copyWith(themeMode: ThemeMode.dark));
      await h.pump(tester, size: phoneSize);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(Theme.of(tester.element(find.byType(NavigationBar))).brightness, Brightness.dark);
    });
  });
}
