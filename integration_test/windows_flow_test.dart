// UI-driven end-to-end flow on Windows: the real app shell, the bundled FFmpeg
// engine, the media_kit (libmpv) preview and the AI assistant (on-device mode,
// so nothing leaves the machine and no key is needed).
//
//   flutter test integration_test\windows_flow_test.dart -d windows
//
// Keys go to an in-memory store here so the test never touches the user's
// Windows Credential Manager.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/engine/ffmpeg_engine.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/editor/editor_page.dart';
import 'package:reelsmith/features/editor/preview_player.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() {
    MediaKit.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('reelsmith_win_e2e_');
  });
  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpUntil(WidgetTester tester, bool Function() done, {Duration timeout = const Duration(minutes: 2)}) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  testWidgets('Windows: FFmpeg engine + libmpv preview + AI chat edit → export', (tester) async {
    final controller = AppController(
      queue: JobQueue(ProcessFfmpegExecutor('ffmpeg')),
      store: SettingsStore('${tmp.path}\\settings.json'),
      engineLoader: (status) => FfmpegEngine.create(onStatus: status),
    );
    await tester.pumpWidget(
      ReelsmithApp(
        controller: controller,
        playerFactory: MediaKitPreviewPlayer.new,
        ai: AiServices(secrets: MemorySecretStore()),
      ),
    );
    await controller.init();
    await tester.pumpAndSettle();
    expect(controller.toolStatus, ToolStatus.ready, reason: controller.toolMessage);
    expect(controller.settings.aiEffectiveMode.name, 'offline');

    // An 8 s 1280x720 clip with audio, made by the bundled ffmpeg.
    final ffmpeg = (controller.engine! as FfmpegEngine).toolchain.ffmpegPath;
    final clip = '${tmp.path}\\Sample clip.mp4';
    final gen = await Process.run(ffmpeg, [
      '-y', '-f', 'lavfi', '-i', 'testsrc2=size=1280x720:rate=30:duration=8', //
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=8',
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', clip,
    ]);
    expect(gen.exitCode, 0, reason: '${gen.stderr}');

    await controller.addPaths([clip]);
    await pumpUntil(tester, () => controller.items.every((i) => !i.probing));
    controller.openInEditor(controller.items.single);
    await pumpUntil(tester, () => find.byKey(const ValueKey('aiInput')).evaluate().isNotEmpty, timeout: const Duration(seconds: 20));
    final s = tester.state<EditorViewState>(find.byType(EditorView));

    // Real libmpv playback advances.
    await tester.tap(find.byKey(const ValueKey('playPause')));
    await pumpUntil(tester, () => s.position.value > const Duration(milliseconds: 700), timeout: const Duration(seconds: 15));
    expect(s.position.value, greaterThan(const Duration(milliseconds: 700)), reason: 'media_kit playback advances');
    await tester.tap(find.byKey(const ValueKey('playPause')));
    await tester.pump(const Duration(milliseconds: 300));

    // Chat request → on-device planner → validated tool calls → editor state → FFmpeg job.
    await tester.enterText(find.byKey(const ValueKey('aiInput')), 'trim from 0:01 to 0:05, speed up 2x and export as mp4');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('aiSend')));
    await pumpUntil(
      tester,
      () => controller.queue.jobs.isNotEmpty && find.byKey(const ValueKey('aiWorking')).evaluate().isEmpty,
      timeout: const Duration(seconds: 30),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.state.edit.trim?.start, const Duration(seconds: 1));
    expect(s.state.edit.trim?.end, const Duration(seconds: 5));
    expect(s.state.edit.speed, 2.0);
    expect(find.byKey(const ValueKey('aiReviewBar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('aiAccept')));
    await tester.pump();

    final job = controller.queue.jobs.single;
    await pumpUntil(tester, () => !controller.queue.isBusy);
    expect(job.status, JobStatus.done, reason: '${job.title}: ${job.message}\n${job.log.join('\n')}');
    final out = await controller.engine!.probe(job.outputPath);
    expect(out.duration.inMilliseconds, closeTo(2000, 250));
    expect(out.hasVideo, isTrue);
    expect(out.audioStreams, isNotEmpty);
  });
}
