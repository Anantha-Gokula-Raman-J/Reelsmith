import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/theme.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/features/convert/convert_options_panel.dart';

import '../support/fakes.dart';
import 'support/coverage_harness.dart';

/// ConvertOptionsPanel: every control the panel exposes, filtered by the
/// engine's capabilities (FFmpeg, FFmpeg with GPUs, Android/Media3).
void main() {
  late Harness h;
  late ConvertOptions opts;

  tearDown(() => h.dispose());

  Future<void> pumpPanel(WidgetTester tester, {ConvertOptions? start, bool trimmed = false, bool hasEdits = false, Size size = desktopSize}) async {
    opts = h.controller.caps.sanitize(start ?? h.controller.settings.convert);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        controller: h.controller,
        playerFactory: FakePreviewPlayer.new,
        aiServices: AiServices(secrets: MemorySecretStore()),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  child: StatefulBuilder(
                    builder: (context, set) => ConvertOptionsPanel(options: opts, trimmed: trimmed, hasEdits: hasEdits, onChanged: (o) => set(() => opts = o)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.pump();
    await tester.tap(find.text(text).first);
    await tester.pump();
  }

  group('FFmpeg engine', () {
    setUp(() => h = Harness());

    testWidgets('offers every quality tier, all formats and the CPU encoder controls', (tester) async {
      await pumpPanel(tester);
      for (final q in QualityMode.values) {
        expect(find.text(q.label), findsOneWidget);
      }
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.text('Encoder'), findsOneWidget);
      expect(find.text('Speed'), findsOneWidget);
      expect(find.text('10-bit color'), findsOneWidget);
      expect(find.text('Keep subtitles'), findsOneWidget);
      expect(find.text('Keep metadata & chapters'), findsOneWidget);
      expect(find.text('Keep original if not smaller'), findsOneWidget);
      expect(find.textContaining('hardware encoder (MediaCodec)'), findsNothing);
    });

    testWidgets('custom quality shows a CRF slider whose range follows the codec', (tester) async {
      await pumpPanel(tester);
      await tapText(tester, QualityMode.custom.label);
      expect(opts.quality, QualityMode.custom);
      expect(find.textContaining('Constant quality: 23'), findsOneWidget);
      expect(tester.widget<Slider>(find.byType(Slider)).max, 51);

      await tester.drag(find.byType(Slider), const Offset(-400, 0));
      await tester.pump();
      expect(opts.customQuality, 0);
      expect(find.textContaining('Constant quality: 0'), findsOneWidget);

      await pickChoice(tester, 'H.265 / HEVC', 'AV1');
      expect(opts.codec, VideoCodec.av1);
      expect(tester.widget<Slider>(find.byType(Slider)).max, 63);
    });

    testWidgets('target size takes positive numbers only', (tester) async {
      await pumpPanel(tester);
      await tapText(tester, QualityMode.targetSize.label);
      expect(opts.quality, QualityMode.targetSize);
      final field = find.byKey(const ValueKey('targetSize'));
      expect(field, findsOneWidget);
      expect(find.text('25'), findsOneWidget);
      await tester.enterText(field, '80.5');
      await tester.pump();
      expect(opts.targetSizeMb, 80.5);
      await tester.enterText(field, '0');
      await tester.pump();
      expect(opts.targetSizeMb, 80.5, reason: 'zero is not committed');
      await tester.enterText(field, '');
      await tester.pump();
      expect(opts.targetSizeMb, 80.5);
    });

    testWidgets('format change re-picks a legal codec; illegal codecs are disabled', (tester) async {
      await pumpPanel(tester);
      await pickChoice(tester, 'MP4', 'WebM');
      expect(opts.container, OutputContainer.webm);
      expect(OutputContainer.webm.supportedCodecs, contains(opts.codec));
      await pickChoice(tester, 'WebM', 'MKV');
      expect(opts.container, OutputContainer.mkv);
    });

    testWidgets('stream copy hides the encoder and explains keyframe cuts when trimmed', (tester) async {
      await pumpPanel(tester, start: const ConvertOptions(quality: QualityMode.lossless), trimmed: true);
      expect(find.textContaining('Cuts snap to the nearest keyframe'), findsOneWidget);
      expect(find.text('Encoder'), findsNothing);
      expect(find.text('Keep original if not smaller'), findsNothing);
      expect(find.text('10-bit color'), findsNothing);
      final codec = tester.widget<DropdownButton<VideoCodec>>(find.byType(DropdownButton<VideoCodec>));
      expect(codec.onChanged, isNull, reason: 'codec is fixed while stream copying');
    });

    testWidgets('stream copy without a trim says only the container changes', (tester) async {
      await pumpPanel(tester, start: const ConvertOptions(quality: QualityMode.lossless));
      expect(find.textContaining('only the container changes'), findsOneWidget);
    });

    testWidgets('stream copy is disabled while crop/rotate/speed edits are set', (tester) async {
      await pumpPanel(tester, hasEdits: true);
      expect(find.text('Not available with crop/rotate/speed edits'), findsOneWidget);
      await tapText(tester, QualityMode.lossless.label);
      expect(opts.quality, QualityMode.visuallyLossless);
    });

    testWidgets('encoder without detected GPUs marks them n/a; speed preset and audio choices apply', (tester) async {
      await pumpPanel(tester);
      await tester.ensureVisible(find.text('CPU'));
      await tester.tap(find.text('CPU'));
      await tester.pumpAndSettle();
      expect(find.text('NVIDIA GPU (n/a)'), findsWidgets);
      await tester.tap(find.text('CPU').last);
      await tester.pumpAndSettle();

      await pickChoice(tester, 'Slow (smaller)', 'Fastest');
      expect(opts.cpuPreset, 'ultrafast');
      for (final (from, to, preset) in [
        ('Fastest', 'Very fast', 'veryfast'),
        ('Very fast', 'Faster', 'faster'),
        ('Faster', 'Fast', 'fast'),
        ('Fast', 'Medium', 'medium'),
        ('Medium', 'Slower', 'slower'),
        ('Slower', 'Slowest (smallest)', 'veryslow'),
      ]) {
        await pickChoice(tester, from, to);
        expect(opts.cpuPreset, preset);
      }

      await pickChoice(tester, '192 kbps', '320 kbps');
      expect(opts.audioBitrateKbps, 320);
      await pickChoice(tester, AudioMode.auto.label, AudioMode.none.label);
      expect(opts.audio, AudioMode.none);
      final bitrate = tester.widget<DropdownButton<int>>(find.byType(DropdownButton<int>));
      expect(bitrate.onChanged, isNull, reason: 'no bitrate when audio is removed');
    });

    testWidgets('toggles flip 10-bit, subtitles, metadata and keep-original', (tester) async {
      await pumpPanel(tester);
      expect(opts.tenBit, isFalse);
      await tapText(tester, '10-bit color');
      expect(opts.tenBit, isTrue);
      await tapText(tester, 'Keep subtitles');
      expect(opts.keepSubtitles, isFalse);
      await tapText(tester, 'Keep metadata & chapters');
      expect(opts.keepMetadata, isFalse);
      await tapText(tester, 'Keep original if not smaller');
      expect(opts.keepOriginalIfLarger, isFalse);
      // The switch itself toggles too.
      final sw = find.descendant(
        of: find.ancestor(of: find.text('Keep original if not smaller'), matching: find.byType(InkWell)),
        matching: find.byType(Switch),
      );
      await tester.tap(sw);
      await tester.pump();
      expect(opts.keepOriginalIfLarger, isTrue);
    });

    testWidgets('10-bit is not offered for H.264', (tester) async {
      await pumpPanel(tester, start: const ConvertOptions(codec: VideoCodec.h264));
      expect(find.text('10-bit color'), findsNothing);
    });
  });

  group('FFmpeg with GPU encoders', () {
    setUp(() => h = Harness(gpu: true));

    testWidgets('a GPU encoder can be picked and explains the CPU fallback', (tester) async {
      await pumpPanel(tester, start: const ConvertOptions());
      expect(opts.backend, EncoderBackend.cpu);
      await pickChoice(tester, 'CPU', 'Intel GPU');
      expect(opts.backend, EncoderBackend.qsv);
      expect(find.textContaining('retries automatically on CPU'), findsOneWidget);
    });
  });

  group('Android engine', () {
    setUp(() => h = Harness(android: true));

    testWidgets('only device formats; no encoder, 10-bit, subtitle, metadata or bitrate controls', (tester) async {
      await pumpPanel(tester, size: phoneSize);
      expect(find.textContaining('hardware encoder (MediaCodec)'), findsOneWidget);
      expect(find.text('Encoder'), findsNothing);
      expect(find.text('10-bit color'), findsNothing);
      expect(find.text('Keep subtitles'), findsNothing);
      expect(find.text('Keep metadata & chapters'), findsNothing);
      expect(find.text('192 kbps'), findsNothing);
      await tester.tap(find.text('MP4'));
      await tester.pumpAndSettle();
      expect(find.text('MKV'), findsNothing);
      await tester.tap(find.text('MP4').last);
      await tester.pumpAndSettle();
      await pickChoice(tester, AudioMode.auto.label, AudioMode.aac.label);
      expect(opts.audio, AudioMode.aac);
      await tester.tap(find.text(AudioMode.aac.label).first);
      await tester.pumpAndSettle();
      expect(find.text(AudioMode.opus.label), findsNothing);
      await tester.tap(find.text(AudioMode.aac.label).last);
      await tester.pumpAndSettle();
    });
  });
}
