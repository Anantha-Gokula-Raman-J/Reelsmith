import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/engine/android_task_builder.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/editor/editor_page.dart';

import '../support/fakes.dart';

/// Phone layout (Pixel-class 412×915 dp) with Android-like capabilities.
void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController controller;
  late FakeEngine engine;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_phone_');
    exec = FakeExecutor()..hold = true;
    controller = AppController(
      queue: JobQueue(exec, notifyInterval: Duration.zero),
      store: SettingsStore('${tmp.path}\\settings.json'),
      prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 30)),
    );
    engine = FakeEngine(
      caps: FakeEngine.androidCaps(),
      outputRoots: OutputRoots(videos: '${tmp.path}\\Movies', pictures: '${tmp.path}\\Pictures', music: '${tmp.path}\\Music'),
      executor: exec,
      commands: const AndroidTaskBuilder(),
    );
    controller.attachEngine(engine);
  });

  tearDown(() {
    controller.queue.cancelAll();
    exec.releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ReelsmithApp(controller: controller, playerFactory: FakePreviewPlayer.new));
    await tester.pump();
  }

  Future<void> addVideos(WidgetTester tester, int n) async {
    await tester.runAsync(() => controller.addPaths([for (var i = 1; i <= n; i++) 'content://media/video/clip$i']));
    await tester.pump();
  }

  testWidgets('bottom navigation instead of the desktop sidebar', (tester) async {
    await pumpPhone(tester);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Video toolkit'), findsNothing, reason: 'sidebar is desktop-only');
    expect(find.text('Add videos to start'), findsOneWidget);
    await tester.tap(find.text('Queue'));
    await tester.pump();
    expect(controller.page, AppPage.queue);
  });

  testWidgets('media list: tap selects, convert bar shows count and options summary', (tester) async {
    await pumpPhone(tester);
    await addVideos(tester, 3);
    expect(find.text('clip1'), findsOneWidget);
    expect(find.text('Convert 3'), findsOneWidget);
    expect(find.textContaining('Visually lossless'), findsOneWidget);
    await tester.tap(find.text('clip2'));
    await tester.pump();
    expect(controller.selectedItems.length, 2);
    expect(find.text('Convert 2'), findsOneWidget);
  });

  testWidgets('convert options open in a sheet limited to device capabilities', (tester) async {
    await pumpPhone(tester);
    await addVideos(tester, 1);
    await tester.tap(find.byKey(const ValueKey('convertOptions')));
    await tester.pumpAndSettle();
    expect(find.text('Compress & convert'), findsOneWidget);
    expect(find.textContaining('Movies/Reelsmith'), findsOneWidget);
    expect(find.text('Encoder'), findsNothing, reason: 'no CPU/GPU picker on Android');
    expect(find.text('Keep subtitles'), findsNothing);
    expect(find.text('10-bit color'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('optionsDone')));
    await tester.pumpAndSettle();
    expect(find.text('Compress & convert'), findsNothing);
  });

  testWidgets('batch convert queues Media3 tasks and shows the live progress strip', (tester) async {
    await pumpPhone(tester);
    await addVideos(tester, 2);
    await tester.tap(find.byKey(const ValueKey('convertSelected')));
    await tester.pump();
    expect(controller.queue.jobs.length, 2);
    expect(controller.queue.jobs.every((j) => j.command.task?['op'] == 'transform'), isTrue);
    expect(controller.queue.jobs.first.outputPath, contains('Movies'));
    await tester.pump();
    expect(find.byKey(const ValueKey('miniProgress')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('miniProgress')));
    await tester.pump();
    expect(controller.page, AppPage.queue);
    expect(find.byKey(const ValueKey('overallPercent')), findsOneWidget);
  });

  testWidgets('editor fits a phone: preview, timeline, tabs; GIF has no WebP choice', (tester) async {
    await pumpPhone(tester);
    await addVideos(tester, 1);
    controller.openInEditor(controller.items.single);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('fakeVideo-contain')), findsOneWidget);
    expect(find.byKey(const ValueKey('timelineStrip')), findsOneWidget);
    await tester.tap(find.text('GIF'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Animated WebP'), findsNothing);
    final s = tester.state<EditorViewState>(find.byType(EditorView));
    s.setIn(const Duration(seconds: 2));
    s.setOut(const Duration(seconds: 5));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('createGif')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('createGif')));
    await tester.pump();
    final job = controller.queue.jobs.single;
    expect(job.kind, JobKind.gif);
    expect(job.command.task?['startMs'], 2000);
    expect(job.outputPath, contains('Pictures'));
  });

  testWidgets('queue job actions live in an overflow menu with Share', (tester) async {
    await pumpPhone(tester);
    await addVideos(tester, 1);
    exec.hold = false;
    controller.convert(controller.items);
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && controller.queue.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    controller.go(AppPage.queue);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(controller.queue.jobs.single.status, JobStatus.done);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Show in folder'), findsNothing);
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(engine.shared.single, controller.queue.jobs.single.outputPath);
  });

  testWidgets('settings show fixed shared folders and device encoders', (tester) async {
    await pumpPhone(tester);
    controller.go(AppPage.settings);
    await tester.pump();
    expect(find.text('Saved to your shared folders'), findsOneWidget);
    expect(find.text('Save converted files to'), findsNothing);
    expect(find.text('Open the output folder when the queue finishes'), findsNothing);
    await tester.scrollUntilVisible(find.text('H.265 / HEVC'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Re-detect'), findsNothing);
  });

  testWidgets('settings persist the Android-sanitized options', (tester) async {
    expect(controller.settings.convert.container, OutputContainer.mp4);
    final reloaded = SettingsStore('${tmp.path}\\settings.json').load();
    expect(reloaded.convert.container, OutputContainer.mp4);
  });
}
