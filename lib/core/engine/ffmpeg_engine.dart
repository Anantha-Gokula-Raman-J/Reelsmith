import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ffmpeg/command_builder.dart';
import '../ffmpeg/ffmpeg_runner.dart';
import '../ffmpeg/thumbnails.dart';
import '../ffmpeg/toolchain.dart';
import '../models/media_info.dart';
import '../models/options.dart';
import '../util/path_utils.dart';
import 'media_engine.dart';

/// Starts a detached helper process (Explorer); injectable for tests.
typedef ProcessStarter = Future<Object?> Function(String executable, List<String> args);

Future<Object?> _startProcess(String executable, List<String> args) => Process.start(executable, args);

Future<FfmpegToolchain> _locate(void Function(String status)? onStatus) => FfmpegToolchain.locate(onStatus: onStatus);

/// Windows engine: bundled ffmpeg.exe/ffprobe.exe run as child processes.
class FfmpegEngine implements MediaEngine {
  FfmpegEngine(this.toolchain, {@visibleForTesting ProcessStarter startProcess = _startProcess, @visibleForTesting String? thumbnailDir})
    : executor = ProcessFfmpegExecutor(toolchain.ffmpegPath),
      _start = startProcess,
      _thumbs = ThumbnailService(ffmpegPath: toolchain.ffmpegPath, cacheDir: thumbnailDir ?? joinPath(FfmpegToolchain.tempDir(), 'thumbs'));

  final FfmpegToolchain toolchain;
  final ThumbnailService _thumbs;
  final ProcessStarter _start;

  @override
  final ProcessFfmpegExecutor executor;

  @override
  final MediaCommandFactory commands = const CommandBuilder();

  /// Locate, verify and probe GPU encoders. Throws [EngineException].
  /// [locate] defaults to [FfmpegToolchain.locate] (overridable for tests).
  static Future<FfmpegEngine> create({
    void Function(String status)? onStatus,
    @visibleForTesting Future<FfmpegToolchain> Function(void Function(String status)? onStatus) locate = _locate,
  }) async {
    final tc = await locate(onStatus);
    onStatus?.call('Checking FFmpeg…');
    if (!await tc.verify()) {
      throw const EngineException('FFmpeg could not be started. Reinstall the app or put ffmpeg.exe on PATH.');
    }
    onStatus?.call('Detecting hardware encoders…');
    await tc.probeHardware();
    return FfmpegEngine(tc);
  }

  @override
  String get label => 'FFmpeg ${toolchain.version}';

  @override
  EngineCapabilities get caps => EngineCapabilities.ffmpeg;

  @override
  OutputRoots? get outputRoots => null;

  @override
  String get tempDir => FfmpegToolchain.tempDir();

  @override
  Future<MediaInfo> probe(String path) => toolchain.probe(path);

  @override
  Future<String?> thumbnail(String input, Duration at, {int height = 90}) => _thumbs.frame(input, at, height: height);

  @override
  Future<List<String?>> filmstrip(String input, Duration duration, int count, {int height = 72}) => _thumbs.strip(input, duration, count, height: height);

  @override
  bool isAvailable(VideoCodec codec, EncoderBackend backend) => toolchain.isAvailable(codec, backend);

  @override
  bool get anyHardware => toolchain.anyHardware;

  @override
  Future<void> redetect() => toolchain.probeHardware();

  /// explorer.exe opens files with their default handler without going
  /// through cmd.exe (which would misinterpret `&`, `^`, `%` in names).
  @override
  Future<void> open(String path) async {
    try {
      await _start('explorer.exe', [path]);
    } catch (_) {}
  }

  @override
  Future<void> reveal(String path) async {
    try {
      if (Directory(path).existsSync()) {
        await _start('explorer.exe', [path]);
      } else {
        await _start('explorer.exe', ['/select,', path]);
      }
    } catch (_) {}
  }

  @override
  Future<void> share(String path) => reveal(path);
}
