import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/settings/app_settings.dart';

import 'ai_fakes.dart';

class _ThrowingStorage implements FlutterSecureStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw Exception('keystore broken');
}

class _MapStorage implements FlutterSecureStorage {
  final values = <String, String>{};
  @override
  dynamic noSuchMethod(Invocation i) {
    final key = i.namedArguments[#key] as String;
    switch (i.memberName) {
      case #read:
        return Future.value(values[key]);
      case #write:
        values[key] = i.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        values.remove(key);
        return Future<void>.value();
    }
    return super.noSuchMethod(i);
  }
}

void main() {
  group('AppSettings AI fields', () {
    test('defaults: on-device, provider default models, no base URL', () {
      const s = AppSettings();
      expect(s.aiMode, AiMode.offline);
      expect(s.aiEffectiveMode, AiMode.offline);
      expect(s.aiModelFor(AiMode.anthropic), 'claude-opus-5-5');
      expect(s.aiCustomBaseUrl, '');
      expect(s.aiLocalOnly, isFalse);
    });

    test('JSON round trip', () {
      final s = const AppSettings()
          .copyWith(aiMode: AiMode.anthropic, aiCustomBaseUrl: ' https://api.groq.com/openai/v1 ', aiLocalOnly: true)
          .withAiModel(AiMode.anthropic, 'claude-sonnet-5-5')
          .withAiModel(AiMode.openrouter, 'meta/llama:free');
      final back = AppSettings.fromJson((jsonDecode(jsonEncode(s.toJson())) as Map).cast());
      expect(back.aiMode, AiMode.anthropic);
      expect(back.aiModels, {AiMode.anthropic: 'claude-sonnet-5-5', AiMode.openrouter: 'meta/llama:free'});
      expect(back.aiCustomBaseUrl, 'https://api.groq.com/openai/v1');
      expect(back.aiLocalOnly, isTrue);
      expect(back.aiEffectiveMode, AiMode.offline);
      expect(s.toJson().toString(), isNot(contains('sk-')));
    });

    test('withAiModel ignores disallowed ids', () {
      const s = AppSettings();
      expect(identical(s.withAiModel(AiMode.openrouter, 'openai/gpt-5'), s), isTrue);
      expect(identical(s.withAiModel(AiMode.openai, 'has space'), s), isTrue);
      expect(s.copyWith(aiModels: {AiMode.openai: 'gpt-5'}).aiModelFor(AiMode.openai), 'gpt-5');
    });

    test('unknown or invalid values are ignored', () {
      final back = AppSettings.fromJson({
        'ai': {
          'mode': 'skynet',
          'models': {'openai': 'gpt 5', 'openrouter': 'paid/model', 'nope': 'x', 'gemini': 3, 'offline': 'x', 'anthropic': ' claude-haiku-5-5 '},
          'customBaseUrl': 'https://x/${'a' * 600}',
          'localOnly': 'yes',
        },
      });
      expect(back.aiMode, AiMode.offline);
      expect(back.aiModels, {AiMode.anthropic: 'claude-haiku-5-5'});
      expect(back.aiCustomBaseUrl, '');
      expect(back.aiLocalOnly, isFalse);
      expect(AppSettings.fromJson({'ai': 'junk'}).aiMode, AiMode.offline);
      expect(
        AppSettings.fromJson({
          'ai': {'models': 'junk', 'customBaseUrl': 5},
        }).aiModels,
        isEmpty,
      );
    });

    test('SettingsStore persists AI fields', () {
      final dir = Directory.systemTemp.createTempSync('rs_ai_settings');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = SettingsStore('${dir.path}${Platform.pathSeparator}settings.json');
      store.save(const AppSettings(aiMode: AiMode.gemini, aiLocalOnly: true));
      final loaded = store.load();
      expect(loaded.aiMode, AiMode.gemini);
      expect(loaded.aiLocalOnly, isTrue);
    });
  });

  group('secret stores', () {
    test('MemorySecretStore read/write/delete and failure mode', () async {
      final m = MemorySecretStore({'a': '1'});
      expect(await m.read('a'), '1');
      expect(await m.write('b', '2'), isTrue);
      expect(m.containsKey('b'), isTrue);
      expect(await m.delete('a'), isTrue);
      expect(await m.read('a'), isNull);
      m.failing = true;
      expect(await m.read('b'), isNull);
      expect(await m.write('c', '3'), isFalse);
      expect(await m.delete('b'), isFalse);
    });

    test('SecureSecretStore wraps flutter_secure_storage; failures read as no key', () async {
      final backing = _MapStorage();
      final s = SecureSecretStore(backing);
      expect(await s.write('k', 'v'), isTrue);
      expect(await s.read('k'), 'v');
      backing.values['blank'] = '  ';
      expect(await s.read('blank'), isNull);
      expect(await s.delete('k'), isTrue);
      expect(await s.read('k'), isNull);

      final broken = SecureSecretStore(_ThrowingStorage());
      expect(await broken.read('k'), isNull);
      expect(await broken.write('k', 'v'), isFalse);
      expect(await broken.delete('k'), isFalse);
      expect(SecureSecretStore(), isA<SecretStore>());
      expect(SecretStore.apiKeyName(AiMode.openai), 'reelsmith.ai.key.openai');
    });
  });

  group('AiServices', () {
    test('labels, models and transports per mode', () {
      final svc = AiServices(secrets: MemorySecretStore(), poster: FakePoster([]));
      const off = AppSettings();
      expect(svc.modelLabel(off), 'On-device only');
      expect(svc.transportFor(off), isA<OfflinePlanner>());
      final anthropic = const AppSettings(aiMode: AiMode.anthropic);
      expect(svc.modelLabel(anthropic), 'claude-opus-5-5 · Anthropic');
      expect(svc.transportFor(anthropic), isA<AnthropicTransport>());
      expect(svc.transportFor(anthropic.copyWith(aiLocalOnly: true)), isA<OfflinePlanner>());
      final gemini = svc.transportFor(const AppSettings(aiMode: AiMode.gemini)) as OpenAiCompatibleTransport;
      expect(gemini.endpoint, AiProviders.gemini.endpoint);
      final or = svc.transportFor(const AppSettings(aiMode: AiMode.openrouter)) as OpenAiCompatibleTransport;
      expect(or.freeOnly, isTrue);
      expect(or.extraHeaders['X-Title'], 'Reelsmith');
      final custom = svc.transportFor(const AppSettings(aiMode: AiMode.custom, aiCustomBaseUrl: 'https://api.groq.com/openai/v1')) as OpenAiCompatibleTransport;
      expect(custom.displayName, 'api.groq.com');
      expect(custom.endpoint, 'https://api.groq.com/openai/v1/chat/completions');
      expect(custom.keyRequired, isTrue);
      final local = svc.transportFor(const AppSettings(aiMode: AiMode.custom, aiCustomBaseUrl: 'http://localhost:11434/v1')) as OpenAiCompatibleTransport;
      expect(local.keyRequired, isFalse);
      final unset = svc.transportFor(const AppSettings(aiMode: AiMode.custom)) as OpenAiCompatibleTransport;
      expect(unset.displayName, 'Other provider');
      expect(unset.endpoint, isNull);
      expect(AiServices(secrets: MemorySecretStore()).poster, isA<IoHttpPoster>());
    });

    test('keys: save trims, rejects empty/offline/whitespace, never stored in settings', () async {
      final store = MemorySecretStore();
      final svc = AiServices(secrets: store, poster: FakePoster([]));
      expect(await svc.hasKey(AiMode.openai), isFalse);
      expect(await svc.saveKey(AiMode.openai, '  sk-abc  '), isTrue);
      expect(await svc.readKey(AiMode.openai), 'sk-abc');
      expect(await svc.saveKey(AiMode.openai, '   '), isFalse);
      expect(await svc.saveKey(AiMode.offline, 'sk-x'), isFalse);
      expect(await svc.saveKey(AiMode.openai, 'sk a'), isFalse);
      expect(await svc.removeKey(AiMode.openai), isTrue);
      expect(await svc.hasKey(AiMode.openai), isFalse);
    });

    test('isReady per mode', () async {
      final store = MemorySecretStore();
      final svc = AiServices(secrets: store, poster: FakePoster([]));
      expect(await svc.isReady(const AppSettings()), isTrue);
      expect(await svc.isReady(const AppSettings(aiMode: AiMode.openai)), isFalse);
      await svc.saveKey(AiMode.openai, 'sk-1');
      expect(await svc.isReady(const AppSettings(aiMode: AiMode.openai)), isTrue);
      expect(await svc.isReady(const AppSettings(aiMode: AiMode.custom)), isFalse);
      expect(await svc.isReady(const AppSettings(aiMode: AiMode.custom, aiCustomBaseUrl: 'http://localhost:1234/v1')), isTrue);
      expect(await svc.isReady(const AppSettings(aiMode: AiMode.custom, aiCustomBaseUrl: 'https://x.ai/v1')), isFalse);
    });

    test('testConnection: one round without tools; errors as user text', () async {
      final store = MemorySecretStore();
      final poster = FakePoster([openAiReply(say('OK'), model: 'gpt-5-mini'), const HttpResult(401, '{}'), Exception('weird')]);
      final svc = AiServices(secrets: store, poster: poster);
      const s = AppSettings(aiMode: AiMode.openai);
      expect((await svc.testConnection(const AppSettings())).ok, isTrue);
      final missing = await svc.testConnection(s);
      expect(missing.ok, isFalse);
      expect(missing.message, contains('Add your API key'));
      await svc.saveKey(AiMode.openai, 'sk-1');
      final good = await svc.testConnection(s);
      expect(good.ok, isTrue);
      expect(good.message, 'Connected to OpenAI (gpt-5-mini).');
      expect(poster.requests.single.body.containsKey('tools'), isFalse);
      expect((await svc.testConnection(s)).message, contains('rejected'));
      expect((await svc.testConnection(s)).message, 'The connection test failed.');
      expect((await svc.testConnection(s, cancel: CancelToken()..cancel())).message, 'Cancelled.');
    });

    test('createAssistant reads settings at each turn', () async {
      var settings = const AppSettings();
      final svc = AiServices(secrets: MemorySecretStore(), poster: FakePoster([]));
      final host = FakeHost();
      final a = svc.createAssistant(host, () => settings);
      await a.send('mute');
      expect(host.state.edit.mute, isTrue);
      expect(a.activeModel, AiProviders.offlineModel);
      settings = const AppSettings(aiMode: AiMode.openai);
      await a.send('unmute');
      // No key → falls back on the device, nothing sent.
      expect(a.entries.any((e) => e.text.startsWith('OpenAI is not set up yet')), isTrue);
      expect(host.state.edit.mute, isFalse);
      expect(a.sentPayloadLog, isEmpty);
    });
  });
}
