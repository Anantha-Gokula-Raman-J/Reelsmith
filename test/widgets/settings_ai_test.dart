import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/features/settings/settings_page.dart';

import '../core/ai/ai_fakes.dart';
import '../support/fakes.dart';

/// Settings → AI assistant at desktop 1440×920 and phone 412×915.
void main() {
  late Directory tmp;
  late AppController controller;
  late MemorySecretStore secrets;
  late FakePoster poster;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_ai_settings_');
    secrets = MemorySecretStore();
    poster = FakePoster([]);
    controller =
        AppController(
            queue: JobQueue(FakeExecutor()..hold = true, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 60)),
          )
          ..toolStatus = ToolStatus.ready
          ..toolMessage = 'FFmpeg test';
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String keyName(AiMode m) => SecretStore.apiKeyName(m);

  Future<void> pumpSettings(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ReelsmithApp(
        controller: controller,
        ai: AiServices(secrets: secrets, poster: poster),
        playerFactory: FakePreviewPlayer.new,
      ),
    );
    controller.go(AppPage.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder settingsScroll() => find.descendant(of: find.byType(SettingsPage), matching: find.byType(Scrollable)).first;

  Future<void> show(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 150, scrollable: settingsScroll());
    await tester.pumpAndSettle(); // a focused field may still be scrolling itself into view
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await show(tester, f);
    await tester.tap(f);
    await tester.pump();
    await tester.pump();
  }

  Future<void> typeKey(WidgetTester tester, String key, String text) async {
    final f = find.byKey(ValueKey(key));
    await show(tester, f);
    await tester.enterText(f, text);
    await tester.pump();
  }

  for (final (name, size) in [('desktop', const Size(1440, 920)), ('phone', const Size(412, 915))]) {
    group(name, () {
      testWidgets('providers as radio cards; picking one switches the service', (tester) async {
        await pumpSettings(tester, size);
        await show(tester, find.text('AI assistant'));
        for (final p in AiProviders.all) {
          await show(tester, find.byKey(ValueKey('aiProvider:${p.mode.name}')));
          expect(find.text(p.tagline), findsOneWidget);
        }
        expect(controller.settings.aiMode, AiMode.offline);
        await tapKey(tester, 'aiProvider:anthropic');
        expect(controller.settings.aiMode, AiMode.anthropic);
        await show(tester, find.byKey(const ValueKey('aiEffective')));
        expect(find.text('Editor uses: claude-opus-5-5 · Anthropic'), findsOneWidget);
        await show(tester, find.text('Only text about the clip is sent; the video never leaves this device.'));
      });

      testWidgets('save and remove a key; the key is never shown', (tester) async {
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiProvider:openai');
        await typeKey(tester, 'aiKeyField', 'sk-secret-123');
        expect(
          tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('aiKeyField')), matching: find.byType(EditableText))).obscureText,
          isTrue,
        );
        await tapKey(tester, 'aiSaveKey');
        expect(await secrets.read(keyName(AiMode.openai)), 'sk-secret-123');
        expect(find.byKey(const ValueKey('aiKeySaved')), findsOneWidget);
        expect(find.text('Key saved in secure storage.'), findsOneWidget);
        expect(find.textContaining('sk-secret-123'), findsNothing);
        expect(tester.widget<TextField>(find.byKey(const ValueKey('aiKeyField'))).controller!.text, isEmpty, reason: 'field cleared after saving');

        await tapKey(tester, 'aiRemoveKey');
        expect(secrets.containsKey(keyName(AiMode.openai)), isFalse);
        expect(find.byKey(const ValueKey('aiKeySaved')), findsNothing);
        expect(find.text('Key removed.'), findsOneWidget);
      });

      testWidgets('a stored key shows "Key saved" on load', (tester) async {
        await secrets.write(keyName(AiMode.gemini), 'AIza-test');
        controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.gemini));
        await pumpSettings(tester, size);
        await show(tester, find.byKey(const ValueKey('aiKeySaved')));
        expect(find.text('Key saved'), findsNWidgets(2), reason: 'provider card badge + key state');
        expect(find.textContaining('AIza-test'), findsNothing);
      });

      testWidgets('pasting another provider\'s key offers to switch and saves it there', (tester) async {
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiProvider:anthropic');
        await typeKey(tester, 'aiKeyField', 'sk-or-v1-abc');
        expect(find.text('This looks like a OpenRouter key.'), findsOneWidget);
        await tapKey(tester, 'aiUseDetected');
        expect(controller.settings.aiMode, AiMode.openrouter);
        expect(await secrets.read(keyName(AiMode.openrouter)), 'sk-or-v1-abc');
        expect(secrets.containsKey(keyName(AiMode.anthropic)), isFalse);
        expect(find.byKey(const ValueKey('aiDetectBox')), findsNothing);
      });

      testWidgets('model chips and a custom model id', (tester) async {
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiProvider:openai');
        await tapKey(tester, 'aiModel:gpt-5');
        expect(controller.settings.aiModelFor(AiMode.openai), 'gpt-5');
        await typeKey(tester, 'aiModelField', 'bad model');
        await tapKey(tester, 'aiUseModel');
        expect(find.text('Enter a model ID without spaces (up to 120 characters).'), findsOneWidget);
        expect(controller.settings.aiModelFor(AiMode.openai), 'gpt-5');
        await typeKey(tester, 'aiModelField', 'gpt-4o-2026');
        await tapKey(tester, 'aiUseModel');
        expect(controller.settings.aiModelFor(AiMode.openai), 'gpt-4o-2026');
        final reloaded = SettingsStore('${tmp.path}\\settings.json').load();
        expect(reloaded.aiModelFor(AiMode.openai), 'gpt-4o-2026');
      });

      testWidgets('OpenRouter accepts free models only', (tester) async {
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiProvider:openrouter');
        await typeKey(tester, 'aiModelField', 'openai/gpt-5');
        await tapKey(tester, 'aiUseModel');
        expect(find.text('Use a free model ID (ending in ":free").'), findsOneWidget);
        await typeKey(tester, 'aiModelField', 'mistralai/mistral-small:free');
        await tapKey(tester, 'aiUseModel');
        expect(controller.settings.aiModelFor(AiMode.openrouter), 'mistralai/mistral-small:free');
      });

      testWidgets('Other provider: base URL must be https (or local http)', (tester) async {
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiProvider:custom');
        await typeKey(tester, 'aiBaseUrl', 'http://example.com/v1');
        await tapKey(tester, 'aiSaveUrl');
        expect(find.text('Use an https:// address (http only for this computer).'), findsOneWidget);
        expect(controller.settings.aiCustomBaseUrl, isEmpty);
        await typeKey(tester, 'aiBaseUrl', 'https://api.groq.com/openai/v1');
        await tapKey(tester, 'aiSaveUrl');
        expect(controller.settings.aiCustomBaseUrl, 'https://api.groq.com/openai/v1');
      });

      testWidgets('"Never use online AI" forces the on-device assistant', (tester) async {
        controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.openai));
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiLocalOnly');
        expect(controller.settings.aiLocalOnly, isTrue);
        expect(controller.settings.aiEffectiveMode, AiMode.offline);
        await show(tester, find.byKey(const ValueKey('aiEffective')));
        expect(find.text('Editor uses: On-device only'), findsOneWidget);
        expect(find.text('Online AI is turned off below, so the on-device assistant answers.'), findsOneWidget);
      });

      testWidgets('Test connection: ok and failure', (tester) async {
        await secrets.write(keyName(AiMode.openai), 'sk-test');
        controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.openai));
        poster.responses.addAll([openAiReply(say('OK')), const HttpResult(401, '{"error":{"message":"bad key"}}')]);
        await pumpSettings(tester, size);
        await tapKey(tester, 'aiTest');
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.widget<Text>(find.byKey(const ValueKey('aiTestResult'))).data, 'Connected to OpenAI (gpt-5-mini).');
        expect(poster.requests.single.body['tools'], anyOf(isNull, isEmpty), reason: 'a tiny round without tools');
        await tapKey(tester, 'aiTest');
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.widget<Text>(find.byKey(const ValueKey('aiTestResult'))).data, 'The API key was rejected. Check it in Settings.');
      });
    });
  }

  testWidgets('phone: the AI section does not overflow with long provider texts', (tester) async {
    controller.updateSettings(controller.settings.copyWith(aiMode: AiMode.custom));
    await pumpSettings(tester, const Size(412, 915));
    for (final key in ['aiBaseUrl', 'aiKeyField', 'aiModelField', 'aiTest', 'aiLocalOnly']) {
      await show(tester, find.byKey(ValueKey(key)));
    }
    expect(tester.takeException(), isNull);
  });
}
