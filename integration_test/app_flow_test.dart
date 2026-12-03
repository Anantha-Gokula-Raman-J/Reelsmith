// UI-driven end-to-end flow on a real device/emulator: the real app shell,
// the Media3 engine, the ExoPlayer preview texture and real taps.
//
//   powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1 -Test integration_test\app_flow_test.dart
//
// The system document picker is outside the app, so files are added through
// AppController.addPaths (the same call the picker result feeds).
@Timeout(Duration(minutes: 15))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/core/util/path_utils.dart';
import 'package:reelsmith/features/editor/editor_page.dart';
import 'package:reelsmith/features/player/player_page.dart';
import 'package:reelsmith/platform/android/android_engine.dart';
import 'package:reelsmith/platform/android/android_preview_player.dart';

import 'android_engine_test.dart' show samples, waitForSamples;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final outputs = <String>[];

  Future<AppController> launch(WidgetTester tester) async {
    final files = await AndroidEngine.filesDir();
    final store = SettingsStore(joinPath(files, 'settings_e2e.json'));
    if (File(store.path).existsSync()) File(store.path).deleteSync();
    final controller = AppController(queue: JobQueue(AndroidMediaExecutor()), store: store, engineLoader: (_) => AndroidEngine.create());
    await tester.pumpWidget(ReelsmithApp(controller: controller, playerFactory: AndroidPreviewPlayer.new));
    await controller.init();
    Directory(samples).createSync(recursive: true);
    await waitForSamples();
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> pumpUntil(WidgetTester tester, bool Function() done, {Duration timeout = const Duration(minutes: 3)}) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  tearDownAll(() {
    for (final p in outputs) {
      try {
        FileSystemEntity.isDirectorySync(p) ? Directory(p).deleteSync(recursive: true) : File(p).deleteSync();
      } catch (_) {}
    }
  });

  testWidgets('phone flow: add → batch convert → editor preview → trim → GIF + snapshot', (tester) async {
    final c = await launch(tester);
    expect(c.toolStatus, ToolStatus.ready, reason: c.toolMessage);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Add videos to start'), findsOneWidget);

    await c.addPaths(['$samples/Landscape clip.mp4', '$samples/Silent clip.mp4', '$samples/Corrupt.mp4']);
    await pumpUntil(tester, () => c.items.every((i) => !i.probing));
    await tester.pumpAndSettle();
    expect(find.text('Landscape clip.mp4'), findsOneWidget);
    expect(c.selectedItems.length, 2, reason: 'corrupt file is listed but not selectable');

    // Batch convert both usable videos with Balanced H.264 to keep it quick.
    c.updateSettings(c.settings.copyWith(convert: c.settings.convert.copyWith(quality: QualityMode.balanced, keepOriginalIfLarger: false)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('convertSelected')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.queue.jobs.length, 2);
    await tester.tap(find.text('Queue'));
    await tester.pump(const Duration(milliseconds: 800));
    await pumpUntil(tester, () => !c.queue.isBusy);
    await tester.pumpAndSettle();
    for (final j in c.queue.jobs) {
      expect(j.status, JobStatus.done, reason: '${j.title}: ${j.message}\n${j.log.join('\n')}');
      outputs.add(j.outputPath);
      expect(File(j.outputPath).lengthSync(), greaterThan(10000));
    }
    expect(find.text('100.0%'), findsOneWidget);

    // Editor with the real ExoPlayer preview.
    c.openInEditor(c.items.firstWhere((i) => i.name == 'Landscape clip.mp4'));
    await pumpUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty, timeout: const Duration(seconds: 20));
    final s = tester.state<EditorViewState>(find.byType(EditorView));
    expect(find.byType(Texture), findsOneWidget, reason: 'ExoPlayer renders into a Flutter texture');
    await tester.tap(find.byKey(const ValueKey('playPause')));
    await pumpUntil(tester, () => s.position.value > const Duration(milliseconds: 700), timeout: const Duration(seconds: 15));
    expect(s.position.value, greaterThan(const Duration(milliseconds: 700)), reason: 'playback advances');
    await tester.tap(find.byKey(const ValueKey('playPause')));
    await tester.pump(const Duration(milliseconds: 300));

    s.setIn(const Duration(seconds: 1));
    s.setOut(const Duration(seconds: 3));
    await s.seek(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    // The "Queue finished" snackbar floats over the lower half on phones;
    // dismiss it like a user would before tapping editor controls.
    messengerKey.currentState?.clearSnackBars();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('snapshotButton')));
    await tester.pump(const Duration(milliseconds: 300));

    messengerKey.currentState?.clearSnackBars();
    await tester.tap(find.text('GIF'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('createGif')));
    await tester.pumpAndSettle();
    messengerKey.currentState?.clearSnackBars();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('createGif')));
    await tester.pump(const Duration(milliseconds: 300));

    final snap = c.queue.jobs.firstWhere((j) => j.kind == JobKind.snapshot);
    final gif = c.queue.jobs.firstWhere((j) => j.kind == JobKind.gif);
    await pumpUntil(tester, () => !c.queue.isBusy);
    for (final j in [snap, gif]) {
      outputs.add(j.outputPath);
      expect(j.status, JobStatus.done, reason: '${j.title}: ${j.message}');
      expect(File(j.outputPath).existsSync(), isTrue);
    }
    expect(gif.expectedDuration, const Duration(seconds: 2));
    expect(String.fromCharCodes(File(gif.outputPath).readAsBytesSync().sublist(0, 6)), 'GIF89a');

    c.go(AppPage.settings);
    await tester.pumpAndSettle();
    expect(find.text('Saved to your shared folders'), findsOneWidget);
  });

  testWidgets('AI chat (on-device assistant): typed request → validated edits → Media3 export', (tester) async {
    final c = await launch(tester);
    expect(c.settings.aiEffectiveMode.name, 'offline', reason: 'fresh install uses the on-device assistant (nothing is sent)');
    await c.addPaths(['$samples/Landscape clip.mp4']);
    await pumpUntil(tester, () => c.items.every((i) => !i.probing));
    c.openInEditor(c.items.single);
    await pumpUntil(tester, () => find.byKey(const ValueKey('aiInput')).evaluate().isNotEmpty, timeout: const Duration(seconds: 20));
    await tester.pump(const Duration(milliseconds: 500));
    messengerKey.currentState?.clearSnackBars();

    await tester.enterText(find.byKey(const ValueKey('aiInput')), 'trim from 0:01 to 0:05, speed up 2x and export as mp4');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('aiSend')));
    await pumpUntil(tester, () => c.queue.jobs.isNotEmpty && find.byKey(const ValueKey('aiWorking')).evaluate().isEmpty, timeout: const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 300));

    final s = tester.state<EditorViewState>(find.byType(EditorView));
    expect(s.state.edit.trim?.start, const Duration(seconds: 1));
    expect(s.state.edit.trim?.end, const Duration(seconds: 5));
    expect(s.state.edit.speed, 2.0);
    expect(find.byKey(const ValueKey('aiReviewBar')), findsOneWidget, reason: 'AI changes wait for Accept / Reject');
    await tester.tap(find.byKey(const ValueKey('aiAccept')));
    await tester.pump();

    final job = c.queue.jobs.single;
    expect(job.expectedDuration, const Duration(seconds: 2), reason: '4 s trimmed range at 2x');
    await pumpUntil(tester, () => !c.queue.isBusy);
    outputs.add(job.outputPath);
    expect(job.status, JobStatus.done, reason: '${job.title}: ${job.message}');
    final probed = await c.engine!.probe(job.outputPath);
    expect(probed.duration.inMilliseconds, closeTo(2000, 300));
  });

  testWidgets('player: real ExoPlayer autoplays, seeks, rotates, loops, next, fullscreen', (tester) async {
    final c = await launch(tester);
    await c.addPaths(['$samples/Landscape clip.mp4', '$samples/Portrait rotated.mp4']);
    await pumpUntil(tester, () => c.items.every((i) => !i.probing));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Player'));
    await pumpUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty, timeout: const Duration(seconds: 20));
    final s = tester.state<PlayerPageState>(find.byType(PlayerPage));
    await pumpUntil(tester, () => s.position > const Duration(milliseconds: 700), timeout: const Duration(seconds: 15));
    expect(s.position, greaterThan(const Duration(milliseconds: 700)), reason: 'autoplay advances');
    expect(s.videoSize, const Size(1280, 720));

    await s.player.seek(const Duration(seconds: 5));
    await pumpUntil(tester, () => s.position >= const Duration(seconds: 5), timeout: const Duration(seconds: 10));
    expect(s.position, greaterThanOrEqualTo(const Duration(seconds: 5)));

    // Loop: near the end of the 8 s clip, playback wraps instead of stopping.
    await tester.tap(find.byKey(const ValueKey('playerLoop')));
    await tester.pump();
    await s.player.seek(const Duration(milliseconds: 7300));
    await tester.pump(const Duration(milliseconds: 400));
    await pumpUntil(tester, () => s.position < const Duration(seconds: 3) && s.isPlaying, timeout: const Duration(seconds: 10));
    expect(s.position, lessThan(const Duration(seconds: 3)), reason: 'looped back to the start');
    await tester.tap(find.byKey(const ValueKey('playerLoop')));
    await tester.pump();

    // Next → rotated portrait clip: display size is portrait.
    await tester.tap(find.byKey(const ValueKey('playerNext')));
    await pumpUntil(tester, () => s.videoSize.height > s.videoSize.width, timeout: const Duration(seconds: 15));
    expect(c.currentPlayerItem!.name, 'Portrait rotated.mp4');
    expect(s.videoSize, const Size(720, 1280));

    await tester.tap(find.byKey(const ValueKey('playerFullscreen')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(s.isFullscreen, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(s.isFullscreen, isFalse);
    await tester.tap(find.byKey(const ValueKey('playerPlay')));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
