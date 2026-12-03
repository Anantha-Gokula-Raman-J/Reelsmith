import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/ai.dart';

import 'ai_fakes.dart';

void main() {
  final messages = <JsonMap>[
    {'role': 'system', 'content': 'sys'},
    {'role': 'user', 'content': 'trim it'},
  ];
  final tools = AiToolRegistry.forState(clip()).openAiTools();
  Future<String?> key() async => 'sk-test';
  Future<String?> noKey() async => null;

  group('OpenAiCompatibleTransport', () {
    test('request shape, headers and reply', () async {
      final poster = FakePoster([
        openAiReply(
          toolCalls([
            ('trim', {'start_s': 0, 'end_s': 5}),
          ]),
          model: 'gpt-5-mini-2026',
        ),
      ]);
      final t = OpenAiCompatibleTransport(
        poster,
        providerName: 'OpenRouter',
        endpoint: AiProviders.openrouter.endpoint,
        apiKey: key,
        extraHeaders: const {'X-Title': 'Reelsmith'},
      );
      expect(t.isNetwork, isTrue);
      expect(t.displayName, 'OpenRouter');
      final reply = await t.complete(messages, tools, 'gpt-5-mini');
      expect(reply.model, 'gpt-5-mini-2026');
      expect(reply.message['tool_calls'], isNotEmpty);
      final req = poster.requests.single;
      expect(req.url.toString(), AiProviders.openrouter.endpoint);
      expect(req.headers['Authorization'], 'Bearer sk-test');
      expect(req.headers['X-Title'], 'Reelsmith');
      expect(req.timeout, const Duration(seconds: 90));
      expect(req.body['model'], 'gpt-5-mini');
      expect(req.body['tool_choice'], 'auto');
      expect(req.body['tools'], hasLength(tools.length));
      expect(req.body.containsKey('temperature'), isFalse);
      expect(req.body['messages'], messages);
    });

    test('no tools → no tool_choice; model falls back to the requested id', () async {
      final poster = FakePoster([openAiReply(say('OK'), model: '')]);
      final t = OpenAiCompatibleTransport(poster, providerName: 'Local', endpoint: 'http://localhost/v1/chat/completions', apiKey: noKey, keyRequired: false);
      final reply = await t.complete(messages, const [], 'llama3');
      expect(reply.model, 'llama3');
      expect(poster.requests.single.body.containsKey('tools'), isFalse);
      expect(poster.requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('setup errors are raised before anything is sent', () async {
      final poster = FakePoster([]);
      Future<void> expectCode(OpenAiCompatibleTransport t, String model, String code) =>
          expectLater(t.complete(messages, tools, model), throwsA(isA<AiException>().having((e) => e.code, 'code', code)));
      await expectCode(OpenAiCompatibleTransport(poster, providerName: 'X', endpoint: null, apiKey: key), 'm', 'custom_endpoint_missing');
      await expectCode(OpenAiCompatibleTransport(poster, providerName: 'X', endpoint: 'https://x', apiKey: key), ' ', 'invalid_request');
      await expectCode(OpenAiCompatibleTransport(poster, providerName: 'X', endpoint: 'https://x', apiKey: noKey), 'm', 'api_key_missing');
      await expectCode(
        OpenAiCompatibleTransport(poster, providerName: 'X', endpoint: 'https://x', apiKey: key, freeOnly: true),
        'openai/gpt-5',
        'paid_model_not_allowed',
      );
      expect(poster.requests, isEmpty);
    });

    test('HTTP errors map to codes and user messages', () async {
      Future<AiException> fail(HttpResult r) async {
        final t = OpenAiCompatibleTransport(FakePoster([r]), providerName: 'OpenAI', endpoint: 'https://x', apiKey: key);
        try {
          await t.complete(messages, tools, 'gpt-5');
        } on AiException catch (e) {
          return e;
        }
        throw StateError('no exception');
      }

      final e401 = await fail(
        HttpResult(
          401,
          jsonEncode({
            'error': {'message': 'Incorrect API key', 'code': 'invalid_api_key'},
          }),
        ),
      );
      expect(e401.code, 'invalid_api_key');
      expect(e401.userMessage, contains('rejected'));
      expect((await fail(const HttpResult(402, 'pay'))).code, 'quota_exhausted');
      expect((await fail(const HttpResult(429, '{}'))).code, 'rate_limited');
      final quota = await fail(
        HttpResult(
          429,
          jsonEncode({
            'error': {'code': 'insufficient_quota', 'message': 'q'},
          }),
        ),
      );
      expect(quota.code, 'quota_exhausted');
      expect(quota.userMessage, contains('quota'));
      expect((await fail(const HttpResult(503, '<html>down</html>'))).code, 'upstream_unavailable');
      expect((await fail(const HttpResult(404, ''))).code, 'model_unavailable');
      expect((await fail(const HttpResult(408, ''))).code, 'model_timeout');
      expect((await fail(const HttpResult(413, ''))).code, 'payload_too_large');
      final bad = await fail(
        HttpResult(
          400,
          jsonEncode({
            'error': {'type': 'invalid_request_error', 'message': 'model not found'},
          }),
        ),
      );
      expect(bad.code, 'invalid_request_error');
      expect(bad.userMessage, 'model not found');
      final numeric = await fail(
        HttpResult(
          400,
          jsonEncode({
            'error': {'code': 400, 'message': 'bad'},
          }),
        ),
      );
      expect(numeric.code, 'invalid_request');
      expect((await fail(HttpResult(400, jsonEncode({'error': 'plain'})))).message, 'plain');
      expect((await fail(HttpResult(400, 'x' * 500))).message.length, 200);
      expect((await fail(const HttpResult(200, 'not json'))).code, 'invalid_response');
      expect((await fail(ok({'choices': <Object>[]}))).code, 'empty_response');
      expect((await fail(openAiReply(say('  ')))).code, 'empty_response');
    });

    test('privacy guard blocks the payload before posting', () async {
      final poster = FakePoster([]);
      final t = OpenAiCompatibleTransport(poster, providerName: 'OpenAI', endpoint: 'https://x', apiKey: key);
      await expectLater(
        t.complete(
          [
            {'role': 'user', 'content': r'C:\Videos\a.mp4'},
          ],
          const [],
          'gpt-5',
        ),
        throwsA(isA<AiException>().having((e) => e.code, 'code', 'privacy_violation')),
      );
      expect(poster.requests, isEmpty);
    });

    test('cancelled before posting', () async {
      final poster = FakePoster([]);
      final t = OpenAiCompatibleTransport(poster, providerName: 'OpenAI', endpoint: 'https://x', apiKey: key);
      await expectLater(t.complete(messages, tools, 'gpt-5', cancel: CancelToken()..cancel()), throwsA(isA<AiCancelled>()));
    });
  });

  group('AnthropicTransport', () {
    final history = <JsonMap>[
      {'role': 'system', 'content': 'sys A'},
      {'role': 'system', 'content': 'sys B'},
      {'role': 'user', 'content': 'trim and mute'},
      {
        'role': 'assistant',
        'content': 'On it.',
        'tool_calls': [
          {
            'id': 'call:1',
            'type': 'function',
            'function': {'name': 'trim', 'arguments': '{"start_s":0,"end_s":5}'},
          },
          {
            'id': 'call_2',
            'type': 'function',
            'function': {'name': 'mute', 'arguments': '{bad'},
          },
        ],
      },
      {'role': 'tool', 'tool_call_id': 'call:1', 'content': '{"ok":true}'},
      {'role': 'tool', 'tool_call_id': 'call_2', 'content': '{"ok":false}'},
      {'role': 'assistant', 'content': ''},
      {'role': 'user', 'content': ''},
    ];

    test('converts history, tools and headers; maps tool_use back', () async {
      final poster = FakePoster([
        ok({
          'model': 'claude-opus-5-5',
          'stop_reason': 'tool_use',
          'content': [
            {'type': 'text', 'text': 'Muting.'},
            {
              'type': 'tool_use',
              'id': 'toolu_1',
              'name': 'mute',
              'input': {'muted': true},
            },
          ],
        }),
      ]);
      final t = AnthropicTransport(poster, apiKey: () async => 'sk-ant-x');
      expect(t.displayName, contains('Anthropic'));
      final reply = await t.complete(history, tools, 'claude-opus-5-5');
      final req = poster.requests.single;
      expect(req.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(req.headers['x-api-key'], 'sk-ant-x');
      expect(req.headers['anthropic-version'], '2023-06-01');
      expect(req.headers['anthropic-beta'], isNotNull);
      expect(req.headers.containsKey('Authorization'), isFalse);
      expect(req.timeout, const Duration(seconds: 120));
      expect(req.body['max_tokens'], 16000);
      expect(req.body['system'], 'sys A\n\nsys B');
      expect(req.body['fallbacks'], 'default');
      final tool0 = (req.body['tools'] as List).first as Map;
      expect(tool0['name'], 'trim');
      expect(tool0['input_schema'], isA<Map>());
      final msgs = req.body['messages'] as List;
      expect(msgs.map((m) => (m as Map)['role']), ['user', 'assistant', 'user', 'assistant', 'user']);
      final blocks = (msgs[1] as Map)['content'] as List;
      expect(blocks.map((b) => (b as Map)['type']), ['text', 'tool_use', 'tool_use']);
      expect((blocks[1] as Map)['id'], 'call_1');
      expect((blocks[1] as Map)['input'], {'start_s': 0, 'end_s': 5});
      expect((blocks[2] as Map)['input'], isEmpty);
      final results = (msgs[2] as Map)['content'] as List;
      expect(results.map((r) => (r as Map)['tool_use_id']), ['call_1', 'call_2']);
      expect(((msgs[3] as Map)['content'] as List).single, {'type': 'text', 'text': 'Done.'});
      expect((msgs[4] as Map)['content'], '(empty)');

      expect(reply.message['content'], 'Muting.');
      final call = (reply.message['tool_calls'] as List).single as Map;
      expect(call['id'], 'toolu_1');
      expect(jsonDecode((call['function'] as Map)['arguments'] as String), {'muted': true});
    });

    test('older models get no fallback header; no tools → no tools key', () async {
      final poster = FakePoster([
        ok({
          'content': [
            {'type': 'text', 'text': 'OK'},
          ],
        }),
      ]);
      final reply = await AnthropicTransport(poster, apiKey: () async => 'k').complete(messages, const [], 'claude-haiku-5-5');
      expect(reply.model, 'claude-haiku-5-5');
      expect(poster.requests.single.headers.containsKey('anthropic-beta'), isFalse);
      expect(poster.requests.single.body.containsKey('tools'), isFalse);
      expect(AnthropicTransport.supportsFallbacks('claude-fable-5-x'), isTrue);
      expect(AnthropicTransport.safeId(null), 'call');
    });

    test('thinking blocks are replayed unchanged for their turn', () async {
      final signature = List.generate(150, (i) => 'aB3'[i % 3]).join();
      final poster = FakePoster([
        ok({
          'content': [
            {'type': 'thinking', 'thinking': 'plan', 'signature': signature},
            {'type': 'tool_use', 'id': 'toolu_9', 'name': 'mute', 'input': <String, Object?>{}},
          ],
        }),
        ok({
          'content': [
            {'type': 'text', 'text': 'Done'},
          ],
        }),
      ]);
      final t = AnthropicTransport(poster, apiKey: () async => 'k');
      final first = await t.complete(messages, tools, 'claude-opus-5-5');
      final next = [
        ...messages,
        first.message,
        {'role': 'tool', 'tool_call_id': 'toolu_9', 'content': '{"ok":true}'},
      ];
      await t.complete(next, tools, 'claude-opus-5-5');
      final replayed = ((poster.requests[1].body['messages'] as List)[1] as Map)['content'] as List;
      expect((replayed.first as Map)['type'], 'thinking');
      expect((replayed.first as Map)['signature'], signature);
    });

    test('errors: missing key, refusal, no content, empty, http', () async {
      Future<String> code(List<Object> responses, {KeyReader? k}) async {
        try {
          await AnthropicTransport(FakePoster(responses), apiKey: k ?? () async => 'k').complete(messages, tools, 'claude-opus-5-5');
        } on AiException catch (e) {
          return e.code;
        }
        return 'none';
      }

      expect(await code([], k: () async => ' '), 'api_key_missing');
      expect(
        await code([
          ok({'stop_reason': 'refusal', 'content': <Object>[]}),
        ]),
        'refused',
      );
      expect(
        await code([
          ok({'content': 'x'}),
        ]),
        'invalid_response',
      );
      expect(
        await code([
          ok({'content': <Object>[]}),
        ]),
        'empty_response',
      );
      expect(
        await code([
          HttpResult(
            529,
            jsonEncode({
              'type': 'error',
              'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
            }),
          ),
        ]),
        'upstream_unavailable',
      );
      expect(
        await code([
          HttpResult(
            401,
            jsonEncode({
              'error': {'type': 'authentication_error', 'message': 'bad key'},
            }),
          ),
        ]),
        'invalid_api_key',
      );
      expect(const AiException('refused', 'm').userMessage, contains('declined'));
    });
  });

  group('AiException + CancelToken', () {
    test('user messages for every documented code', () {
      for (final c in [
        'api_key_missing',
        'unauthorized',
        'rate_limit_exceeded',
        'custom_endpoint_missing',
        'network',
        'model_timeout',
        'privacy_violation',
        'paid_model_not_allowed',
        'empty_response',
        'invalid_response',
        'model_unavailable',
        'upstream_unavailable',
      ]) {
        expect(AiException(c, 'raw').userMessage, isNot('raw'), reason: c);
      }
      expect(const AiException('other', 'raw').userMessage, 'raw');
      expect(const AiException('x', 'secret body').toString(), 'AiException(x)');
    });

    test('cancel notifies listeners once; removal works', () {
      final t = CancelToken();
      var a = 0, b = 0;
      t.onCancel(() => a++);
      final remove = t.onCancel(() => b++);
      remove();
      t.cancel();
      t.cancel();
      expect((a, b), (1, 0));
      expect(t.throwIfCancelled, throwsA(isA<AiCancelled>()));
    });

    test('jsonClone deep copies', () {
      final src = {
        'a': [
          {'b': 1},
        ],
      };
      final copy = jsonClone(src) as Map;
      ((copy['a'] as List).first as Map)['b'] = 2;
      expect(src['a']!.first['b'], 1);
    });
  });

  group('IoHttpPoster (loopback server only)', () {
    late HttpServer server;
    late Uri url;
    final seen = <String, String>{};
    Duration delay = Duration.zero;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      url = Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions');
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        seen['auth'] = req.headers.value('authorization') ?? '';
        seen['type'] = req.headers.contentType?.mimeType ?? '';
        seen['body'] = body;
        if (delay > Duration.zero) await Future<void>.delayed(delay);
        req.response.statusCode = 201;
        req.response.write('{"ok":"ü"}');
        await req.response.close();
      });
    });
    tearDown(() async {
      delay = Duration.zero;
      await server.close(force: true);
    });

    test('posts UTF-8 JSON with headers and returns status + body', () async {
      final r = await IoHttpPoster().post(url, headers: {'Authorization': 'Bearer k'}, body: '{"q":"é"}', timeout: const Duration(seconds: 5));
      expect(r.status, 201);
      expect(r.body, '{"ok":"ü"}');
      expect(seen['auth'], 'Bearer k');
      expect(seen['type'], 'application/json');
      expect(seen['body'], '{"q":"é"}');
    });

    test('timeout → model_timeout', () async {
      delay = const Duration(seconds: 2);
      await expectLater(
        IoHttpPoster().post(url, headers: const {}, body: '{}', timeout: const Duration(milliseconds: 200)),
        throwsA(isA<AiException>().having((e) => e.code, 'code', 'model_timeout')),
      );
    });

    test('cancel → AiCancelled (before and during)', () async {
      await expectLater(
        IoHttpPoster().post(url, headers: const {}, body: '{}', timeout: const Duration(seconds: 5), cancel: CancelToken()..cancel()),
        throwsA(isA<AiCancelled>()),
      );
      delay = const Duration(seconds: 2);
      final token = CancelToken();
      final f = IoHttpPoster().post(url, headers: const {}, body: '{}', timeout: const Duration(seconds: 5), cancel: token);
      Timer(const Duration(milliseconds: 100), token.cancel);
      await expectLater(f, throwsA(isA<AiCancelled>()));
    });

    test('connection refused → network', () async {
      final port = server.port;
      await server.close(force: true);
      await expectLater(
        IoHttpPoster().post(Uri.parse('http://127.0.0.1:$port/'), headers: const {}, body: '{}', timeout: const Duration(seconds: 5)),
        throwsA(isA<AiException>().having((e) => e.code, 'code', 'network')),
      );
    });
  });
}
