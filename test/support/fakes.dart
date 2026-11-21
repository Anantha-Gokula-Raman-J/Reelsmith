import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/progress_parser.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/features/editor/preview_player.dart';

/// ffprobe JSON fixtures covering common and awkward sources.
class Fixtures {
  static String mp4H264({double duration = 120.5, int size = 52428800, int width = 1920, int height = 1080}) =>
      '''
{"streams":[
 {"index":0,"codec_name":"h264","codec_type":"video","width":$width,"height":$height,"pix_fmt":"yuv420p","avg_frame_rate":"30000/1001","r_frame_rate":"30000/1001","field_order":"progressive","disposition":{"attached_pic":0}},
 {"index":1,"codec_name":"aac","codec_type":"audio","channels":2,"sample_rate":"48000","bit_rate":"192000","disposition":{"attached_pic":0}}
],"format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","duration":"$duration","size":"$size","bit_rate":"3480000"}}''';

  /// MPEG-TS broadcast capture: interlaced, AC3 audio, no format duration on
  /// the stream, subtitles (dvb), and a rotation side-data entry.
  static const tsInterlaced = '''
{"streams":[
 {"index":0,"codec_name":"mpeg2video","codec_type":"video","width":1440,"height":1080,"pix_fmt":"yuv420p","avg_frame_rate":"25/1","field_order":"tt","disposition":{}},
 {"index":1,"codec_name":"ac3","codec_type":"audio","channels":6,"sample_rate":"48000","disposition":{}},
 {"index":2,"codec_name":"dvb_subtitle","codec_type":"subtitle","disposition":{}}
],"format":{"format_name":"mpegts","duration":"3600.040000","size":"4294967296"}}''';

  /// Phone video: HEVC 10-bit, rotated 90° via display matrix, plus cover art.
  static const phoneRotated = '''
{"streams":[
 {"index":0,"codec_name":"mjpeg","codec_type":"video","width":320,"height":320,"disposition":{"attached_pic":1}},
 {"index":1,"codec_name":"hevc","codec_type":"video","width":3840,"height":2160,"pix_fmt":"yuv420p10le","avg_frame_rate":"60/1","side_data_list":[{"side_data_type":"Display Matrix","rotation":-90}],"disposition":{"attached_pic":0}},
 {"index":2,"codec_name":"aac","codec_type":"audio","channels":2,"disposition":{}}
],"format":{"format_name":"mov,mp4","duration":"15.0","size":"60000000"}}''';

  static const noAudio = '''
{"streams":[{"index":0,"codec_name":"vp9","codec_type":"video","width":1280,"height":720,"pix_fmt":"yuv420p","avg_frame_rate":"0/0","r_frame_rate":"24/1"}],
 "format":{"format_name":"matroska,webm","duration":"N/A","size":"1000"}}''';

  static const audioOnly = '''
{"streams":[{"index":0,"codec_name":"pcm_s16le","codec_type":"audio","channels":2}],"format":{"format_name":"wav","duration":"10","size":"1764000"}}''';

  static MediaInfo media(String path, [String? json]) => MediaInfo.parse(path, json ?? mp4H264());
}

/// Scripted executor: each run emits progress steps then returns [exitCode].
class FakeExecutor implements MediaExecutor {
  FakeExecutor({this.steps = 4, this.exitCodes = const [], this.stepDelay = Duration.zero, this.writeOutput = true, this.outputBytes = 100});

  final int steps;
  final List<int> exitCodes; // per call; defaults to 0 when exhausted
  final Duration stepDelay;
  final bool writeOutput;
  final int outputBytes;
  final calls = <List<String>>[];
  final tasks = <Map<String, Object?>?>[];
  int _running = 0;
  int maxConcurrent = 0;
  final _gates = <Completer<void>>[];

  /// When true, runs block until [releaseAll] is called.
  bool hold = false;

  void releaseAll() {
    for (final g in _gates) {
      if (!g.isCompleted) g.complete();
    }
    _gates.clear();
  }

  @override
  Future<RunResult> run(BuiltCommand cmd, {void Function(ProgressSample sample)? onProgress, void Function(String line)? onLog, CancelToken? cancel}) async {
    tasks.add(cmd.task);
    final args = cmd.args.isNotEmpty ? cmd.args : [(cmd.task?['output'] ?? cmd.task?['pattern'] ?? '').toString()];
    final index = calls.length;
    calls.add(args);
    _running++;
    if (_running > maxConcurrent) maxConcurrent = _running;
    try {
      if (hold) {
        final g = Completer<void>();
        _gates.add(g);
        await Future.any([g.future, if (cancel != null) cancel.whenCancelled]);
      }
      for (var i = 1; i <= steps; i++) {
        if (cancel?.isCancelled ?? false) return const RunResult(exitCode: 255, stderrTail: 'Exiting normally, received signal 2.', cancelled: true);
        if (stepDelay > Duration.zero) await Future<void>.delayed(stepDelay);
        onProgress?.call(
          ProgressSample(
            outTime: Duration(seconds: i * 10),
            speed: 2.0,
            done: i == steps,
          ),
        );
      }
      if (cancel?.isCancelled ?? false) return const RunResult(exitCode: 255, stderrTail: '', cancelled: true);
      final code = index < exitCodes.length ? exitCodes[index] : 0;
      final out = args.isEmpty ? null : args.last;
      if (code == 0 && writeOutput && out != null && !out.contains('%')) {
        final f = File(out);
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(List.filled(outputBytes, 7));
      } else if (code != 0 && out != null && !out.contains('%')) {
        // Simulate ffmpeg leaving a partial file behind.
        final f = File(out);
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync([1, 2, 3]);
        onLog?.call('[h264_nvenc @ 000001] OpenEncodeSessionEx failed: unsupported device (2): (no details)');
        onLog?.call('Error initializing output stream 0:0 -- Error while opening encoder');
      }
      return RunResult(exitCode: code, stderrTail: code == 0 ? '' : 'Error while opening encoder for output stream #0:0');
    } finally {
      _running--;
    }
  }
}

class FakePreviewPlayer implements PreviewPlayer {
  final _pos = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _size = StreamController<Size>.broadcast();
  final _completed = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Size _videoSize = Size.zero;
  bool _isPlaying = false;
  String? opened;
  final openedAll = <String>[];
  final seeks = <Duration>[];
  final fastSeeks = <Duration>[];
  double volume = 100;
  double rate = 1;
  bool looping = false;
  bool disposed = false;

  @override
  Stream<Duration> get positionStream => _pos.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<Duration> get durationStream => _dur.stream;
  @override
  Stream<Size> get videoSizeStream => _size.stream;
  @override
  Stream<void> get completedStream => _completed.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get playing => _isPlaying;
  @override
  Size get videoSize => _videoSize;

  /// Test hooks: simulate what the native player reports.
  void emitDuration(Duration d) {
    _duration = d;
    _dur.add(d);
  }

  void emitSize(Size s) {
    _videoSize = s;
    _size.add(s);
  }

  void emitCompleted() {
    _setPlaying(false);
    _completed.add(null);
  }

  void emitError(String message) => _errors.add(message);

  @override
  Future<void> open(String path) async {
    opened = path;
    openedAll.add(path);
  }

  @override
  Future<void> play() async => _setPlaying(true);
  @override
  Future<void> pause() async => _setPlaying(false);
  @override
  Future<void> playOrPause() async => _setPlaying(!_isPlaying);
  void _setPlaying(bool v) {
    _isPlaying = v;
    _playing.add(v);
  }

  @override
  Future<void> seek(Duration to, {bool fast = false}) async {
    (fast ? fastSeeks : seeks).add(to);
    _position = to;
    _pos.add(to);
  }

  @override
  Future<void> setRate(double rate) async => this.rate = rate;
  @override
  Future<void> setVolume(double percent) async => volume = percent;
  @override
  Future<void> setLooping(bool loop) async => looping = loop;
  @override
  Widget buildView(BuildContext context, {BoxFit fit = BoxFit.contain}) => ColoredBox(
    color: Colors.black,
    child: SizedBox.expand(key: ValueKey('fakeVideo-${fit.name}')),
  );
  @override
  Future<void> dispose() async {
    disposed = true;
    await _pos.close();
    await _playing.close();
    await _dur.close();
    await _size.close();
    await _completed.close();
    await _errors.close();
  }
}

/// Minimal engine for widget/controller tests (no processes, no channels).
class FakeEngine implements MediaEngine {
  FakeEngine({EngineCapabilities? caps, this.outputRoots, MediaExecutor? executor, MediaCommandFactory? commands, this.label = 'Fake engine'})
    : caps = caps ?? EngineCapabilities.ffmpeg,
      executor = executor ?? FakeExecutor(),
      commands = commands ?? const CommandBuilder();

  @override
  final EngineCapabilities caps;
  @override
  final OutputRoots? outputRoots;
  @override
  final MediaExecutor executor;
  @override
  final MediaCommandFactory commands;
  @override
  final String label;
  final opened = <String>[];
  final shared = <String>[];

  /// Android-like capabilities (MP4 only, H.264/HEVC, GIF only, share).
  static EngineCapabilities androidCaps() => EngineCapabilities(
    containers: const {OutputContainer.mp4},
    codecs: const {VideoCodec.h264, VideoCodec.hevc},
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
  );

  @override
  String get tempDir => Directory.systemTemp.path;
  @override
  Future<MediaInfo> probe(String path) async => Fixtures.media(path);
  @override
  Future<String?> thumbnail(String input, Duration at, {int height = 90}) async => null;
  @override
  Future<List<String?>> filmstrip(String input, Duration duration, int count, {int height = 72}) async => List.filled(count, null);
  @override
  bool isAvailable(VideoCodec codec, EncoderBackend backend) => backend == EncoderBackend.cpu && caps.codecs.contains(codec);
  @override
  bool get anyHardware => false;
  @override
  Future<void> redetect() async {}
  @override
  Future<void> open(String path) async => opened.add(path);
  @override
  Future<void> reveal(String path) async => opened.add(path);
  @override
  Future<void> share(String path) async => shared.add(path);
}
