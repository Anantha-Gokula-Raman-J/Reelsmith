import 'dart:async';
import 'dart:convert';

import 'package:reelsmith/core/ai/ai.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/options.dart';

/// Android-like capabilities: MP4 only, M4A audio, GIF, no deinterlace.
final androidCaps = EngineCapabilities(
  containers: const {OutputContainer.mp4},
  codecs: const {VideoCodec.h264, VideoCodec.hevc},
  qualities: QualityMode.values.toSet(),
  audioModes: const {AudioMode.auto, AudioMode.aac, AudioMode.none},
  animatedFormats: const {AnimatedFormat.gif},
  audioFormats: const {AudioExportFormat.m4a},
  snapshotFormats: SnapshotFormat.values.toSet(),
  deinterlace: false,
);

AiClipState clip({
  EngineCapabilities? caps,
  double seconds = 60,
  int width = 1920,
  int height = 1080,
  bool hasAudio = true,
  EditSpec edit = EditSpec.empty,
  String? sourceName = 'Holiday Trip 2026.mp4',
}) => AiClipState(
  caps: caps ?? EngineCapabilities.ffmpeg,
  duration: Duration(milliseconds: (seconds * 1000).round()),
  width: width,
  height: height,
  fps: 29.97,
  hasAudio: hasAudio,
  videoCodec: 'h264',
  audioCodec: hasAudio ? 'aac' : null,
  edit: edit,
  sourceName: sourceName,
);

class FakeHost implements AiEditorHost {
  FakeHost([AiClipState? initial]) : _state = initial ?? clip();
  AiClipState _state;
  final applied = <EditSpec>[];
  final exports = <String>[];
  Object? throwOnExport;
  String? exportResult;

  @override
  AiClipState get state => _state;
  set state(AiClipState s) => _state = s;

  @override
  void applyEdit(EditSpec edit) {
    applied.add(edit);
    _state = _state.copyWith(edit: edit);
  }

  @override
  void seek(Duration position) => _state = _state.copyWith(playhead: position);

  String _job(String what) {
    if (throwOnExport != null) throw throwOnExport!;
    exports.add(what);
    return exportResult ?? 'added to the queue as job ${exports.length}';
  }

  @override
  FutureOr<String> exportVideo(OutputContainer container, QualityMode quality) => _job('video:${container.name}:${quality.name}');

  @override
  Future<String> exportGif({int? fps, int? width}) async => _job('gif:$fps:$width');

  @override
  FutureOr<String> snapshot(Duration at) => _job('snapshot:${at.inMilliseconds}');

  @override
  FutureOr<String> extractAudio(AudioExportFormat format) => _job('audio:${format.name}');
}

/// Replies from a script; records what each round received.
class ScriptedTransport implements ChatTransport {
  ScriptedTransport(this.script, {this.isNetwork = true, this.displayName = 'Fake AI'});
  final List<Object> script; // JsonMap reply, AiException, or Future<JsonMap> Function()
  final requests = <List<JsonMap>>[];
  final toolLists = <List<JsonMap>>[];
  final models = <String>[];
  @override
  final bool isNetwork;
  @override
  final String displayName;

  @override
  Future<ChatReply> complete(List<JsonMap> messages, List<JsonMap> tools, String model, {CancelToken? cancel}) async {
    requests.add(messages);
    toolLists.add(tools);
    models.add(model);
    if (script.isEmpty) return const ChatReply({'role': 'assistant', 'content': 'All done.'}, 'fake');
    final next = script.removeAt(0);
    if (next is Exception) throw next;
    if (next is Future<JsonMap> Function()) return ChatReply(await next(), model);
    return ChatReply(next as JsonMap, model);
  }
}

JsonMap toolCalls(List<(String, Map<String, Object?>)> calls, {String content = ''}) => {
  'role': 'assistant',
  'content': content,
  'tool_calls': [
    for (var i = 0; i < calls.length; i++)
      {
        'id': 'c${i + 1}_${calls[i].$1}',
        'type': 'function',
        'function': {'name': calls[i].$1, 'arguments': jsonEncode(calls[i].$2)},
      },
  ],
};

JsonMap say(String text) => {'role': 'assistant', 'content': text};

class PostedRequest {
  PostedRequest(this.url, this.headers, this.body, this.timeout);
  final Uri url;
  final Map<String, String> headers;
  final JsonMap body;
  final Duration timeout;
}

/// HttpPoster returning canned responses.
class FakePoster implements HttpPoster {
  FakePoster(this.responses);
  final List<Object> responses; // HttpResult or Exception
  final requests = <PostedRequest>[];

  @override
  Future<HttpResult> post(Uri url, {required Map<String, String> headers, required String body, required Duration timeout, CancelToken? cancel}) async {
    requests.add(PostedRequest(url, headers, (jsonDecode(body) as Map).cast(), timeout));
    final next = responses.removeAt(0);
    if (next is Exception) throw next;
    return next as HttpResult;
  }
}

HttpResult ok(Object json) => HttpResult(200, jsonEncode(json));

HttpResult openAiReply(JsonMap message, {String model = 'gpt-5-mini'}) => ok({
  'model': model,
  'choices': [
    {'message': message},
  ],
});
