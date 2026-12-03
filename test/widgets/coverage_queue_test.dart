import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/features/queue/queue_page.dart';

import 'support/coverage_harness.dart';

/// Queue page: per-job actions, progress/ETA, log dialog, retry (and a
/// refused retry), concurrency — desktop buttons and the phone overflow menu.
void main() {
  late Harness h;

  tearDown(() => h.dispose());

  Finder inTile(String title, Finder f) => find.descendant(of: find.widgetWithText(JobTile, title), matching: f);

  Future<void> openQueue(WidgetTester tester, {Size size = desktopSize}) async {
    await h.pump(tester, size: size);
    h.controller.go(AppPage.queue);
    await tester.pumpAndSettle();
  }

  /// A finished job with sizes and timing so the detail line is complete.
  Job doneJob(String title, {int out = 400, JobKind kind = JobKind.convert}) {
    final j = h.job(title: title, kind: kind, status: JobStatus.done, message: 'Done', subtitle: 'MP4 · H.265')
      ..outputSize = out
      ..progress = 1
      ..startedAt = DateTime(2026, 1, 1, 10)
      ..finishedAt = DateTime(2026, 1, 1, 10, 0, 42);
    return j;
  }

  group('desktop', () {
    setUp(() => h = Harness());

    testWidgets('done job: sizes, savings, open, show in folder, remove', (tester) async {
      final smaller = doneJob('small.mp4');
      final larger = doneJob('big.mp4', out: 1500);
      h.controller.queue.addAll([smaller, larger]);
      await openQueue(tester);
      expect(find.text('All jobs finished'), findsOneWidget);
      expect(find.textContaining('60% smaller'), findsOneWidget);
      expect(find.textContaining('50% larger'), findsOneWidget);
      expect(find.textContaining('took'), findsNWidgets(2));
      expect(find.textContaining('saved'), findsOneWidget, reason: 'header sums the savings');

      await tester.tap(inTile('small.mp4', find.byTooltip('Open')));
      await tester.tap(inTile('small.mp4', find.byTooltip('Show in folder')));
      await tester.pump();
      expect(h.engine!.opened, [smaller.outputPath, smaller.outputPath]);

      await tester.tap(inTile('big.mp4', find.byTooltip('Remove')));
      await tester.pump();
      expect(h.controller.queue.jobs, [smaller]);
      expect(find.text('big.mp4'), findsNothing);
    });

    testWidgets('every job kind has its own icon and finished states their chips', (tester) async {
      h.controller.queue.addAll([
        doneJob('a', kind: JobKind.gif),
        doneJob('b', kind: JobKind.snapshot),
        doneJob('c', kind: JobKind.frames),
        doneJob('d', kind: JobKind.audio),
        doneJob('e', kind: JobKind.merge),
        h.job(title: 'f', status: JobStatus.cancelled, message: 'Cancelled'),
        h.job(title: 'g', status: JobStatus.skipped, message: 'Output exists — skipped'),
      ]);
      await openQueue(tester);
      for (final i in [Icons.gif_box_outlined, Icons.photo_camera_outlined, Icons.burst_mode_outlined, Icons.music_note_outlined, Icons.merge_type_rounded]) {
        expect(find.byIcon(i), findsOneWidget);
      }
      expect(find.text('Cancelled'), findsWidgets);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('Output exists — skipped'), findsOneWidget);
      expect(inTile('f', find.byTooltip('Retry')), findsOneWidget, reason: 'cancelled jobs can be retried');
      expect(inTile('g', find.byTooltip('Retry')), findsNothing);
    });

    testWidgets('failed job: message, retry re-queues it', (tester) async {
      final failed = h.job(title: 'bad.mp4', status: JobStatus.failed, message: 'Encoder error (code 1)');
      h.controller.queue.add(failed);
      await openQueue(tester);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.textContaining('1 failed'), findsOneWidget);
      final msg = tester.widget<Text>(find.text('Encoder error (code 1)'));
      expect(msg.style?.color, Theme.of(tester.element(find.byType(QueuePage))).colorScheme.error);

      await tester.tap(inTile('bad.mp4', find.byTooltip('Retry')));
      await tester.pump();
      expect(failed.status, JobStatus.running);
      expect(find.text('Starting…'), findsOneWidget);
    });

    testWidgets('retry is refused when a newer job owns the output', (tester) async {
      final failed = h.job(title: 'old.mp4', status: JobStatus.failed, message: 'Encoder error', output: '${h.tmp.path}\\same.mp4');
      final newer = doneJob('new.mp4');
      final newerSame = h.job(title: 'new.mp4', status: JobStatus.done, output: '${h.tmp.path}\\same.mp4');
      h.controller.queue.addAll([failed, newer, newerSame]);
      await openQueue(tester);
      await tester.tap(inTile('old.mp4', find.byTooltip('Retry')));
      await tester.pump();
      expect(failed.status, JobStatus.failed);
      expect(find.textContaining('Can’t retry: a newer job writes same.mp4'), findsOneWidget);
    });

    testWidgets('a job without a runnable command offers no retry', (tester) async {
      h.controller.queue.add(h.job(title: 'x', status: JobStatus.failed, message: 'Nothing to do', runnable: false));
      await openQueue(tester);
      expect(find.byTooltip('Retry'), findsNothing);
    });

    testWidgets('running job: speed, ETA, cancel; header pause/resume and cancel all', (tester) async {
      await h.addFiles(tester, ['one.mp4', 'two.mp4']);
      final jobs = h.controller.convert(h.controller.items);
      final running = jobs.first;
      await openQueue(tester);
      expect(running.status, JobStatus.running);
      expect(find.text('Waiting…'), findsOneWidget, reason: 'the second job waits (1 at a time)');
      running
        ..speed = 2.5
        ..eta = const Duration(seconds: 75);
      h.controller.queue.setPaused(false); // notify
      await tester.pump();
      expect(find.textContaining('2.50× speed'), findsOneWidget);
      expect(find.textContaining('left for current'), findsOneWidget);
      expect(find.textContaining('1 running · 2 left'), findsOneWidget);

      await tester.tap(find.text('Pause'));
      await tester.pump();
      expect(h.controller.queue.paused, isTrue);
      expect(find.textContaining('paused'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      expect(h.controller.queue.paused, isFalse);

      await tester.tap(inTile('one.mp4', find.byTooltip('Cancel')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      expect(running.status, JobStatus.cancelled);

      await tester.tap(find.text('Cancel all'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      expect(h.controller.queue.jobs.every((j) => j.status == JobStatus.cancelled), isTrue);

      await tester.tap(find.text('Clear finished'));
      await tester.pumpAndSettle();
      expect(find.text('Queue is empty'), findsOneWidget);
      await tester.tap(find.text('Go to Media'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.library);
    });

    testWidgets('concurrency picker updates the setting', (tester) async {
      h.controller.queue.add(doneJob('a.mp4'));
      await openQueue(tester);
      await tester.tap(find.text('3×'));
      await tester.pump();
      expect(h.controller.settings.concurrency, 3);
      expect(h.controller.queue.concurrency, 3);
    });

    testWidgets('details & log dialog lists output, inputs and log; copy and close', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final j = h.job(title: 'logged.mp4', status: JobStatus.failed, message: 'boom')
        ..addLog('ffmpeg -i in.mp4 out.mp4')
        ..addLog('Error while opening encoder');
      h.controller.queue.add(j);
      await openQueue(tester);
      await tester.tap(find.byTooltip('Details & log'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('Output: ${j.outputPath}'), findsOneWidget);
      expect(find.textContaining('Error while opening encoder'), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(copied, contains('Error while opening encoder'));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('phone (Android: share)', () {
    setUp(() => h = Harness(android: true));

    Future<void> menu(WidgetTester tester, String title, String item) async {
      await tester.tap(inTile(title, find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('overflow menu: open, share, log, remove', (tester) async {
      final done = doneJob('done.mp4');
      h.controller.queue.add(done);
      await openQueue(tester, size: phoneSize);
      expect(find.text('1 of 1 finished'), findsOneWidget);

      await menu(tester, 'done.mp4', 'Open');
      expect(h.engine!.opened, [done.outputPath]);
      await menu(tester, 'done.mp4', 'Share');
      expect(h.engine!.shared, [done.outputPath]);
      await menu(tester, 'done.mp4', 'Details & log');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await menu(tester, 'done.mp4', 'Remove');
      expect(h.controller.queue.jobs, isEmpty);
    });

    testWidgets('overflow menu retries a failed job; header actions and parallel jobs', (tester) async {
      final failed = h.job(title: 'bad.mp4', status: JobStatus.failed, message: 'boom');
      h.controller.queue.add(failed);
      await openQueue(tester, size: phoneSize);
      await tester.tap(inTile('bad.mp4', find.byTooltip('More')));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsNothing, reason: 'nothing to open for a failed job');
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(failed.status, JobStatus.running);

      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(h.controller.queue.paused, isTrue);
      await tester.tap(find.byTooltip('Resume'));
      await tester.pump();
      await tester.tap(find.byTooltip('Cancel all'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      expect(failed.status, JobStatus.cancelled);
      await tester.tap(find.byTooltip('Clear finished'));
      await tester.pumpAndSettle();
      expect(h.controller.queue.jobs, isEmpty);
    });

    testWidgets('parallel jobs menu', (tester) async {
      h.controller.queue.add(doneJob('a.mp4'));
      await openQueue(tester, size: phoneSize);
      await tester.tap(find.byTooltip('Parallel jobs'));
      await tester.pumpAndSettle();
      expect(find.text('1 job at a time'), findsOneWidget);
      await tester.tap(find.text('2 jobs at a time'));
      await tester.pumpAndSettle();
      expect(h.controller.settings.concurrency, 2);
    });
  });

  group('phone (FFmpeg: no share)', () {
    setUp(() => h = Harness());

    testWidgets('the share entry falls back to Show in folder', (tester) async {
      final done = doneJob('done.mp4');
      h.controller.queue.add(done);
      await openQueue(tester, size: phoneSize);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show in folder'));
      await tester.pumpAndSettle();
      expect(h.engine!.opened, [done.outputPath]);
      expect(h.engine!.shared, isEmpty);
    });
  });
}
