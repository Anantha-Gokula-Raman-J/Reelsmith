import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/editor/editor_page.dart';
import 'package:reelsmith/features/editor/trim_timeline.dart';

import '../core/ai/ai_fakes.dart';
import '../support/fakes.dart';

/// Poster that waits until the test completes it (or the turn is stopped).
class WaitingPoster implements HttpPoster {
  final calls = <Completer<HttpResult>>[];

  @override
  Future<HttpResult> post(Uri url, {required Map<String, String> headers, required String body, required Duration timeout, CancelToken? cancel}) {
    final c = Completer<HttpResult>();
    calls.add(c);
    cancel?.onCancel(() {
      if (!c.isCompleted) c.completeError(const AiCancelled());
    });
    return c.future;
  }
}

/// The editor's AI tab (assistant) at desktop 1440×920 and phone 412×915.
void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController controller;
  late List<FakePreviewPlayer> players;
  late MemorySecretStore secrets;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_ai_');
    exec = FakeExecutor()..hold = true;
    players = [];
    secrets = MemorySecretStore();
    controller =
        AppController(
            queue: JobQueue(exec, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 60)),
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

  const desktop = Size(1440, 920);
  const phone = Size(412, 915);

  Future<EditorViewState> openEditor(WidgetTester tester, Size size, {HttpPoster? poster}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ReelsmithApp(
        controller: controller,
        ai: AiServices(secrets: secrets, poster: poster ?? FakePoster([])),
        playerFactory: () {
          final p = FakePreviewPlayer();
          players.add(p);
          return p;
        },
      ),
    );
    await tester.pump();
    final path = (File('${tmp.path}\\Holiday clip.mp4')..writeAsBytesSync([0])).path;
    await tester.runAsync(() => controller.addPaths([path]));
    controller.openInEditor(controller.items.single);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return tester.state<EditorViewState>(find.byType(EditorView));
  }

  /// Lets an assistant turn (futures + rebuilds) run to the end.
  Future<void> settleTurn(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> sendText(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('aiInput')), text);
    await tester.tap(find.byKey(const ValueKey('aiSend')));
    await settleTurn(tester);
  }

  TrimTimeline timeline(WidgetTester tester) => tester.widget<TrimTimeline>(find.byType(TrimTimeline));

  void useOpenAi({bool withKey = true}) {
    controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.openai));
    if (withKey) secrets.write(SecretStore.apiKeyName(AiMode.openai), 'sk-test-123');
  }

  for (final (name, size) in [('desktop', desktop), ('phone', phone)]) {
    group(name, () {
      testWidgets('AI tab opens first with the start screen, model label and composer', (tester) async {
        final semantics = tester.ensureSemantics();
        await openEditor(tester, size);
        expect(EditorViewState.tools.first, EditorTool.ai);
        expect(find.text('Assistant'), findsOneWidget);
        expect(find.text('What should change?'), findsOneWidget);
        expect(find.text('On-device only'), findsOneWidget);
        expect(find.text('What the AI sees'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Message')), findsOneWidget);
        expect(find.text('Describe an edit…'), findsOneWidget);
        expect(find.byKey(const ValueKey('aiSetupBanner')), findsNothing, reason: 'on-device needs no key');
        expect(find.byKey(const ValueKey('aiReviewBar')), findsNothing);
        semantics.dispose();
      });

      testWidgets('chip sends; trim shows on the timeline; Reject restores', (tester) async {
        final s = await openEditor(tester, size);
        final chip = find.byKey(const ValueKey('aiChip:Trim to the first 15 seconds'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await settleTurn(tester);
        expect(find.byKey(const ValueKey('aiUserBubble'), skipOffstage: false), findsOneWidget);
        expect(find.byKey(const ValueKey('aiStepOk'), skipOffstage: false), findsWidgets);
        expect(s.end, const Duration(seconds: 15));
        expect(timeline(tester).end, const Duration(seconds: 15), reason: 'trim handles move');
        expect(find.text('Keep the AI changes?'), findsOneWidget);
        expect(tester.widget<Text>(find.byKey(const ValueKey('aiEditSummary'))).data, contains('Trim 00:00–00:15'));

        await tester.tap(find.byKey(const ValueKey('aiReject')));
        await tester.pump();
        expect(s.end, const Duration(seconds: 60));
        expect(timeline(tester).end, const Duration(seconds: 60));
        expect(find.text('Changes undone.'), findsOneWidget);
        expect(find.byKey(const ValueKey('aiReviewBar')), findsNothing);
      });

      testWidgets('composer sends; speed applies; Accept keeps it', (tester) async {
        final s = await openEditor(tester, size);
        await sendText(tester, 'speed up 2x');
        expect(s.edit.speed, 2);
        expect(tester.widget<Text>(find.byKey(const ValueKey('aiEditSummary'))).data, contains('2.0× speed'));
        expect(tester.widget<TextField>(find.byKey(const ValueKey('aiInput'))).controller!.text, isEmpty, reason: 'composer clears after send');
        await tester.tap(find.byKey(const ValueKey('aiAccept')));
        await tester.pump();
        expect(find.byKey(const ValueKey('aiReviewBar')), findsNothing);
        expect(s.edit.speed, 2);
        // The Adjust tab shows the same edit.
        await tester.tap(find.text('Adjust'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Speed  2.00×'), findsOneWidget);
      });

      testWidgets('crop to 9:16 turns on the crop overlay', (tester) async {
        final s = await openEditor(tester, size);
        await sendText(tester, 'make it vertical for reels');
        expect(s.cropEnabled, isTrue);
        expect(s.crop!.width / s.crop!.height, closeTo(9 / 16, .01));
        expect(s.cropAspect, closeTo(9 / 16, .001));
      });

      testWidgets('export through the assistant queues a job with the edit', (tester) async {
        await openEditor(tester, size);
        await sendText(tester, 'Mute and export as MP4');
        final job = controller.queue.jobs.single;
        expect(job.kind, JobKind.convert);
        expect(job.outputPath, endsWith('.mp4'));
        expect(find.textContaining('Added to the queue: MP4'), findsWidgets);
      });

      testWidgets('online: steps from the model render and the edit applies', (tester) async {
        useOpenAi();
        final poster = FakePoster([
          openAiReply(
            toolCalls([
              ('trim', {'start_s': 5, 'end_s': 20}),
              ('set_speed', {'speed': 3}),
            ]),
          ),
          openAiReply(say('Trimmed to 0:05–0:20 and sped up 3×.')),
        ]);
        final s = await openEditor(tester, size, poster: poster);
        expect(find.text('gpt-5-mini · OpenAI'), findsOneWidget);
        await sendText(tester, 'keep 5 to 20 seconds, 3x faster');
        expect(poster.requests, hasLength(2));
        expect(find.byKey(const ValueKey('aiStepOk')), findsNWidgets(2));
        expect(find.byKey(const ValueKey('aiAssistantBubble')), findsOneWidget);
        expect(s.start, const Duration(seconds: 5));
        expect(s.end, const Duration(seconds: 20));
        expect(s.edit.speed, 3);
        expect(timeline(tester).start, const Duration(seconds: 5));
      });

      testWidgets('invalid tool call fails as a ✕ step and changes nothing', (tester) async {
        useOpenAi();
        final poster = FakePoster([
          openAiReply(
            toolCalls([
              ('set_speed', {'speed': 40}),
            ]),
          ),
          openAiReply(say('That speed is out of range.')),
        ]);
        final s = await openEditor(tester, size, poster: poster);
        await sendText(tester, 'speed 40x');
        expect(find.byKey(const ValueKey('aiStepFail')), findsOneWidget);
        expect(s.edit.speed, 1);
        expect(find.byKey(const ValueKey('aiReviewBar')), findsNothing);
      });

      testWidgets('a rejected key shows an error bubble', (tester) async {
        useOpenAi();
        final poster = FakePoster([const HttpResult(401, '{"error":{"message":"Incorrect API key"}}')]);
        await openEditor(tester, size, poster: poster);
        await sendText(tester, 'trim the first 3 seconds');
        expect(find.byKey(const ValueKey('aiErrorBubble')), findsOneWidget);
        expect(find.text('The API key was rejected. Check it in Settings.'), findsOneWidget);
      });

      testWidgets('Stop ends a running turn; input is disabled meanwhile', (tester) async {
        useOpenAi();
        final poster = WaitingPoster();
        final s = await openEditor(tester, size, poster: poster);
        await tester.enterText(find.byKey(const ValueKey('aiInput')), 'make it square');
        await tester.tap(find.byKey(const ValueKey('aiSend')));
        await tester.pump();
        await tester.pump();
        expect(poster.calls, hasLength(1));
        expect(find.byKey(const ValueKey('aiStop')), findsOneWidget);
        expect(find.byKey(const ValueKey('aiSend')), findsNothing);
        expect(find.byKey(const ValueKey('aiWorking')), findsOneWidget);
        expect(tester.widget<TextField>(find.byKey(const ValueKey('aiInput'))).enabled, isFalse);

        await tester.tap(find.byKey(const ValueKey('aiStop')));
        await settleTurn(tester);
        expect(find.text('Stopped.'), findsOneWidget);
        expect(find.byKey(const ValueKey('aiSend')), findsOneWidget);
        expect(tester.widget<TextField>(find.byKey(const ValueKey('aiInput'))).enabled, isTrue);
        expect(s.cropEnabled, isFalse);
      });

      testWidgets('setup banner when the key is missing; Add key opens the AI settings', (tester) async {
        useOpenAi(withKey: false);
        await openEditor(tester, size);
        await tester.pump();
        expect(find.byKey(const ValueKey('aiSetupBanner')), findsOneWidget);
        expect(find.textContaining('Add your OpenAI API key'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('aiAddKey')));
        await tester.pumpAndSettle();
        expect(controller.page, AppPage.settings);
        final card = find.byKey(const ValueKey('aiProvider:openai'));
        expect(card, findsOneWidget);
        final r = tester.getRect(card);
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.bottom, lessThanOrEqualTo(size.height), reason: 'scrolled to the AI section');
      });

      testWidgets('What the AI sees: context + exact last request, never the file name or path', (tester) async {
        useOpenAi();
        final poster = FakePoster([openAiReply(say('Ready when you are.'))]);
        await openEditor(tester, size, poster: poster);
        await sendText(tester, 'hello');
        await tester.tap(find.byKey(const ValueKey('aiWhatSees')));
        await tester.pumpAndSettle();
        String block(String key) => tester.widget<SelectableText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(SelectableText))).data!;
        final ctx = block('aiContextText');
        final last = block('aiLastRequest');
        expect(ctx, contains('CURRENT CLIP'));
        expect(ctx, contains('"duration_s": 60'));
        expect(last, contains('"role": "user"'));
        expect(last, contains('hello'));
        for (final text in [ctx, last]) {
          expect(text, isNot(contains('Holiday clip')));
          expect(text, isNot(contains(tmp.path)));
          expect(text, isNot(contains('.mp4')));
        }
        expect(find.text('Only text about the clip is sent; the video never leaves this device.'), findsOneWidget);
        expect(find.byKey(const ValueKey('aiCopyContext')), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('aiContextText')), findsNothing);
      });
    });
  }

  testWidgets('desktop: Enter sends; typing shortcut keys in the composer does not drive the editor', (tester) async {
    final s = await openEditor(tester, desktop);
    await tester.tap(find.byKey(const ValueKey('aiInput')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();
    expect(players.single.playing, isFalse, reason: 'Space in the composer must not play');
    expect(s.start, Duration.zero, reason: '"i" in the composer must not set the in point');
    await tester.enterText(find.byKey(const ValueKey('aiInput')), 'rotate right');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settleTurn(tester);
    expect(s.edit.rotation, 90);
  });

  testWidgets('phone: with the keyboard open the composer and conversation stay visible', (tester) async {
    await openEditor(tester, phone);
    await sendText(tester, 'speed up 2x');
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final composer = tester.getRect(find.byKey(const ValueKey('aiComposer')));
    expect(composer.bottom, lessThanOrEqualTo(915 - 340 + 1));
    expect(find.byKey(const ValueKey('aiMessages')), findsOneWidget);
    expect(find.byKey(const ValueKey('timelineStrip')), findsNothing, reason: 'room for typing');
  });

  testWidgets('leaving the editor while a turn runs stops it safely', (tester) async {
    useOpenAi();
    final poster = WaitingPoster();
    await openEditor(tester, desktop, poster: poster);
    await tester.enterText(find.byKey(const ValueKey('aiInput')), 'make it square');
    await tester.tap(find.byKey(const ValueKey('aiSend')));
    await tester.pump();
    controller.go(AppPage.library);
    await tester.pumpAndSettle();
    expect(players.single.disposed, isTrue);
    expect(poster.calls.single.isCompleted, isTrue, reason: 'cancelled');
  });
}
