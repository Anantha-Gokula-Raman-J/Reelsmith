// Renders the reference screenshots in docs/screenshots/ with real fonts.
//
//   flutter test tool/screenshots/screenshots_test.dart
//
// Lives outside test/ on purpose: it needs local fonts (Windows Segoe UI and
// Flutter's bundled MaterialIcons) and writes files. Sample names only; posters
// and video frames are generated gradients, no personal paths appear.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/editor/editor_page.dart';

import '../../test/support/fakes.dart';

const _names = [
  'Holiday in Kyoto 4K.mp4',
  'Drone sunrise.mov',
  'Interview take 3.mkv',
  'Screen recording 2026-11-20.mp4',
  'Product demo.mp4',
  'Beach sunset.mp4',
];
const _hues = [18.0, 205.0, 280.0, 140.0, 40.0, 330.0];

/// Shows a generated "frame" instead of black so the stage reads like video.
class _FramePlayer extends FakePreviewPlayer {
  _FramePlayer(this.frame);
  final String frame;
  @override
  Widget buildView(BuildContext context, {BoxFit fit = BoxFit.contain}) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: Image.file(File(frame), fit: fit, width: double.infinity, height: double.infinity),
    ),
  );
}

Future<void> _loadFonts() async {
  final segoe = FontLoader('Segoe UI');
  for (final f in ['segoeui.ttf', 'seguisb.ttf', 'segoeuib.ttf']) {
    segoe.addFont(File('C:/Windows/Fonts/$f').readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await segoe.load();
  final flutterRoot = File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final icons = FontLoader('MaterialIcons')
    ..addFont(File('$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf').readAsBytes().then((b) => ByteData.sublistView(b)));
  await icons.load();
}

Future<String> _gradient(String path, double hue, {int w = 640, int h = 360}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  final a = HSLColor.fromAHSL(1, hue, .55, .32).toColor();
  final b = HSLColor.fromAHSL(1, (hue + 40) % 360, .65, .62).toColor();
  canvas.drawRect(rect, Paint()..shader = ui.Gradient.linear(rect.bottomLeft, rect.topRight, [a, b]));
  // A soft "sun" and horizon so it reads as a scene.
  canvas.drawCircle(Offset(w * .68, h * .38), h * .16, Paint()..color = Colors.white.withValues(alpha: .55));
  final hill = Path()..moveTo(0, h * .78);
  for (var x = 0; x <= w; x += 8) {
    hill.lineTo(x.toDouble(), h * .74 + math.sin(x / w * math.pi * 2.4 + hue) * h * .05);
  }
  hill
    ..lineTo(w.toDouble(), h.toDouble())
    ..lineTo(0, h.toDouble())
    ..close();
  canvas.drawPath(hill, Paint()..color = Colors.black.withValues(alpha: .35));
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(png!.buffer.asUint8List());
  return path;
}

void main() {
  late Directory tmp;
  late AppController controller;
  late List<String> posters;
  final out = Directory('docs/screenshots');

  setUpAll(_loadFonts);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('reelsmith_shots_');
    controller =
        AppController(
            queue: JobQueue(FakeExecutor()..hold = true, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 95, size: 52428800)),
          )
          ..toolStatus = ToolStatus.ready
          ..toolMessage = 'FFmpeg 7.1 · NVENC';
  });

  tearDown(() {
    controller.queue.cancelAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> setUpApp(WidgetTester tester, Size size, ThemeMode mode, {int items = 4, AiServices? ai}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      posters = [for (var i = 0; i < _names.length; i++) await _gradient('${tmp.path}\\poster$i.png', _hues[i])];
      final paths = [
        for (final n in _names.take(items)) (File('${tmp.path}\\$n')..writeAsBytesSync([0])).path,
      ];
      await controller.addPaths(paths);
    });
    for (var i = 0; i < controller.items.length; i++) {
      controller.items[i].poster = posters[i];
    }
    controller.updateSettings(controller.settings.copyWith(themeMode: mode));
    // Decode every poster now, in real async: images the build resolves
    // later come synchronously from the cache (same FileImage keys).
    await tester.runAsync(() async {
      final logo = Completer<void>();
      const AssetImage('assets/branding/reelsmith_icon.png')
          .resolve(const ImageConfiguration(devicePixelRatio: 1))
          .addListener(ImageStreamListener((_, _) => logo.isCompleted ? null : logo.complete(), onError: (_, _) => logo.complete()));
      await logo.future;
      for (final p in posters) {
        final done = Completer<void>();
        FileImage(File(p)).resolve(ImageConfiguration.empty).addListener(ImageStreamListener((_, _) => done.isCompleted ? null : done.complete()));
        await done.future;
      }
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: ReelsmithApp(controller: controller, ai: ai, playerFactory: () => _FramePlayer(posters[1])),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
    await tester.runAsync(() async {
      final img = await boundary.toImage();
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      out.createSync(recursive: true);
      await File('${out.path}/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> openPlayer(WidgetTester tester) async {
    controller.openInPlayer(controller.items[1]);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    final m = mode.name;
    testWidgets('desktop media $m', (tester) async {
      await setUpApp(tester, const Size(1440, 920), mode, items: 6);
      controller.toggleSelected(controller.items[3], false);
      await tester.pump();
      await shoot(tester, 'desktop-media-$m');
    });

    testWidgets('desktop player $m', (tester) async {
      await setUpApp(tester, const Size(1440, 920), mode);
      await openPlayer(tester);
      await shoot(tester, 'desktop-player-$m');
    });

    testWidgets('desktop editor $m', (tester) async {
      await setUpApp(tester, const Size(1440, 920), mode);
      controller.openInEditor(controller.items[1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final s = tester.state<EditorViewState>(find.byType(EditorView));
      s.thumbs = [for (var i = 0; i < 14; i++) posters[i % posters.length]];
      s.setIn(const Duration(seconds: 12));
      s.setOut(const Duration(seconds: 58));
      await s.seek(const Duration(seconds: 31));
      await tester.pump();
      await shoot(tester, 'desktop-editor-$m');
    });

    testWidgets('phone media $m', (tester) async {
      await setUpApp(tester, const Size(412, 915), mode);
      controller.toggleSelected(controller.items[2], false);
      await tester.pump();
      await shoot(tester, 'phone-media-$m');
    });

    testWidgets('phone player $m', (tester) async {
      await setUpApp(tester, const Size(412, 915), mode);
      await openPlayer(tester);
      await shoot(tester, 'phone-player-$m');
    });

    testWidgets('phone editor $m', (tester) async {
      await setUpApp(tester, const Size(412, 915), mode);
      controller.openInEditor(controller.items[1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final s = tester.state<EditorViewState>(find.byType(EditorView));
      s.thumbs = [for (var i = 0; i < 14; i++) posters[i % posters.length]];
      s.setIn(const Duration(seconds: 12));
      s.setOut(const Duration(seconds: 58));
      await tester.pump();
      await shoot(tester, 'phone-editor-$m');
    });
  }

  /// Editor with the AI tab and a short scripted (on-device) conversation.
  Future<void> aiConversation(WidgetTester tester) async {
    controller.openInEditor(controller.items[1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final s = tester.state<EditorViewState>(find.byType(EditorView));
    s.thumbs = [for (var i = 0; i < 14; i++) posters[i % posters.length]];
    await s.seek(const Duration(seconds: 6));
    await s.assistant.send('Trim to the first 15 seconds and make it vertical for Reels');
    await tester.pump();
    await s.assistant.send('Speed up 2x');
    await tester.pump();
  }

  testWidgets('desktop editor ai light', (tester) async {
    await setUpApp(tester, const Size(1440, 920), ThemeMode.light);
    await aiConversation(tester);
    await shoot(tester, 'desktop-editor-ai');
  });

  testWidgets('phone editor ai dark', (tester) async {
    await setUpApp(tester, const Size(412, 915), ThemeMode.dark);
    await aiConversation(tester);
    await shoot(tester, 'phone-editor-ai');
  });

  testWidgets('desktop settings ai', (tester) async {
    final secrets = MemorySecretStore({SecretStore.apiKeyName(AiMode.anthropic): 'sample'});
    await setUpApp(tester, const Size(1440, 920), ThemeMode.light, ai: AiServices(secrets: secrets));
    controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.anthropic));
    controller.openAiSettings();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await shoot(tester, 'desktop-settings-ai');
  });

  testWidgets('desktop queue light', (tester) async {
    await setUpApp(tester, const Size(1440, 920), ThemeMode.light);
    controller.convert(controller.items);
    controller.go(AppPage.queue);
    await tester.pump();
    await shoot(tester, 'desktop-queue-light');
  });

  testWidgets('desktop settings dark', (tester) async {
    await setUpApp(tester, const Size(1440, 920), ThemeMode.dark);
    controller.go(AppPage.settings);
    await tester.pump();
    await shoot(tester, 'desktop-settings-dark');
  });
}
