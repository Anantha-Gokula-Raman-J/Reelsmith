/// Parses OpenAI-style tool calls, tolerating the quirks free models produce
/// (object arguments, fenced JSON, calls written into the text content).
library;

import 'dart:convert';

import 'transport.dart';

class ParsedToolCall {
  const ParsedToolCall(this.id, this.name, this.args, [this.error]);
  final String id;
  final String name;

  /// Null when [error] is set.
  final JsonMap? args;
  final String? error;
}

abstract final class ToolCallParser {
  static final _fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```');

  static List<ParsedToolCall> parse(JsonMap message) {
    final result = <ParsedToolCall>[];
    final calls = message['tool_calls'];
    if (calls is List && calls.isNotEmpty) {
      var i = 0;
      for (final call in calls) {
        i++;
        final c = call is Map ? call : const {};
        final fn = c['function'] is Map ? c['function'] as Map : const {};
        final name = (fn['name'] ?? c['name'])?.toString().trim() ?? '';
        final rawId = c['id']?.toString() ?? '';
        final id = rawId.isEmpty ? 'call_$i' : rawId;
        if (name.isEmpty) {
          result.add(ParsedToolCall(id, '?', null, 'tool call without a name'));
          continue;
        }
        final (args, err) = _parseArgs(fn.containsKey('arguments') ? fn['arguments'] : c['arguments']);
        result.add(ParsedToolCall(id, name, args, err));
      }
      return result;
    }

    // Some models write the call into the text content instead.
    final content = message['content']?.toString() ?? '';
    if (content.trim().isEmpty) return result;
    final candidates = [for (final m in _fenced.allMatches(content)) m.group(1)!];
    final trimmed = content.trimLeft();
    if (candidates.isEmpty && (trimmed.startsWith('{') || trimmed.startsWith('['))) candidates.add(content);
    var n = 0;
    for (final c in candidates) {
      Object? node;
      try {
        node = jsonDecode(c);
      } catch (_) {
        continue;
      }
      final items = node is List ? node : [node];
      for (final item in items) {
        if (item is! Map) continue;
        final fn = item['function'] is Map ? item['function'] as Map : const {};
        final name = (item['name'] ?? item['tool'] ?? fn['name'])?.toString();
        if (name == null || name.trim().isEmpty) continue;
        final (args, err) = _parseArgs(item['arguments'] ?? item['parameters'] ?? item['args'] ?? fn['arguments']);
        result.add(ParsedToolCall('inline_${++n}', name.trim(), args, err));
      }
    }
    return result;
  }

  static (JsonMap?, String?) _parseArgs(Object? raw) {
    switch (raw) {
      case null:
        return (<String, Object?>{}, null);
      case Map():
        return ((jsonClone(raw) as Map).cast<String, Object?>(), null);
      case String():
        var s = raw.trim();
        if (s.isEmpty || s == 'null') return (<String, Object?>{}, null);
        final fenced = _fenced.firstMatch(s);
        if (fenced != null) s = fenced.group(1)!;
        try {
          final parsed = jsonDecode(s);
          return parsed is Map ? (parsed.cast<String, Object?>(), null) : (null, 'arguments must be a JSON object');
        } catch (_) {
          return (null, 'arguments are not valid JSON');
        }
      default:
        return (null, 'arguments must be a JSON object');
    }
  }
}
