import 'dart:io';

import '../ffmpeg/command_builder.dart';
import '../ffmpeg/ffmpeg_runner.dart';
import '../ffmpeg/thumbnails.dart';
import '../ffmpeg/toolchain.dart';
import '../models/media_info.dart';
import '../models/options.dart';
import '../util/path_utils.dart';
import 'media_engine.dart';

/// Windows engine: bundled ffmpeg.exe/ffprobe.exe run as child processes.
class FfmpegEngine implements MediaEngine {
  FfmpegEngine(this.toolchain)
    : executor = ProcessFfmpegExecutor(toolchain.ffmpegPath),
      _thumbs = ThumbnailService(ffmpegPath: toolchain.ffmpegPath, cacheDir: joinPath(FfmpegToolchain.tempDir(), 'thumbs'));

  final FfmpegToolchain toolchain;
  final ThumbnailService _thumbs;

  @override
  final ProcessFfmpegExecutor executor;

  @override
  final MediaCommandFactory commands = const CommandBuilder();

  /// Locate, verify and probe GPU encoders. Throws [EngineException].
  static Future<FfmpegEngine> create({void Function(String status)? onStatus}) async {
    final tc = await FfmpegToolchain.locate(onStatus: onStatus);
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
      await Process.start('explorer.exe', [path]);
    } catch (_) {}
  }

  @override
  Future<void> reveal(String path) async {
    try {
      if (Directory(path).existsSync()) {
        await Process.start('explorer.exe', [path]);
      } else {
        await Process.start('explorer.exe', ['/select,', path]);
      }
    } catch (_) {}
  }

  @override
  Future<void> share(String path) => reveal(path);
}
