import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/engine/android_task_builder.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';

import '../../support/fakes.dart';

const desktopSize = Size(1440, 920);
const phoneSize = Size(412, 915);

/// System file picker stand-in (the shell's Add files / Add folder and the
/// Settings "Choose…" output folder).
class FakeFilePicker extends FilePicker {
  List<String>? files;
  String? folder;
  int pickCalls = 0;
  int folderCalls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    pickCalls++;
    final f = files;
    if (f == null) return null;
    return FilePickerResult([for (final p in f) PlatformFile(path: p, name: p.split('\\').last, size: 1)]);
  }

  @override
  Future<String?> getDirectoryPath({String? dialogTitle, bool lockParentWindow = false, String? initialDirectory}) async {
    folderCalls++;
    return folder;
  }
}

/// FFmpeg-like engine where every GPU encoder passed detection.
class GpuFakeEngine extends FakeEngine {
  GpuFakeEngine({super.executor});
  int redetects = 0;
  @override
  bool isAvailable(VideoCodec codec, EncoderBackend backend) => caps.codecs.contains(codec) && codec != VideoCodec.vp9;
  @override
  bool get anyHardware => true;
  @override
  Future<void> redetect() async => redetects++;
}

/// One app under test: temp dir, held executor, controller, optional engine.
class Harness {
  Harness({bool android = false, bool gpu = false, bool attachEngine = true, String Function(String path)? probeJson}) {
    tmp = Directory.systemTemp.createTempSync('reelsmith_cov_');
    exec = FakeExecutor()..hold = true;
    controller = AppController(
      queue: JobQueue(exec, notifyInterval: Duration.zero),
      store: SettingsStore('${tmp.path}\\settings.json'),
      prober: (path) async {
        final gate = probeGate;
        if (gate != null) await gate.future;
        if (path.contains('broken')) throw StateError('Invalid data found when processing input');
        return MediaInfo.parse(path, probeJson?.call(path) ?? Fixtures.mp4H264(duration: 60));
      },
    );
    if (attachEngine) {
      engine = android
          ? FakeEngine(
              caps: FakeEngine.androidCaps(),
              outputRoots: OutputRoots(videos: '${tmp.path}\\Movies', pictures: '${tmp.path}\\Pictures', music: '${tmp.path}\\Music'),
              executor: exec,
              commands: const AndroidTaskBuilder(),
            )
          : gpu
          ? GpuFakeEngine(executor: exec)
          : FakeEngine(executor: exec);
      controller.attachEngine(engine!);
    } else {
      controller
        ..toolStatus = ToolStatus.ready
        ..toolMessage = 'FFmpeg test';
    }
  }

  late final Directory tmp;
  late final FakeExecutor exec;
  late final AppController controller;

  /// When set, probes wait for it (shows the "Reading media info…" state).
  Completer<void>? probeGate;
  FakeEngine? engine;
  final players = <FakePreviewPlayer>[];

  void dispose() {
    controller.queue.cancelAll();
    exec.releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  }

  String touch(String name) => (File('${tmp.path}\\$name')..writeAsBytesSync([0])).path;

  Future<void> pump(WidgetTester tester, {Size size = desktopSize}) async {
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

  Future<void> addFiles(WidgetTester tester, List<String> names) async {
    await tester.runAsync(() => controller.addPaths(names.map(touch)));
    await tester.pump();
  }

  /// Lets the held executor finish every job.
  Future<void> drain(WidgetTester tester) async {
    exec.hold = false;
    exec.releaseAll();
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && controller.queue.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
  }

  var _id = 0;

  /// A job added straight to the queue in [status] (not run unless queued).
  Job job({
    JobKind kind = JobKind.convert,
    JobStatus status = JobStatus.done,
    String? output,
    String message = '',
    bool runnable = true,
    String title = 'clip.mp4',
    String subtitle = '',
    String? input,
  }) {
    _id++;
    final j = Job(
      id: 'cov$_id',
      kind: kind,
      title: title,
      subtitle: subtitle,
      inputPaths: [input ?? '${tmp.path}\\in$_id.mp4'],
      outputPath: output ?? '${tmp.path}\\out$_id.mp4',
      command: BuiltCommand(args: runnable ? ['-i', 'x', '${tmp.path}\\out$_id.mp4'] : const [], expectedDuration: const Duration(seconds: 10)),
      sourceSize: 1000,
      status: status,
      message: message,
    );
    return j;
  }
}

/// Selects [label] from the open/closed dropdown whose current text is [current].
Future<void> pickChoice(WidgetTester tester, String current, String label) async {
  final f = find.text(current);
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Sends a desktop_drop platform event (Windows drag & drop).
Future<void> sendDrop(WidgetTester tester, String method, Object args) async {
  await tester.runAsync(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'desktop_drop',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    ),
  );
}

/// Waits (real time) for the controller's probes to finish.
Future<void> settleProbes(WidgetTester tester, AppController c) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 100 && c.items.any((i) => i.probing); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });
  await tester.pump();
}

ConvertOptions convertOf(AppController c) => c.settings.convert;
