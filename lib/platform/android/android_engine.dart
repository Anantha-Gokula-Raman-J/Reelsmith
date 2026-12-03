import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/engine/android_task_builder.dart';
import '../../core/engine/media_engine.dart';
import '../../core/ffmpeg/command_builder.dart';
import '../../core/ffmpeg/ffmpeg_runner.dart';
import '../../core/ffmpeg/progress_parser.dart';
import '../../core/models/media_info.dart';
import '../../core/models/options.dart';

/// Channel names shared with `android/app/src/main/kotlin/.../ReelsmithEngine.kt`.
const engineChannel = MethodChannel('reelsmith/engine');
const progressChannel = EventChannel('reelsmith/progress');

/// Android engine: Media3 Transformer (convert/trim/edit/merge/audio),
/// MediaMetadataRetriever (probe, thumbnails, snapshots, frames) and a
/// native GIF encoder, all in Kotlin behind [engineChannel].
class AndroidEngine implements MediaEngine {
  AndroidEngine._({required this.sdkInt, required this.device, required this.encoders, required this.dirs})
    : commands = AndroidTaskBuilder(encoders: encoders),
      executor = AndroidMediaExecutor();

  final int sdkInt;
  final String device;
  final Set<VideoCodec> encoders;

  /// files, cache, movies, pictures, music (absolute paths).
  final Map<String, String> dirs;

  @override
  final MediaCommandFactory commands;

  @override
  final AndroidMediaExecutor executor;

  /// Calls the native `init`, which reports SDK level, encoders and folders.
  static Future<AndroidEngine> create() async {
    final Map<Object?, Object?>? r;
    try {
      r = await engineChannel.invokeMapMethod<Object?, Object?>('init');
    } on PlatformException catch (e) {
      throw EngineException('Media engine failed to start: ${e.message}');
    }
    if (r == null) throw const EngineException('Media engine failed to start.');
    final mimes = (r['encoders'] as List?)?.cast<String>() ?? const [];
    final enc = {
      for (final c in AndroidTaskBuilder.mp4Codecs)
        if (mimes.contains(AndroidTaskBuilder.videoMime(c))) c,
    };
    return AndroidEngine._(
      sdkInt: (r['sdk'] as num?)?.toInt() ?? 0,
      device: (r['device'] ?? 'Android').toString(),
      encoders: enc.isEmpty ? {VideoCodec.h264} : enc,
      dirs: (r['dirs'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
    );
  }

  /// Settings folder before the engine is fully created (used by main).
  static Future<String> filesDir() async => (await engineChannel.invokeMethod<String>('filesDir')) ?? '.';

  /// Videos shared to / opened with the app from other apps (SEND,
  /// SEND_MULTIPLE, VIEW): first the ones that launched it (`sharedUris`), then
  /// any that arrive while it runs (native → Dart `shared`). `file://` URIs are
  /// turned into paths; content URIs are passed through. "Open with" (VIEW)
  /// deliveries go to [onView] when given — the app plays them — and shares
  /// (SEND / SEND_MULTIPLE) to [onUris]. Payload: `{uris: [...], view: bool}`
  /// (a bare list from older native code counts as a share).
  static Future<void> listenShared(void Function(List<String> uris) onUris, {void Function(List<String> uris)? onView}) async {
    void deliver(Object? raw) {
      final uris = raw is Map ? raw['uris'] : raw;
      final view = raw is Map && raw['view'] == true;
      final list = [
        for (final u in (uris as List?)?.cast<String>() ?? const <String>[])
          if (u.startsWith('file://')) Uri.parse(u).toFilePath(windows: false) else u,
      ];
      if (list.isEmpty) return;
      (view && onView != null ? onView : onUris)(list);
    }

    engineChannel.setMethodCallHandler((call) async {
      if (call.method == 'shared') deliver(call.arguments);
      return null;
    });
    deliver(await engineChannel.invokeMethod<Object?>('sharedUris'));
  }

  @override
  String get label => 'Media3 · Android ${_release(sdkInt)}';

  static String _release(int sdk) => switch (sdk) {
    >= 37 => '17',
    36 => '16',
    35 => '15',
    34 => '14',
    33 => '13',
    32 || 31 => '12',
    30 => '11',
    29 => '10',
    28 => '9',
    27 || 26 => '8',
    25 || 24 => '7',
    _ => 'API $sdk',
  };

  @override
  EngineCapabilities get caps => EngineCapabilities(
    containers: const {OutputContainer.mp4},
    codecs: encoders,
    qualities: QualityMode.values.toSet(),
    audioModes: const {AudioMode.auto, AudioMode.aac, AudioMode.none},
    animatedFormats: const {AnimatedFormat.gif},
    audioFormats: const {AudioExportFormat.m4a},
    snapshotFormats: SnapshotFormat.values.toSet(),
    backendChoice: false,
    cpuPresets: false,
    tenBit: false,
    subtitles: false,
    metadataToggle: false,
    deinterlace: false,
    customOutputFolder: false,
    revealInFolder: false,
    share: true,
    audioBitrate: false,
    gifDither: true,
  );

  @override
  OutputRoots get outputRoots => OutputRoots(videos: dirs['movies']!, pictures: dirs['pictures']!, music: dirs['music']!);

  @override
  String get tempDir => dirs['cache'] ?? '.';

  @override
  Future<MediaInfo> probe(String path) async {
    try {
      final m = await engineChannel.invokeMapMethod<Object?, Object?>('probe', {'uri': path});
      if (m == null) throw const EngineException('Unsupported or corrupt file');
      return MediaInfo.fromAndroid(path, m);
    } on PlatformException catch (e) {
      throw EngineException(e.message ?? 'Unsupported or corrupt file');
    }
  }

  @override
  Future<String?> thumbnail(String input, Duration at, {int height = 90}) async {
    try {
      return await engineChannel.invokeMethod<String>('thumbnail', {'uri': input, 'atMs': at.inMilliseconds, 'height': height});
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<List<String?>> filmstrip(String input, Duration duration, int count, {int height = 72}) async {
    if (duration <= Duration.zero || count <= 0) return const [];
    // One native call reusing a single MediaMetadataRetriever (opening one per
    // frame is slow for content:// sources).
    try {
      final list = await engineChannel.invokeListMethod<String?>('filmstrip', {
        'uri': input,
        'durationMs': duration.inMilliseconds,
        'count': count,
        'height': height,
      });
      return list ?? const [];
    } on PlatformException {
      return List.filled(count, null);
    }
  }

  @override
  bool isAvailable(VideoCodec codec, EncoderBackend backend) => backend == EncoderBackend.cpu && encoders.contains(codec);

  @override
  bool get anyHardware => true;

  @override
  Future<void> redetect() async {}

  @override
  Future<void> open(String path) => engineChannel.invokeMethod('open', {'path': path});

  @override
  Future<void> reveal(String path) => open(path);

  @override
  Future<void> share(String path) => engineChannel.invokeMethod('share', {'path': path});

  /// System document picker (multiple videos). Returns content:// URIs.
  Future<List<String>> pickVideos() async => (await engineChannel.invokeListMethod<String>('pickVideos')) ?? const [];

  /// System folder picker; returns the video URIs inside (optionally recursive).
  Future<List<String>> pickFolder({bool recursive = false}) async =>
      (await engineChannel.invokeListMethod<String>('pickFolder', {'recursive': recursive})) ?? const [];
}

/// Runs task maps on the native engine, translating progress events into
/// [ProgressSample]s (fraction + derived speed) for the job queue.
class AndroidMediaExecutor implements MediaExecutor {
  AndroidMediaExecutor({MethodChannel? channel, Stream<Object?>? progress})
    : _channel = channel ?? engineChannel,
      _progress = progress ?? progressChannel.receiveBroadcastStream();

  final MethodChannel _channel;
  final Stream<Object?> _progress;
  static int _nextId = 1;

  @override
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel}) async {
    final task = cmd.task;
    if (task == null) return const RunResult(exitCode: -1, stderrTail: 'Nothing to run on Android (no task).');
    if (cancel?.isCancelled ?? false) return const RunResult(exitCode: -1, stderrTail: 'Cancelled', cancelled: true);
    final id = _nextId++;
    final watch = Stopwatch()..start();
    final sub = _progress.listen((e) {
      if (e is! Map || e['id'] != id) return;
      final f = (e['fraction'] as num?)?.toDouble();
      if (f == null) return;
      final out = Duration(microseconds: (cmd.expectedDuration.inMicroseconds * f).round());
      final secs = watch.elapsedMicroseconds / 1e6;
      onProgress?.call(ProgressSample(fraction: f, outTime: out, speed: secs > 0.5 && f > 0 ? out.inMicroseconds / 1e6 / secs : null));
      final msg = e['message'];
      if (msg is String && msg.isNotEmpty) onLog?.call(msg);
    });
    var cancelled = false, finished = false;
    cancel?.whenCancelled.then((_) {
      if (finished) return; // late cancel of a finished job: nothing to stop
      cancelled = true;
      // A failing native cancel must not become an unhandled async error.
      _channel.invokeMethod<void>('cancel', {'id': id}).catchError((_) {});
    });
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('run', {'id': id, 'task': task});
      final ok = r?['ok'] == true;
      if (r?['cancelled'] == true || cancelled) return const RunResult(exitCode: -1, stderrTail: 'Cancelled', cancelled: true);
      final err = (r?['error'] ?? '').toString();
      if (err.isNotEmpty) onLog?.call(err);
      return RunResult(exitCode: ok ? 0 : 1, stderrTail: ok ? '' : (err.isEmpty ? 'Processing failed' : err));
    } on PlatformException catch (e) {
      final msg = e.message ?? e.code;
      onLog?.call(msg);
      return RunResult(exitCode: 1, stderrTail: 'Error: $msg', cancelled: cancelled);
    } finally {
      finished = true;
      await sub.cancel();
    }
  }
}
