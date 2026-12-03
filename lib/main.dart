import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/app_controller.dart';
import 'app/theme.dart';
import 'core/ai/ai.dart';
import 'core/engine/ffmpeg_engine.dart';
import 'core/ffmpeg/ffmpeg_runner.dart';
import 'core/ffmpeg/toolchain.dart';
import 'core/jobs/job.dart';
import 'core/jobs/job_queue.dart';
import 'core/settings/app_settings.dart';
import 'core/util/path_utils.dart';
import 'features/editor/preview_player.dart';
import 'platform/android/android_engine.dart';
import 'platform/android/android_preview_player.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) return _mainAndroid();
  return _mainWindows(args);
}

/// Android: Media3 engine + ExoPlayer preview, edge-to-edge, phone layout.
Future<void> _mainAndroid() async {
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final store = SettingsStore(joinPath(await AndroidEngine.filesDir(), 'settings.json'));
  final queue = JobQueue(AndroidMediaExecutor());
  final controller = AppController(queue: queue, store: store, engineLoader: (_) => AndroidEngine.create());
  _wireQueueFeedback(controller);
  runApp(
    ReelsmithApp(
      controller: controller,
      playerFactory: AndroidPreviewPlayer.new,
      ai: AiServices(secrets: SecureSecretStore()),
    ),
  );
  await controller.init();
  // "Share to" Reelsmith adds videos to the library; "Open with" plays them.
  await AndroidEngine.listenShared(
    (uris) => controller.addPaths(uris),
    onView: (uris) async {
      await controller.addPaths(uris.skip(1));
      await controller.playPath(uris.first);
    },
  );
}

/// Windows: bundled FFmpeg, libmpv preview, window manager, taskbar progress.
Future<void> _mainWindows(List<String> args) async {
  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(const WindowOptions(title: Brand.name, size: Size(1360, 860), minimumSize: Size(1040, 680), center: true), () async {
    await windowManager.show();
    await windowManager.focus();
  });

  final store = SettingsStore(joinPath(FfmpegToolchain.appDataDir(), 'settings.json'));
  // Executor is replaced with the real ffmpeg path once the engine is ready.
  final queue = JobQueue(ProcessFfmpegExecutor('ffmpeg'));
  final controller = AppController(
    queue: queue,
    store: store,
    engineLoader: (status) => FfmpegEngine.create(onStatus: status),
  );

  _wireQueueFeedback(controller);
  _wireTaskbarProgress(queue);
  // Windows does not kill child processes with their parent: intercept close
  // so running ffmpeg instances are cancelled (and partial files removed).
  await windowManager.setPreventClose(true);
  windowManager.addListener(_CloseGuard(controller));

  runApp(
    ReelsmithApp(
      controller: controller,
      playerFactory: MediaKitPreviewPlayer.new,
      ai: AiServices(secrets: SecureSecretStore()),
    ),
  );

  await controller.init();
  // "Open with Reelsmith" (one file) plays it; several files / folders are
  // added to the library.
  final initial = args.where((a) => !a.startsWith('-')).toList();
  if (initial.isNotEmpty && controller.toolStatus == ToolStatus.ready) {
    unawaited(initial.length == 1 && File(initial.single).existsSync() ? controller.playPath(initial.single) : controller.addPaths(initial));
  }
}

void _wireTaskbarProgress(JobQueue queue) {
  var lastBusy = false;
  queue.addListener(() {
    final busy = queue.isBusy;
    if (busy) {
      unawaited(windowManager.setProgressBar(queue.stats.overall.clamp(0.01, 1.0)));
    } else if (lastBusy) {
      unawaited(windowManager.setProgressBar(-1));
    }
    lastBusy = busy;
  });
}

/// Completion snackbar and "open folder when done" (both platforms).
void _wireQueueFeedback(AppController controller) {
  final queue = controller.queue;
  queue.onQueueDrained = (stats) {
    final finished = queue.jobs.where((j) => j.status.isFinished).toList();
    if (finished.isEmpty) return;
    final lastDone = finished.lastWhere((j) => j.status == JobStatus.done, orElse: () => finished.last);
    int count(JobStatus s) => queue.jobs.where((j) => j.status == s).length;
    final parts = [
      '${count(JobStatus.done)} done',
      if (count(JobStatus.skipped) > 0) '${count(JobStatus.skipped)} skipped',
      if (count(JobStatus.failed) > 0) '${count(JobStatus.failed)} failed',
      if (count(JobStatus.cancelled) > 0) '${count(JobStatus.cancelled)} cancelled',
    ];
    final text = stats.total == 1
        ? (lastDone.status == JobStatus.done ? 'Finished: ${fileName(lastDone.outputPath)}' : '${lastDone.title}: ${lastDone.message}')
        : 'Queue finished — ${parts.join(', ')}';
    final canReveal = controller.caps.revealInFolder;
    messengerKey.currentState?.showSnackBar(
      SnackBar(
        persist: false,
        content: Text(text),
        duration: const Duration(seconds: 6),
        action: lastDone.status == JobStatus.done
            ? SnackBarAction(
                label: canReveal ? 'Show in folder' : 'Open',
                onPressed: () => canReveal ? controller.revealOutput(lastDone.outputPath) : controller.openOutput(lastDone.outputPath),
              )
            : null,
      ),
    );
    if (canReveal && controller.settings.openFolderWhenDone && lastDone.status == JobStatus.done) {
      unawaited(controller.revealOutput(lastDone.outputPath));
    }
    if (Platform.isWindows) unawaited(windowManager.setProgressBar(-1));
  };
}

class _CloseGuard with WindowListener {
  _CloseGuard(this.controller);
  final AppController controller;
  bool _closing = false;

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    final queue = controller.queue;
    if (queue.isBusy) {
      final ctx = navigatorKey.currentContext;
      final running = queue.jobs.where((j) => j.status.isActive).length;
      final quit = ctx == null
          ? true
          : await showDialog<bool>(
                  context: ctx,
                  builder: (c) => AlertDialog(
                    icon: const Icon(Icons.warning_amber_rounded),
                    title: const Text('Quit Reelsmith?'),
                    content: Text('$running job${running == 1 ? ' is' : 's are'} still running or queued. Quitting cancels them and removes unfinished files.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep working')),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel jobs & quit')),
                    ],
                  ),
                ) ??
                false;
      if (!quit) return;
      _closing = true;
      queue.cancelAll();
      // Give the queue a moment to kill processes and delete partial outputs.
      for (var i = 0; i < 40 && queue.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    _closing = true;
    await windowManager.setProgressBar(-1);
    await windowManager.destroy();
  }
}
