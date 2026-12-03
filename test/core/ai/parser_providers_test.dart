import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/providers.dart';
import 'package:reelsmith/core/ai/tool_call_parser.dart';

void main() {
  group('ToolCallParser', () {
    test('standard tool_calls with string arguments', () {
      final calls = ToolCallParser.parse({
        'tool_calls': [
          {
            'id': 'a',
            'function': {'name': 'trim', 'arguments': '{"start_s":1,"end_s":2}'},
          },
          {
            'function': {'name': ' mute ', 'arguments': ''},
          },
          {
            'id': 'c',
            'function': {'name': 'seek', 'arguments': 'null'},
          },
        ],
      });
      expect(calls.map((c) => c.id), ['a', 'call_2', 'c']);
      expect(calls[0].args, {'start_s': 1, 'end_s': 2});
      expect(calls[1].name, 'mute');
      expect(calls[1].args, isEmpty);
      expect(calls[2].args, isEmpty);
    });

    test('object arguments, top-level name/arguments, fenced arguments', () {
      final calls = ToolCallParser.parse({
        'tool_calls': [
          {
            'function': {
              'name': 'set_speed',
              'arguments': {'speed': 2},
            },
          },
          {
            'name': 'rotate',
            'arguments': {'degrees': 90},
          },
          {
            'function': {'name': 'flip', 'arguments': '```json\n{"direction":"horizontal"}\n```'},
          },
          {
            'function': <String, Object?>{'name': 'clear_trim'},
          },
        ],
      });
      expect(calls[0].args, {'speed': 2});
      expect(calls[1].name, 'rotate');
      expect(calls[1].args, {'degrees': 90});
      expect(calls[2].args, {'direction': 'horizontal'});
      expect(calls[3].args, isEmpty);
    });

    test('bad JSON, non-object arguments and missing names become errors', () {
      final calls = ToolCallParser.parse({
        'tool_calls': [
          {
            'id': 'x',
            'function': {'name': 'trim', 'arguments': '{start'},
          },
          {
            'function': {'name': 'trim', 'arguments': '[1,2]'},
          },
          {
            'function': {'name': 'trim', 'arguments': 5},
          },
          {
            'function': {'name': ''},
          },
          'junk',
        ],
      });
      expect(calls[0].error, 'arguments are not valid JSON');
      expect(calls[0].args, isNull);
      expect(calls[1].error, 'arguments must be a JSON object');
      expect(calls[2].error, 'arguments must be a JSON object');
      expect(calls[3].name, '?');
      expect(calls[3].error, isNotNull);
      expect(calls[4].error, 'tool call without a name');
    });

    test('calls written into content: fenced, bare object, array', () {
      final fenced = ToolCallParser.parse({
        'content': 'Sure!\n```json\n{"name":"mute","arguments":{"muted":true}}\n```\nand ```{"tool":"seek","parameters":{"time_s":3}}```',
      });
      expect(fenced.map((c) => c.name), ['mute', 'seek']);
      expect(fenced.map((c) => c.id), ['inline_1', 'inline_2']);
      expect(fenced[1].args, {'time_s': 3});
      final bare = ToolCallParser.parse({'content': '[{"function":{"name":"flip","arguments":"{\\"direction\\":\\"vertical\\"}"}}, 3, {"x":1}]'});
      expect(bare.single.name, 'flip');
      expect(bare.single.args, {'direction': 'vertical'});
      final args = ToolCallParser.parse({'content': '{"name":"trim","args":{"start_s":0,"end_s":1}}'});
      expect(args.single.args, {'start_s': 0, 'end_s': 1});
    });

    test('plain text and broken fenced JSON yield no calls', () {
      expect(ToolCallParser.parse({'content': 'Done, trimmed.'}), isEmpty);
      expect(ToolCallParser.parse({'content': '```json\n{oops\n```'}), isEmpty);
      expect(ToolCallParser.parse({'content': null}), isEmpty);
      expect(ToolCallParser.parse({'tool_calls': <Object>[], 'content': ''}), isEmpty);
    });
  });

  group('AiProviders', () {
    test('catalog order and lookup', () {
      expect(AiProviders.all.first.mode, AiMode.openai);
      expect(AiProviders.all.last.mode, AiMode.offline);
      for (final m in AiMode.values) {
        expect(AiProviders.forMode(m).mode, m);
      }
      expect(AiProviders.offline.isNetwork, isFalse);
      expect(AiProviders.anthropic.isNetwork, isTrue);
      expect(AiProviders.anthropic.defaultModel, 'claude-opus-5-5');
      expect(AiProviders.anthropic.suggestedModels.map((m) => m.id), ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5']);
      expect(AiProviders.openrouter.suggestedModels.every((m) => AiModelInfo.looksFree(m.id)), isTrue);
    });

    test('detect by key prefix', () {
      expect(AiProviders.detect('sk-ant-api03-x'), AiMode.anthropic);
      expect(AiProviders.detect(' sk-or-v1-x '), AiMode.openrouter);
      expect(AiProviders.detect('AIzaSyX'), AiMode.gemini);
      expect(AiProviders.detect('sk-proj-x'), AiMode.openai);
      expect(AiProviders.detect('gsk_x'), isNull);
      expect(AiProviders.detect(null), isNull);
    });

    test('allows: non-empty, short, no whitespace, free-only on OpenRouter', () {
      expect(AiProviders.allows(AiProviders.openai, 'gpt-5'), isTrue);
      expect(AiProviders.allows(AiProviders.openai, ''), isFalse);
      expect(AiProviders.allows(AiProviders.openai, null), isFalse);
      expect(AiProviders.allows(AiProviders.openai, 'gpt 5'), isFalse);
      expect(AiProviders.allows(AiProviders.openai, 'x' * 121), isFalse);
      expect(AiProviders.allows(AiProviders.openrouter, 'openai/gpt-5'), isFalse);
      expect(AiProviders.allows(AiProviders.openrouter, 'meta/llama:free'), isTrue);
      expect(AiProviders.allows(AiProviders.openrouter, 'openrouter/free'), isTrue);
    });

    test('chatEndpoint normalises and enforces https except localhost', () {
      expect(AiProviders.chatEndpoint('https://api.groq.com/openai/v1/'), 'https://api.groq.com/openai/v1/chat/completions');
      expect(AiProviders.chatEndpoint('https://x.ai/v1/chat/completions'), 'https://x.ai/v1/chat/completions');
      expect(AiProviders.chatEndpoint('http://localhost:11434/v1'), 'http://localhost:11434/v1/chat/completions');
      expect(AiProviders.chatEndpoint('http://10.0.2.2:1234/v1'), isNotNull);
      expect(AiProviders.chatEndpoint('http://127.0.0.1/v1'), isNotNull);
      expect(AiProviders.chatEndpoint('http://[::1]:8080/v1'), isNotNull);
      expect(AiProviders.chatEndpoint('http://api.example.com/v1'), isNull);
      expect(AiProviders.chatEndpoint('ftp://x/v1'), isNull);
      expect(AiProviders.chatEndpoint('not a url'), isNull);
      expect(AiProviders.chatEndpoint(''), isNull);
      expect(AiProviders.chatEndpoint(null), isNull);
      expect(AiProviders.isLocalHost('LOCALHOST'), isTrue);
      expect(AiProviders.isLocalHost('example.com'), isFalse);
    });
  });
}
