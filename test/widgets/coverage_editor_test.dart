import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/features/editor/crop_overlay.dart';
import 'package:reelsmith/features/editor/editor_page.dart';
import 'package:reelsmith/ui/widgets.dart';

import '../support/fakes.dart';
import 'support/coverage_harness.dart';

/// Editor: empty state, transport and keys, trim fields, the Adjust / Export /
/// GIF / Snapshot / Audio tabs with their primary actions, validation errors
/// that block export, the phone layout and dark theme.
void main() {
  late Harness h;

  setUp(() {
    h = Harness(
      probeJson: (p) {
        if (p.contains('silent')) return Fixtures.noAudio;
        if (p.contains('long')) return Fixtures.mp4H264(duration: 120);
        return Fixtures.mp4H264(duration: 60);
      },
    );
  });
  tearDown(() => h.dispose());

  Future<EditorViewState> openEditor(WidgetTester tester, {Size size = desktopSize, String name = 'clip.mp4'}) async {
    await h.pump(tester, size: size);
    await h.addFiles(tester, [name]);
    h.controller.openInEditor(h.controller.items.single);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return tester.state<EditorViewState>(find.byType(EditorView));
  }

  FakePreviewPlayer player() => h.players.last;

  Future<void> tab(WidgetTester tester, String label) async {
    final f = find.descendant(of: find.byType(ToolTabs), matching: find.text(label));
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, String current, String label, {bool last = false}) async {
    final all = find.text(current).hitTestable();
    final f = last ? all.last : all.first;
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(label).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('empty state', () {
    testWidgets('no media: Go to Media', (tester) async {
      await h.pump(tester);
      h.controller.go(AppPage.editor);
      await tester.pumpAndSettle();
      expect(find.text('Nothing open in the editor'), findsOneWidget);
      await tester.tap(find.text('Go to Media'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.library);
    });

    testWidgets('media but nothing open: pick a video from the list', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['first.mp4', 'second.mp4']);
      h.controller.go(AppPage.editor);
      await tester.pumpAndSettle();
      expect(find.textContaining('Pick a video'), findsOneWidget);
      expect(find.text('01:00'), findsNWidgets(2));
      await tester.tap(find.text('second.mp4'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.controller.editorItem!.name, 'second.mp4');
      expect(find.byType(EditorView), findsOneWidget);
    });
  });

  group('desktop', () {
    testWidgets('transport: frame step buttons, loop and mute toggles', (tester) async {
      final s = await openEditor(tester);
      await s.seek(const Duration(seconds: 2));
      await tester.tap(find.byTooltip('Next frame (→)'));
      await tester.pump();
      expect(s.position.value, greaterThan(const Duration(seconds: 2)));
      await tester.tap(find.byTooltip('Previous frame (←)'));
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 2));

      expect(s.loopSelection, isTrue);
      await tester.tap(find.byTooltip('Looping the selected range'));
      await tester.pump();
      expect(s.loopSelection, isFalse);
      await tester.tap(find.byTooltip('Loop the selected range'));
      await tester.pump();

      await tester.tap(find.byTooltip('Mute preview'));
      await tester.pump();
      expect(player().volume, 0);
      await tester.tap(find.byTooltip('Unmute preview'));
      await tester.pump();
      expect(player().volume, 100);

      await tester.tap(find.byKey(const ValueKey('snapshotButton')));
      await tester.pump();
      expect(h.controller.queue.jobs.single.kind, JobKind.snapshot);
      expect(find.textContaining('Snapshot at 00:02.000'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1)); // let the snackbar slide in
      await tester.tap(find.widgetWithText(SnackBarAction, 'Queue'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.queue);
    });

    testWidgets('keys: J/L, shift+arrows, Home/End, K; typing in a field is ignored', (tester) async {
      final s = await openEditor(tester);
      await s.seek(const Duration(seconds: 20));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 25));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 20));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 21));
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(s.position.value, Duration.zero);

      // Trimmed: Home/End jump to the in/out points.
      s.setIn(const Duration(seconds: 10));
      s.setOut(const Duration(seconds: 20));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 20));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(player().playing, isTrue);
      // An unbound key is not handled.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 10));
    });

    testWidgets('play outside the range starts at the in point; looping wraps at the out point', (tester) async {
      final s = await openEditor(tester);
      s.setIn(const Duration(seconds: 10));
      s.setOut(const Duration(seconds: 20));
      await s.seek(const Duration(seconds: 40));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('playPause')));
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 10));
      expect(player().playing, isTrue);
      player().seeks.clear();
      await player().seek(const Duration(seconds: 21)); // native reports passing the out point
      await tester.pump();
      expect(player().seeks.last, const Duration(seconds: 10));
    });

    testWidgets('the player fills a missing probe duration', (tester) async {
      final s = await openEditor(tester, name: 'silent.webm');
      expect(s.duration, Duration.zero);
      player().emitDuration(const Duration(seconds: 30));
      await tester.pump();
      expect(s.duration, const Duration(seconds: 30));
      expect(s.end, const Duration(seconds: 30));
    });

    testWidgets('trim fields: typed times commit, invalid text is flagged, reset trim', (tester) async {
      final s = await openEditor(tester);
      final inField = find.widgetWithText(TextField, '00:00.000');
      await tester.enterText(inField, '5.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(s.start, const Duration(milliseconds: 5500));
      expect(find.text('00:05.500'), findsOneWidget);

      final outField = find.widgetWithText(TextField, '01:00.000');
      await tester.enterText(outField, 'abc');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Invalid'), findsOneWidget);
      expect(s.end, const Duration(seconds: 60));

      // Tapping outside commits a field that still has focus.
      await tester.enterText(find.widgetWithText(TextField, '01:00.000'), '0:30');
      await tester.tapAt(const Offset(700, 120));
      await tester.pump();
      expect(s.end, const Duration(seconds: 30));

      await tester.tap(find.byTooltip('Reset trim'));
      await tester.pump();
      expect(s.start, Duration.zero);
      expect(s.end, const Duration(seconds: 60));
      expect(find.byTooltip('Reset trim'), findsNothing);
    });

    testWidgets('timeline handles move the in/out points', (tester) async {
      final s = await openEditor(tester);
      final strip = tester.getRect(find.byKey(const ValueKey('timelineStrip')));
      await tester.dragFrom(Offset(strip.left + 7, strip.center.dy), const Offset(120, 0));
      await tester.pump();
      expect(s.start, greaterThan(Duration.zero));
      await tester.dragFrom(Offset(strip.right - 7, strip.center.dy), const Offset(-120, 0));
      await tester.pump();
      expect(s.end, lessThan(const Duration(seconds: 60)));
    });

    testWidgets('Adjust: crop chips, drag the crop box, rotate, flip, height, fps, speed, audio, deinterlace, reset', (tester) async {
      final s = await openEditor(tester);
      await tab(tester, 'Adjust');
      await tester.tap(find.byKey(const ValueKey('cropSwitch')));
      await tester.pump();
      expect(s.exportEdit.crop, const CropRect(x: 0, y: 0, width: 1920, height: 1080));
      expect(find.byType(CropOverlay), findsOneWidget);
      for (final chip in ['16:9', '9:16', '4:3', '4:5', '21:9', '1:1']) {
        await tapVisible(tester, find.widgetWithText(ChoiceChip, chip));
      }
      expect(s.cropAspect, 1);
      await tapVisible(tester, find.widgetWithText(ChoiceChip, 'Free'));
      expect(s.cropAspect, isNull);
      expect(find.textContaining('Output: 1920×1080'), findsOneWidget);

      // Drag the top-left grip of the overlay inward.
      final box = tester.getRect(find.byType(CropOverlay));
      await tester.dragFrom(box.topLeft + const Offset(3, 3), const Offset(80, 60));
      await tester.pump();
      expect(s.crop!.x, greaterThan(0));
      expect(s.crop!.y, greaterThan(0));
      expect(s.validationErrors, isEmpty);

      await tapVisible(tester, find.text('Right'));
      expect(find.text('Rotated 90°'), findsOneWidget);
      await tapVisible(tester, find.text('Left'));
      await tapVisible(tester, find.text('Left'));
      expect(s.edit.rotation % 360, 270);
      await tapVisible(tester, find.text('Flip H'));
      await tapVisible(tester, find.text('Flip V'));
      expect(s.edit.flipH && s.edit.flipV, isTrue);

      await choose(tester, 'Original', '720p');
      expect(s.edit.scaleHeight, 720);
      await choose(tester, '720p', 'Original');
      expect(s.edit.scaleHeight, isNull);
      await choose(tester, 'Original', '30 fps', last: true);
      expect(s.edit.fps, 30);
      await choose(tester, '30 fps', 'Original', last: true);
      expect(s.edit.fps, isNull);

      await tapVisible(tester, find.widgetWithText(ChoiceChip, '2.0×'));
      expect(s.edit.speed, 2);
      final speed = find.byType(Slider).first;
      await tester.ensureVisible(speed);
      await tester.drag(speed, const Offset(-600, 0));
      await tester.pump();
      expect(s.edit.speed, 0.25);

      final volume = find.byType(Slider).at(1);
      await tester.ensureVisible(volume);
      await tester.drag(volume, const Offset(600, 0));
      await tester.pump();
      expect(s.edit.volume, 3);
      await tapVisible(tester, find.widgetWithText(FilterChip, 'Mute'));
      expect(s.edit.mute, isTrue);
      expect(tester.widget<Slider>(find.byType(Slider).at(1)).onChanged, isNull);

      await tapVisible(tester, find.text('Deinterlace'));
      expect(s.edit.deinterlace, isTrue);

      await tapVisible(tester, find.text('Reset adjustments'));
      expect(s.edit, isA<EditSpec>());
      expect(s.edit.speed, 1);
      expect(s.cropEnabled, isFalse);
      expect(s.exportEdit.crop, isNull);

      await tester.tap(find.byKey(const ValueKey('continueExport')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('exportClip')), findsOneWidget);
    });

    testWidgets('Export: summary lists every edit; export queues a convert job', (tester) async {
      final s = await openEditor(tester);
      s.applyEdit(
        const EditSpec(
          trim: TrimRange(Duration(seconds: 5), Duration(seconds: 15)),
          crop: CropRect(x: 0, y: 0, width: 1080, height: 1080),
          rotation: 90,
          flipH: true,
          flipV: true,
          scaleHeight: 720,
          fps: 30,
          speed: 2,
          volume: 0.5,
          deinterlace: true,
        ),
      );
      await tab(tester, 'Export');
      expect(s.cropAspect, 1, reason: 'a square crop selects the 1:1 chip');
      for (final part in [
        'Trim 00:05–00:15',
        'Crop 1080×1080',
        'Rotate 90°',
        'Flip H',
        'Flip V',
        '720p',
        '30 fps',
        '2.0× speed',
        'Volume 50%',
        'Deinterlace',
      ]) {
        expect(find.textContaining(part), findsOneWidget, reason: part);
      }
      expect(find.text('Export clip'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exportClip')));
      await tester.pump();
      final job = h.controller.queue.jobs.single;
      expect(job.kind, JobKind.convert);
      expect(find.textContaining('Exporting'), findsOneWidget);

      s.applyEdit(const EditSpec(mute: true));
      await tester.pump();
      expect(find.textContaining('Muted'), findsOneWidget);
      expect(find.text('Export video'), findsOneWidget);
      // Options changed in the export tab persist.
      await tester.ensureVisible(find.text(QualityMode.high.label));
      await tester.tap(find.text(QualityMode.high.label));
      await tester.pump();
      expect(h.controller.settings.convert.quality, QualityMode.high);
    });

    testWidgets('validation errors show a banner and disable every export action', (tester) async {
      final s = await openEditor(tester);
      s.applyEdit(EditSpec.empty.copyWith(fps: 500));
      await tester.pump();
      await tab(tester, 'Export');
      expect(find.textContaining('Frame rate must be between'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('exportClip'))).onPressed, isNull);
      await tab(tester, 'GIF');
      expect(find.textContaining('Frame rate must be between'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('createGif'))).onPressed, isNull);
      await tab(tester, 'Audio');
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('extractAudio'))).onPressed, isNull);
      // The assistant's export entry points refuse too.
      expect(() => s.exportGif(), throwsStateError);
      expect(() => s.extractAudio(AudioExportFormat.mp3), throwsStateError);
      expect(() => s.exportVideo(OutputContainer.mp4, QualityMode.high), throwsStateError);
      expect(h.controller.queue.jobs, isEmpty);
    });

    testWidgets('assistant entry points queue GIF, audio and snapshot jobs', (tester) async {
      final s = await openEditor(tester);
      expect(s.exportGif(fps: 12, width: 480), 'Added to the queue: GIF, 12 fps, 480 px wide');
      expect(s.extractAudio(AudioExportFormat.wav), 'Added to the queue: WAV (PCM) audio');
      expect(s.snapshot(const Duration(seconds: 3)), 'Added to the queue: snapshot at 00:03.000');
      expect(h.controller.queue.jobs.map((j) => j.kind), [JobKind.gif, JobKind.audio, JobKind.snapshot]);
      h.controller.updateSettings(h.controller.settings.copyWith(gif: const GifOptions(format: AnimatedFormat.webp)));
      expect(s.exportGif(width: -1), 'Added to the queue: WebP, 15 fps');
    });

    testWidgets('GIF tab: format, fps, width, colors, dither, loop, long-clip tip', (tester) async {
      await openEditor(tester);
      await tab(tester, 'GIF');
      expect(find.textContaining('Tip: GIFs over 30 s'), findsOneWidget, reason: 'the whole 60 s clip');
      await choose(tester, '640 px', '320 px');
      expect(h.controller.settings.gif.width, 320);
      await choose(tester, '256', '64');
      expect(h.controller.settings.gif.maxColors, 64);
      await choose(tester, GifDither.sierra2_4a.label, GifDither.bayer.label);
      expect(h.controller.settings.gif.dither, GifDither.bayer);
      await tapVisible(tester, find.text('Loop forever'));
      expect(h.controller.settings.gif.loop, isFalse);
      final fps = find.byType(Slider).first;
      await tester.ensureVisible(fps);
      await tester.drag(fps, const Offset(400, 0));
      await tester.pump();
      expect(h.controller.settings.gif.fps, 50);

      await tapVisible(tester, find.text('Animated WebP'));
      expect(h.controller.settings.gif.format, AnimatedFormat.webp);
      expect(find.text('Colors'), findsNothing);
      expect(find.text('Dithering'), findsNothing);
      expect(find.text('Create WebP'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('createGif')));
      await tester.pump();
      expect(h.controller.queue.jobs.single.outputPath, endsWith('.webp'));
      expect(find.textContaining('Creating'), findsOneWidget);
    });

    testWidgets('Snapshot tab: format, edits switch, frame sequence and recent snapshots', (tester) async {
      final s = await openEditor(tester);
      await tab(tester, 'Snapshot');
      await choose(tester, SnapshotFormat.png.label, SnapshotFormat.jpg.label);
      expect(h.controller.settings.snapshotFormat, SnapshotFormat.jpg);
      await tapVisible(tester, find.text('Apply crop / rotate / flip'));
      expect(s.snapshotApplyEdits, isFalse);
      final every = find.byType(Slider).first;
      await tester.ensureVisible(every);
      await tester.drag(every, const Offset(-600, 0));
      await tester.pump();
      expect(s.frameEverySeconds, 0.1);
      expect(find.textContaining('every 0.10 s'), findsOneWidget);
      expect(find.text('≈ 600 images'), findsOneWidget);
      await tapVisible(tester, find.text('Export frames'));
      expect(h.controller.queue.jobs.single.kind, JobKind.frames);
      expect(find.textContaining('Exporting frames to'), findsOneWidget);

      // Recent snapshots: running (spinner), failed (error icon), done (opens).
      await tester.tap(find.byKey(const ValueKey('captureFrame')));
      await tester.pump();
      final path = h.controller.items.single.path;
      final failed = h.job(kind: JobKind.snapshot, status: JobStatus.failed, message: 'Could not decode', input: path);
      final done = h.job(kind: JobKind.snapshot, status: JobStatus.done, input: path, output: '${h.tmp.path}\\shot.png');
      File(done.outputPath).writeAsBytesSync([0]);
      final doneMissing = h.job(kind: JobKind.snapshot, status: JobStatus.done, input: path, output: '${h.tmp.path}\\gone.png');
      h.controller.queue.addAll([failed, done, doneMissing]);
      await tester.pump();
      expect(find.text('Recent snapshots'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      await tester.ensureVisible(find.byTooltip('Open shot.png'));
      await tester.pump();
      await tester.tap(find.byTooltip('Open shot.png'));
      await tester.pump();
      expect(h.engine!.opened, [done.outputPath]);
    });

    // Regression: the grid did not listen to the queue (the controller does
    // not forward queue changes), so captures appeared only after an
    // unrelated rebuild and never turned from a spinner into a thumbnail.
    testWidgets('Recent snapshots update live: capture shows a spinner, done shows the image', (tester) async {
      await openEditor(tester);
      await tab(tester, 'Snapshot');
      expect(find.text('Recent snapshots'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('captureFrame')));
      await tester.pump();
      expect(find.text('Recent snapshots'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await h.drain(tester);
      await tester.pump();
      expect(h.controller.queue.jobs.single.status, JobStatus.done);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Image), findsWidgets);
    });

    testWidgets('Audio tab: format and bitrate; lossless formats have no bitrate; extract queues a job', (tester) async {
      await openEditor(tester);
      await tab(tester, 'Audio');
      await choose(tester, '192 kbps', '256 kbps');
      expect(h.controller.settings.audioBitrateKbps, 256);
      await choose(tester, AudioExportFormat.mp3.label, AudioExportFormat.flac.label);
      expect(h.controller.settings.audioFormat, AudioExportFormat.flac);
      expect(tester.widget<DropdownButton<int>>(find.byType(DropdownButton<int>)).onChanged, isNull);
      await tester.tap(find.byKey(const ValueKey('extractAudio')));
      await tester.pump();
      expect(h.controller.queue.jobs.single.kind, JobKind.audio);
      expect(find.textContaining('Extracting audio'), findsOneWidget);
    });

    testWidgets('Audio tab for a video without sound', (tester) async {
      await openEditor(tester, name: 'silent.webm');
      await tab(tester, 'Audio');
      expect(find.text('No audio track'), findsOneWidget);
      expect(find.byKey(const ValueKey('extractAudio')), findsNothing);
    });

    testWidgets('clicking the preview area takes keyboard focus back', (tester) async {
      final s = await openEditor(tester);
      await tester.tap(find.text('Set in (I)'));
      await tester.pump();
      await tester.tapAt(tester.getTopLeft(find.byKey(const ValueKey('transportPill'))) - const Offset(40, -10));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(s.position.value, const Duration(seconds: 5));
    });

    testWidgets('dark theme renders the editor tabs', (tester) async {
      h.controller.updateSettings(h.controller.settings.copyWith(themeMode: ThemeMode.dark));
      final s = await openEditor(tester);
      s.applyEdit(EditSpec.empty.copyWith(fps: 500));
      await tester.pump();
      for (final t in ['Adjust', 'Export', 'GIF', 'Snapshot', 'Audio']) {
        await tab(tester, t);
      }
      expect(find.textContaining('Frame rate must be between'), findsNothing, reason: 'audio tab has no banner');
      expect(Theme.of(tester.element(find.byType(EditorView))).brightness, Brightness.dark);
    });
  });

  group('phone', () {
    testWidgets('compact trim row: set in/out here, typed times, reset', (tester) async {
      final s = await openEditor(tester, size: phoneSize);
      await tab(tester, 'Adjust');
      await s.seek(const Duration(seconds: 4));
      await tester.tap(find.byTooltip('Set in here'));
      await tester.pump();
      expect(s.start, const Duration(seconds: 4));
      await s.seek(const Duration(seconds: 9));
      await tester.tap(find.byTooltip('Set out here'));
      await tester.pump();
      expect(s.end, const Duration(seconds: 9));
      expect(find.text('Reset'), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(s.end, const Duration(seconds: 60));
    });

    testWidgets('compact timeline drags and the pinned audio action', (tester) async {
      final s = await openEditor(tester, size: phoneSize);
      await tab(tester, 'Audio');
      final strip = tester.getRect(find.byKey(const ValueKey('timelineStrip')));
      await tester.dragFrom(Offset(strip.left + 7, strip.center.dy), const Offset(60, 0));
      await tester.pump();
      await tester.dragFrom(Offset(strip.right - 7, strip.center.dy), const Offset(-60, 0));
      await tester.pump();
      expect(s.isTrimmed, isTrue);
      await tester.tap(find.byKey(const ValueKey('extractAudio')));
      await tester.pump();
      expect(h.controller.queue.jobs.single.kind, JobKind.audio);
      expect(h.controller.queue.jobs.single.expectedDuration, lessThan(const Duration(seconds: 60)));
    });

    testWidgets('snapshot tab primary action captures the frame', (tester) async {
      await openEditor(tester, size: phoneSize);
      await tab(tester, 'Snapshot');
      await tester.tap(find.byKey(const ValueKey('captureFrame')));
      await tester.pump();
      expect(h.controller.queue.jobs.single.kind, JobKind.snapshot);
    });
  });
}
