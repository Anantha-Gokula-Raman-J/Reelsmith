import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/editor/editor_page.dart';
import 'package:reelsmith/features/editor/trim_timeline.dart';

import '../support/fakes.dart';

void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController controller;
  late List<FakePreviewPlayer> players;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_w_');
    exec = FakeExecutor()..hold = true;
    players = [];
    controller =
        AppController(
            queue: JobQueue(exec, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async {
              if (path.contains('broken')) throw StateError('Invalid data found when processing input');
              return MediaInfo.parse(path, Fixtures.mp4H264(duration: 60));
            },
          )
          ..toolStatus = ToolStatus.ready
          ..toolMessage = 'FFmpeg test';
  });

  tearDown(() {
    controller.queue.cancelAll();
    exec.releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String touch(String name) {
    final f = File('${tmp.path}\\$name')..writeAsBytesSync([0]);
    return f.path;
  }

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 920);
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

  Future<void> addFiles(WidgetTester tester, List<String> names) async {
    await tester.runAsync(() => controller.addPaths(names.map(touch)));
    await tester.pump();
  }

  testWidgets('empty state shows add actions and navigation', (tester) async {
    await pumpApp(tester);
    expect(find.text('Drop videos here'), findsOneWidget);
    expect(find.text('Add files'), findsOneWidget);
    expect(find.text('Add folder'), findsOneWidget);
    for (final label in ['Media', 'Player', 'Editor', 'Queue', 'Settings']) {
      expect(find.text(label), findsWidgets);
    }
  });

  testWidgets('library lists media, flags unreadable files and supports select all', (tester) async {
    await pumpApp(tester);
    await addFiles(tester, ['a.mp4', 'b.mkv', 'broken.mp4', 'notes.txt']);
    expect(controller.items.length, 3, reason: '.txt is ignored');
    expect(find.text('a.mp4'), findsOneWidget);
    expect(find.textContaining('Invalid data'), findsOneWidget);
    expect(controller.selectedItems.length, 2, reason: 'unreadable items are not selected');
    expect(find.text('Convert 2 videos'), findsOneWidget);

    await tester.tap(find.text('Deselect all'));
    await tester.pump();
    expect(controller.selectedItems, isEmpty);
    final btn = tester.widget<FilledButton>(find.ancestor(of: find.text('Convert'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(btn.onPressed, isNull, reason: 'cannot convert with nothing selected');
  });

  testWidgets('duplicate adds are ignored', (tester) async {
    await pumpApp(tester);
    await addFiles(tester, ['a.mp4']);
    await tester.runAsync(() => controller.addPaths(['${tmp.path}\\A.MP4']));
    expect(controller.items.length, 1);
  });

  testWidgets('batch convert queues one job per selected file with live % in the queue', (tester) async {
    await pumpApp(tester);
    await addFiles(tester, ['one.mp4', 'two.mp4', 'three.mp4']);
    await tester.tap(find.byKey(const ValueKey('convertSelected')));
    await tester.pump();
    expect(controller.queue.jobs.length, 3);
    expect(controller.queue.jobs.map((j) => j.outputPath).toSet().length, 3, reason: 'unique outputs');

    controller.go(AppPage.queue);
    await tester.pump();
    expect(find.byKey(const ValueKey('overallPercent')), findsOneWidget);
    expect(find.text('0.0%'), findsWidgets);

    // Let the fake executor finish everything.
    exec.hold = false;
    exec.releaseAll();
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && controller.queue.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.queue.jobs.every((j) => j.status == JobStatus.done), isTrue);
    expect(find.text('100.0%'), findsOneWidget);
    expect(find.text('3 of 3 finished', findRichText: true), findsNothing); // part of a joined line
    expect(find.textContaining('3 of 3 finished'), findsOneWidget);
  });

  testWidgets('single-file convert from the row action', (tester) async {
    await pumpApp(tester);
    await addFiles(tester, ['solo.mp4', 'other.mp4']);
    await tester.tap(find.byTooltip('Convert only this file').first);
    await tester.pump();
    expect(controller.queue.jobs.length, 1);
    expect(controller.queue.jobs.single.title, 'solo.mp4');
  });

  testWidgets('quality preset selection updates and persists settings', (tester) async {
    await pumpApp(tester);
    await addFiles(tester, ['a.mp4']);
    await tester.tap(find.text('Original (stream copy)'));
    await tester.pump();
    expect(controller.settings.convert.quality, QualityMode.lossless);
    final reloaded = SettingsStore('${tmp.path}\\settings.json').load();
    expect(reloaded.convert.quality, QualityMode.lossless);
  });

  testWidgets('keyboard shortcut Ctrl+4 opens the queue', (tester) async {
    await pumpApp(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.page, AppPage.queue);
    expect(find.text('Queue is empty'), findsOneWidget);
  });

  testWidgets('settings page changes output policy and theme', (tester) async {
    await pumpApp(tester);
    controller.go(AppPage.settings);
    await tester.pump();
    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(controller.settings.themeMode, ThemeMode.dark);
    expect(find.text('Source files are never overwritten.'), findsOneWidget);
  });

  group('editor', () {
    Future<EditorViewState> openEditor(WidgetTester tester) async {
      await pumpApp(tester);
      await addFiles(tester, ['clip.mp4']);
      controller.openInEditor(controller.items.single);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return tester.state<EditorViewState>(find.byType(EditorView));
    }

    testWidgets('opens the file in the preview player', (tester) async {
      final s = await openEditor(tester);
      expect(players.single.opened, endsWith('clip.mp4'));
      expect(s.duration, const Duration(seconds: 60));
      expect(find.byKey(const ValueKey('fakeVideo-contain')), findsOneWidget);
    });

    testWidgets('I/O keys set the trim range from the playhead and export uses it', (tester) async {
      final s = await openEditor(tester);
      await s.seek(const Duration(seconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await s.seek(const Duration(seconds: 25));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
      await tester.pump();
      expect(s.start, const Duration(seconds: 10));
      expect(s.end, const Duration(seconds: 25));
      expect(s.exportEdit.trim!.length, const Duration(seconds: 15));

      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.byKey(const ValueKey('exportClip')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exportClip')));
      await tester.pump();
      final job = controller.queue.jobs.single;
      expect(job.kind, JobKind.convert);
      expect(job.command.args, containsAllInOrder(['-ss', '10.000', '-t', '15.000']));
    });

    testWidgets('out point can never precede in point', (tester) async {
      final s = await openEditor(tester);
      s.setIn(const Duration(seconds: 30));
      s.setOut(const Duration(seconds: 5));
      await tester.pump();
      expect(s.end, greaterThan(s.start));
      s.setIn(const Duration(seconds: 59, milliseconds: 990));
      expect(s.start, lessThan(s.end));
    });

    testWidgets('S key captures a snapshot at the playhead', (tester) async {
      final s = await openEditor(tester);
      await s.seek(const Duration(seconds: 7, milliseconds: 250));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      final job = controller.queue.jobs.single;
      expect(job.kind, JobKind.snapshot);
      expect(job.command.args, containsAllInOrder(['-ss', '7.250']));
    });

    testWidgets('space toggles playback; frame step pauses and moves one frame', (tester) async {
      final s = await openEditor(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(players.single.playing, isTrue);
      await s.seek(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(players.single.playing, isFalse);
      expect(players.single.position.inMicroseconds, closeTo(1000000 + 33367, 2));
    });

    testWidgets('GIF tab queues an animated job using the trim range', (tester) async {
      final s = await openEditor(tester);
      s.setIn(const Duration(seconds: 2));
      s.setOut(const Duration(seconds: 6));
      await tester.pump();
      await tester.tap(find.text('GIF'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.byKey(const ValueKey('createGif')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('createGif')));
      await tester.pump();
      final job = controller.queue.jobs.single;
      expect(job.kind, JobKind.gif);
      expect(job.outputPath, endsWith('.gif'));
      expect(job.expectedDuration, const Duration(seconds: 4));
    });

    testWidgets('crop toggle enables the overlay and folds into export', (tester) async {
      final s = await openEditor(tester);
      // The assistant tab opens first; crop lives under Adjust.
      await tester.tap(find.text('Adjust'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('cropSwitch')));
      await tester.pump();
      await tester.tap(find.text('1:1'));
      await tester.pump();
      expect(s.exportEdit.crop, isNotNull);
      expect(s.exportEdit.crop!.width, s.exportEdit.crop!.height);
      expect(s.exportEdit.crop!.fitsIn(1920, 1080), isTrue);
    });

    testWidgets('leaving the editor disposes the player', (tester) async {
      await openEditor(tester);
      controller.go(AppPage.library);
      await tester.pumpAndSettle();
      expect(players.single.disposed, isTrue);
    });
  });

  group('TrimTimeline', () {
    Future<(Duration, Duration, List<Duration>)> drive(WidgetTester tester, Offset Function(Rect) from, Offset delta) async {
      var start = const Duration(seconds: 10);
      var end = const Duration(seconds: 50);
      final seeks = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 828, // 800 usable + 2 × 14 px handles
                child: StatefulBuilder(
                  builder: (context, set) => TrimTimeline(
                    duration: const Duration(seconds: 100),
                    start: start,
                    end: end,
                    position: Duration.zero,
                    onStartChanged: (v) => set(() => start = v),
                    onEndChanged: (v) => set(() => end = v),
                    onSeek: seeks.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final strip = tester.getRect(find.byKey(const ValueKey('timelineStrip')));
      await tester.dragFrom(from(strip), delta);
      await tester.pump();
      return (start, end, seeks);
    }

    testWidgets('dragging the start handle moves the in point', (tester) async {
      final (s, e, seeks) = await drive(tester, (r) => Offset(r.left + 14 + (r.width - 28) * 0.10 - 7, r.center.dy), const Offset(160, 0));
      expect(s.inSeconds, inInclusiveRange(28, 32));
      expect(e, const Duration(seconds: 50));
      expect(seeks, isNotEmpty);
    });

    testWidgets('start handle cannot pass the end handle', (tester) async {
      final (s, e, _) = await drive(tester, (r) => Offset(r.left + 14 + (r.width - 28) * 0.10 - 7, r.center.dy), const Offset(700, 0));
      expect(s, lessThan(e));
      expect(e - s, greaterThanOrEqualTo(const Duration(milliseconds: 100)));
    });

    testWidgets('end handle clamps to duration', (tester) async {
      final (_, e, _) = await drive(tester, (r) => Offset(r.left + 14 + (r.width - 28) * 0.50 + 7, r.center.dy), const Offset(2000, 0));
      expect(e, const Duration(seconds: 100));
    });

    testWidgets('tap seeks', (tester) async {
      final seeks = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 828,
              child: TrimTimeline(
                duration: const Duration(seconds: 100),
                start: Duration.zero,
                end: const Duration(seconds: 100),
                position: Duration.zero,
                onStartChanged: (_) {},
                onEndChanged: (_) {},
                onSeek: seeks.add,
              ),
            ),
          ),
        ),
      );
      final r = tester.getRect(find.byKey(const ValueKey('timelineStrip')));
      await tester.tapAt(Offset(r.left + 14 + (r.width - 28) * 0.75, r.center.dy));
      expect(seeks.single.inSeconds, inInclusiveRange(74, 76));
    });
  });
}
