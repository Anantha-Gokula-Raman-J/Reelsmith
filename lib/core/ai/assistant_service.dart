/// Turns a chat message into validated editor actions. Each round sends text
/// only: the system prompt, the clip metadata and the trimmed conversation
/// (including tool calls and results). The model never sees the video; it can
/// only call tools, which the registry validates and the host runs locally.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/edit_spec.dart';
import 'editor_host.dart';
import 'offline_planner.dart';
import 'privacy_guard.dart';
import 'providers.dart';
import 'tool_call_parser.dart';
import 'tool_executor.dart';
import 'tools.dart';
import 'transport.dart';

enum AiEntryKind { user, assistant, step, error, info }

class AiChatEntry {
  AiChatEntry(this.kind, this.text, {this.tool, this.ok = true, DateTime? time}) : time = time ?? DateTime.now();
  final AiEntryKind kind;
  final String text;

  /// Tool name for [AiEntryKind.step] (`model` for transport switches).
  final String? tool;
  final bool ok;
  final DateTime time;
}

class AssistantService extends ChangeNotifier {
  AssistantService({
    required this.host,
    required ChatTransport Function() transport,
    required String Function() model,
    ChatTransport? offlineFallback,
    this.maxRounds = 6,
    this.maxToolCallsPerTurn = 12,
    this.historyLimit = 24,
  }) : _transport = transport,
       _model = model,
       _offline = offlineFallback ?? OfflinePlanner();

  static const systemPrompt = '''
You are the assistant inside Reelsmith, a private on-device video editor.
You NEVER see the video. You get a text description of the clip (duration, size, frame rate, codecs, audio, current edits) and you operate the editor ONLY by calling the provided tools. Every call is validated and run on the user's device.
Rules:
- Map the request to the smallest sequence of tool calls. Times are seconds from the start of the clip.
- Edits (trim, speed, rotate, crop, resolution, volume...) change the current edit; export tools add a job to the queue with the edits at that moment, so edit first and export last.
- "Vertical"/Reels/TikTok/Shorts means crop_aspect 9:16; "square" means 1:1. Never ask for upscaling above the source.
- If the request is ambiguous, ask ONE short clarifying question instead of calling tools.
- If something is impossible with the tools, say so plainly and offer the closest option.
- Never claim an edit succeeded until a tool result says "ok": true. If a tool fails, explain briefly and try an alternative once.
- Final replies: 1-3 short sentences, no markdown tables.''';

  final AiEditorHost host;
  final ChatTransport Function() _transport;
  final String Function() _model;
  final ChatTransport _offline;
  final int maxRounds;
  final int maxToolCallsPerTurn;
  final int historyLimit;

  final _entries = <AiChatEntry>[];
  final _history = <JsonMap>[];
  final _sent = <String>[];
  CancelToken? _cancel;
  bool _running = false;
  EditSpec? _reviewBase;
  bool _pendingReview = false;
  String? _activeModel;

  List<AiChatEntry> get entries => List.unmodifiable(_entries);
  bool get running => _running;

  /// Exact message payloads sent to an online model (last 20, memory only).
  List<String> get sentPayloadLog => List.unmodifiable(_sent);
  String? get lastSentPayload => _sent.isEmpty ? null : _sent.last;

  /// Model of the current/last turn.
  String? get activeModel => _activeModel;

  /// True after a turn changed the edit; resolve with [acceptReview]/[rejectReview].
  bool get hasPendingReview => _pendingReview;

  void _add(AiChatEntry e) {
    _entries.add(e);
    notifyListeners();
  }

  void clear() {
    if (_running) return;
    _history.clear();
    _entries.clear();
    notifyListeners();
  }

  void cancel() => _cancel?.cancel();

  void acceptReview() {
    _reviewBase = null;
    if (!_pendingReview) return;
    _pendingReview = false;
    notifyListeners();
  }

  /// Restores the edit from before the AI turn.
  void rejectReview() {
    final base = _reviewBase;
    _reviewBase = null;
    if (!_pendingReview) return;
    _pendingReview = false;
    if (base != null) host.applyEdit(base);
    _add(AiChatEntry(AiEntryKind.info, 'Changes undone.'));
  }

  /// The exact system message that is sent (also shown in "What the AI sees").
  String buildContext() => '$systemPrompt\n\n${OfflinePlanner.contextMarker}${jsonEncode(host.state.describe())}';

  /// Runs one turn. Never throws.
  Future<void> send(String text) async {
    final input = text.trim();
    if (input.isEmpty || _running) return;
    try {
      PrivacyGuard.inspectString(input);
    } on PrivacyViolation catch (e) {
      _add(AiChatEntry(AiEntryKind.error, '${e.message} Only plain text instructions are sent to the AI.', ok: false));
      return;
    }
    acceptReview(); // a new request keeps the previous changes
    _running = true;
    final cancel = _cancel = CancelToken();
    _add(AiChatEntry(AiEntryKind.user, input));
    _history.add({'role': 'user', 'content': input});
    var model = _activeModel = _model();
    var transport = _transport();
    var toolCalls = 0;
    try {
      for (var round = 0; round < maxRounds; round++) {
        final registry = AiToolRegistry.forState(host.state);
        final messages = <JsonMap>[
          {'role': 'system', 'content': buildContext()},
          for (final m in _trimmedHistory()) jsonClone(m) as JsonMap,
        ];
        final tools = registry.openAiTools();
        ChatReply reply;
        try {
          if (transport.isNetwork) {
            PrivacyGuard.assertTextOnly(messages);
            _recordSent(jsonEncode(messages));
          }
          reply = await transport.complete(messages, tools, model, cancel: cancel);
        } on PrivacyViolation catch (e) {
          throw AiException('privacy_violation', e.message);
        } on AiException catch (e) {
          if (!transport.isNetwork) rethrow;
          if (AiException.setupCodes.contains(e.code)) {
            // Nothing left the device: the service is not set up yet.
            if (_sent.isNotEmpty) _sent.removeLast();
            _add(AiChatEntry(AiEntryKind.step, '${transport.displayName} is not set up yet; using the on-device assistant', tool: 'model'));
          } else if (AiException.retryableCodes.contains(e.code)) {
            _add(AiChatEntry(AiEntryKind.step, 'Online models unavailable (${e.code}); finishing on the device', tool: 'model'));
          } else {
            rethrow;
          }
          transport = _offline;
          model = _activeModel = AiProviders.offlineModel;
          reply = await transport.complete(messages, tools, model, cancel: cancel);
        }
        cancel.throwIfCancelled();

        final msg = reply.message;
        final calls = ToolCallParser.parse(msg);
        if (calls.isEmpty) {
          var answer = msg['content']?.toString().trim() ?? '';
          if (answer.isEmpty) answer = 'Done.';
          _history.add({'role': 'assistant', 'content': answer});
          _add(AiChatEntry(AiEntryKind.assistant, answer));
          return;
        }

        _history.add({
          'role': 'assistant',
          'content': msg['content']?.toString() ?? '',
          'tool_calls': [
            for (final c in calls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': jsonEncode(c.args ?? const <String, Object?>{})},
              },
          ],
        });
        for (final call in calls) {
          AiToolResult result;
          if (cancel.isCancelled) {
            result = const AiToolResult.fail('cancelled');
          } else if (++toolCalls > maxToolCallsPerTurn) {
            result = const AiToolResult.fail('too many tool calls in one turn');
          } else if (call.error != null) {
            result = AiToolResult.fail('invalid call: ${call.error}');
          } else {
            final (valid, error) = AiToolRegistry.forState(host.state).validate(call.name, call.args);
            if (valid == null) {
              result = AiToolResult.fail('invalid call: $error');
            } else {
              if (valid.tool.mutates && _reviewBase == null) _reviewBase = host.state.edit;
              result = await AiToolExecutor.run(host, valid);
            }
          }
          _add(AiChatEntry(AiEntryKind.step, _stepText(call.name, registry[call.name]?.label, result), tool: call.name, ok: result.ok));
          _history.add({'role': 'tool', 'tool_call_id': call.id, 'content': jsonEncode(result.toJson())});
        }
        cancel.throwIfCancelled();
      }
      _add(AiChatEntry(AiEntryKind.assistant, 'I stopped after several steps to stay safe. Tell me if you want more changes.'));
    } on AiCancelled {
      _dropDanglingUser();
      _add(AiChatEntry(AiEntryKind.info, 'Stopped.'));
    } on AiException catch (e) {
      _dropDanglingUser();
      _add(AiChatEntry(AiEntryKind.error, e.userMessage, ok: false));
    } catch (_) {
      _dropDanglingUser();
      _add(AiChatEntry(AiEntryKind.error, 'Something went wrong in the assistant. Your clip is unchanged by this message.', ok: false));
    } finally {
      final base = _reviewBase;
      _pendingReview = base != null && !sameEdit(base, host.state.edit);
      if (!_pendingReview) _reviewBase = null;
      _running = false;
      _cancel = null;
      notifyListeners();
    }
  }

  void _recordSent(String payload) {
    _sent.add(payload);
    if (_sent.length > 20) _sent.removeAt(0);
  }

  /// Drops an unanswered user message so the next turn starts clean.
  void _dropDanglingUser() {
    if (_history.isNotEmpty && _history.last['role'] == 'user') _history.removeLast();
  }

  static String _stepText(String tool, String? label, AiToolResult r) {
    var name = label ?? tool.replaceAll('_', ' ');
    if (name.isEmpty) name = 'Step';
    name = name[0].toUpperCase() + name.substring(1);
    return r.ok ? '$name: ${r.message}' : '$name failed: ${r.message}';
  }

  /// The last [historyLimit] messages, never starting inside a tool exchange.
  List<JsonMap> _trimmedHistory() {
    var start = _history.length - historyLimit;
    if (start < 0) start = 0;
    while (start < _history.length && _history[start]['role'] != 'user') {
      start++;
    }
    if (start >= _history.length) {
      start = _history.lastIndexWhere((m) => m['role'] == 'user');
      if (start < 0) start = 0;
    }
    return _history.sublist(start);
  }
}
