import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/features/player/player_page.dart';

import '../support/fakes.dart';
import 'support/coverage_harness.dart';

/// Player gestures (tap, double-tap thirds), remaining keys, Edit, leaving in
/// fullscreen; Settings output/behaviour controls, Choose… folder, Licenses,
/// Re-detect.
void main() {
  late Harness h;

  tearDown(() => h.dispose());

  group('player', () {
    setUp(() => h = Harness());

    PlayerPageState state(WidgetTester tester) => tester.state<PlayerPageState>(find.byType(PlayerPage));

    Future<FakePreviewPlayer> play(WidgetTester tester, {Size size = desktopSize, List<String> names = const ['a.mp4', 'b.mp4']}) async {
      await h.pump(tester, size: size);
      await h.addFiles(tester, names);
      h.controller.openInPlayer(h.controller.items.first);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      final p = h.players.last;
      p.emitDuration(const Duration(seconds: 60));
      p.emitSize(const Size(1920, 1080));
      await tester.pump();
      return p;
    }

    Offset third(WidgetTester tester, double fx) {
      final r = tester.getRect(find.byKey(const ValueKey('playerStage')));
      return Offset(r.left + r.width * fx, r.top + r.height * 0.3);
    }

    Future<void> doubleTap(WidgetTester tester, Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('desktop: tap toggles play; double-tap thirds skip ±10 s, middle toggles fullscreen', (tester) async {
      final p = await play(tester);
      final s = state(tester);
      expect(s.videoSize, const Size(1920, 1080));
      expect(s.isPlaying, isTrue, reason: 'autoplay');
      await tester.tapAt(third(tester, 0.5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(p.playing, isFalse);

      await s.player.seek(const Duration(seconds: 30));
      await tester.pump();
      expect(s.position, const Duration(seconds: 30));
      await doubleTap(tester, third(tester, 0.85));
      expect(p.seeks.last, const Duration(seconds: 40));
      await doubleTap(tester, third(tester, 0.1));
      expect(p.seeks.last, const Duration(seconds: 30));
      await doubleTap(tester, third(tester, 0.5));
      expect(s.isFullscreen, isTrue);
      await doubleTap(tester, third(tester, 0.5));
      expect(s.isFullscreen, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('hovering the stage shows the controls; arrow up and P keys', (tester) async {
      final p = await play(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(third(tester, 0.5));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(p.volume, 100);
      expect(find.text('Volume 100%'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      await tester.pump();
      expect(h.controller.currentPlayerItem, h.controller.items.last, reason: 'previous wraps to the last');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Edit opens the current video in the editor', (tester) async {
      await play(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Edit'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.editor);
      expect(h.controller.editorItem, h.controller.items.first);
    });

    testWidgets('leaving the player while fullscreen removes the fullscreen layer', (tester) async {
      await play(tester);
      await tester.tap(find.byKey(const ValueKey('playerFullscreen')));
      await tester.pump();
      expect(state(tester).isFullscreen, isTrue);
      h.controller.go(AppPage.library);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.byKey(const ValueKey('playerStage')), findsNothing);
    });

    testWidgets('phone: tapping the video toggles the controls instead of playback', (tester) async {
      final p = await play(tester, size: phoneSize);
      expect(p.playing, isTrue);
      await tester.tapAt(third(tester, 0.5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(p.playing, isTrue, reason: 'a tap only shows/hides the controls on touch');
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('settings (desktop, FFmpeg)', () {
    late FakeFilePicker picker;
    setUp(() {
      h = Harness(gpu: true);
      picker = FakeFilePicker();
      FilePicker.platform = picker;
    });

    Future<void> openSettings(WidgetTester tester) async {
      await h.pump(tester);
      h.controller.go(AppPage.settings);
      await tester.pumpAndSettle();
    }

    testWidgets('output: suffix, overwrite policy, location, subfolder name, custom folder', (tester) async {
      await openSettings(tester);
      await tester.enterText(find.byKey(const ValueKey('suffix')), '_small');
      await tester.pump();
      expect(h.controller.settings.output.suffix, '_small');
      await tester.enterText(find.byKey(const ValueKey('subfolder')), 'Out');
      await tester.pump();
      expect(h.controller.settings.output.subfolderName, 'Out');

      await pickChoice(tester, OverwritePolicy.rename.label, OverwritePolicy.values.last.label);
      expect(h.controller.settings.output.overwrite, OverwritePolicy.values.last);

      await pickChoice(tester, OutputLocation.subfolder.label, OutputLocation.custom.label);
      expect(h.controller.settings.output.location, OutputLocation.custom);
      expect(find.text('No folder chosen'), findsOneWidget);
      picker.folder = null;
      await tester.tap(find.text('Choose…'));
      await tester.pumpAndSettle();
      expect(h.controller.settings.output.customFolder, isNull);
      picker.folder = h.tmp.path;
      await tester.tap(find.text('Choose…'));
      await tester.pumpAndSettle();
      expect(h.controller.settings.output.customFolder, h.tmp.path);
      expect(find.text(h.tmp.path), findsOneWidget);
    });

    testWidgets('behaviour: sub-folders, open folder when done, parallel jobs', (tester) async {
      await openSettings(tester);
      final recursive = h.controller.settings.recursiveScan;
      await tester.tap(find.text('Include sub-folders when adding a folder'));
      await tester.pump();
      expect(h.controller.settings.recursiveScan, !recursive);
      final open = h.controller.settings.openFolderWhenDone;
      await tester.tap(find.text('Open the output folder when the queue finishes'));
      await tester.pump();
      expect(h.controller.settings.openFolderWhenDone, !open);
      await tester.ensureVisible(find.widgetWithText(SegmentedButton<int>, '4'));
      await tester.tap(find.text('4'));
      await tester.pump();
      expect(h.controller.settings.concurrency, 4);
    });

    testWidgets('encoders: GPU matrix and Re-detect; Licenses opens the license page', (tester) async {
      await openSettings(tester);
      final redetect = find.text('Re-detect');
      await tester.ensureVisible(redetect);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsWidgets);
      await tester.tap(redetect);
      await tester.pump();
      expect((h.engine! as GpuFakeEngine).redetects, 1);

      await tester.ensureVisible(find.text('Licenses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Licenses'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LicensePage), findsOneWidget);
    });

    testWidgets('encoders before the engine is ready show its status', (tester) async {
      h.dispose();
      h = Harness(attachEngine: false);
      h.controller
        ..toolStatus = ToolStatus.initializing
        ..toolMessage = 'Detecting encoders…';
      await openSettings(tester);
      expect(find.text('Detecting encoders…'), findsWidgets);
      expect(find.text('Re-detect'), findsNothing);
    });

    testWidgets('dark theme renders settings', (tester) async {
      h.controller.updateSettings(h.controller.settings.copyWith(themeMode: ThemeMode.dark));
      await openSettings(tester);
      expect(Theme.of(tester.element(find.text('Encoders'))).brightness, Brightness.dark);
      expect(Directory(h.tmp.path).existsSync(), isTrue);
    });
  });
}
