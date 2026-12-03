import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/media_info.dart';
import '../models/options.dart';
import '../util/path_utils.dart';
import 'command_builder.dart';
import 'process_timeout.dart';

/// Locates (or extracts) ffmpeg/ffprobe and probes media + hardware.
class FfmpegToolchain {
  FfmpegToolchain({required this.ffmpegPath, required this.ffprobePath});

  final String ffmpegPath;
  final String ffprobePath;

  /// Encoder backends that passed a real 1-frame test encode.
  final Map<VideoCodec, Set<EncoderBackend>> available = {};
  String version = '';

  /// Resolution order:
  ///  1. `ffmpeg.exe` next to the app executable — the normal case: the
  ///     Windows CMake install step copies assets/ffmpeg/*.exe there (they are
  ///     not Flutter assets, so the Android APK never carries them)
  ///  2. Legacy: extracted copy in %LOCALAPPDATA%\Reelsmith\bin from a bundled
  ///     asset (only if a build still declares the asset)
  ///  3. `ffmpeg` on PATH
  ///
  /// [exeDir], [binDir] and [bundle] default to the app's folder,
  /// `%LOCALAPPDATA%\Reelsmith\bin` and [rootBundle] (overridable for tests).
  static Future<FfmpegToolchain> locate({
    void Function(String)? onStatus,
    @visibleForTesting String? exeDir,
    @visibleForTesting String? binDir,
    @visibleForTesting AssetBundle? bundle,
  }) async {
    final appDir = exeDir ?? dirName(Platform.resolvedExecutable);
    final besideFf = joinPath(appDir, 'ffmpeg.exe');
    final besideFp = joinPath(appDir, 'ffprobe.exe');
    if (File(besideFf).existsSync() && File(besideFp).existsSync()) {
      return FfmpegToolchain(ffmpegPath: besideFf, ffprobePath: besideFp);
    }
    final bin = binDir ?? joinPath(appDataDir(), 'bin');
    Directory(bin).createSync(recursive: true);
    final ff = joinPath(bin, 'ffmpeg.exe');
    final fp = joinPath(bin, 'ffprobe.exe');
    try {
      onStatus?.call('Preparing FFmpeg…');
      await _extractIfChanged(bundle ?? rootBundle, 'assets/ffmpeg/ffmpeg.exe', ff);
      await _extractIfChanged(bundle ?? rootBundle, 'assets/ffmpeg/ffprobe.exe', fp);
      return FfmpegToolchain(ffmpegPath: ff, ffprobePath: fp);
    } catch (_) {
      // Assets missing (dev builds without binaries): fall back to PATH.
      return FfmpegToolchain(ffmpegPath: 'ffmpeg', ffprobePath: 'ffprobe');
    }
  }

  static Future<void> _extractIfChanged(AssetBundle bundle, String asset, String target) async {
    final data = await bundle.load(asset);
    final file = File(target);
    if (file.existsSync() && file.lengthSync() == data.lengthInBytes) return;
    // Write to a temp name then rename so a crash never leaves a truncated exe.
    final tmp = File('$target.partial');
    await tmp.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    if (file.existsSync()) file.deleteSync();
    await tmp.rename(target);
  }

  /// %LOCALAPPDATA%\Reelsmith (falls back to temp when unavailable).
  static String appDataDir() {
    final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final dir = joinPath(base, 'Reelsmith');
    Directory(dir).createSync(recursive: true);
    return dir;
  }

  static String tempDir() {
    final dir = joinPath(Directory.systemTemp.path, 'Reelsmith');
    Directory(dir).createSync(recursive: true);
    return dir;
  }

  Future<bool> verify() async {
    try {
      final r = await Process.run(ffmpegPath, ['-hide_banner', '-version']);
      if (r.exitCode != 0) return false;
      final first = r.stdout.toString().split('\n').first;
      version = shortVersion(first);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Hardware encoders are compiled into the build even when no GPU exists, so
  /// `-encoders` is not enough: run a tiny real encode for each candidate.
  Future<void> probeHardware() async {
    available.clear();
    for (final codec in VideoCodec.values) {
      available[codec] = {EncoderBackend.cpu};
    }
    final checks = <Future<void>>[];
    for (final backend in [EncoderBackend.nvenc, EncoderBackend.qsv, EncoderBackend.amf]) {
      for (final codec in [VideoCodec.h264, VideoCodec.hevc, VideoCodec.av1]) {
        final enc = CommandBuilder.encoderName(codec, backend);
        if (enc == null) continue;
        checks.add(
          _testEncode(enc, backend).then((ok) {
            if (ok) available[codec]!.add(backend);
          }),
        );
      }
    }
    await Future.wait(checks);
  }

  Future<bool> _testEncode(String encoder, EncoderBackend backend) async {
    try {
      final pix = backend == EncoderBackend.nvenc ? 'yuv420p' : 'nv12';
      // A hung GPU driver must not leave ffmpeg running: the timeout kills it.
      final r = await runWithTimeout(ffmpegPath, timeout: const Duration(seconds: 15), [
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=c=black:s=256x256:r=30:d=0.1',
        '-frames:v',
        '2',
        '-pix_fmt',
        pix,
        '-c:v',
        encoder,
        '-f',
        'null',
        '-',
      ]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  bool isAvailable(VideoCodec codec, EncoderBackend backend) => available[codec]?.contains(backend) ?? backend == EncoderBackend.cpu;

  bool get anyHardware => available.values.any((s) => s.any((b) => b.isHardware));

  /// ffprobe is killed after this (a hung share must not leave it running).
  Duration probeTimeout = const Duration(seconds: 30);

  Future<MediaInfo> probe(String path) async {
    final r = await runWithTimeout(ffprobePath, ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', path], timeout: probeTimeout);
    if (r.exitCode != 0) {
      final msg = r.stderr.trim();
      throw ProbeException(msg.isEmpty ? 'Unsupported or corrupt file' : msg.split('\n').last);
    }
    return MediaInfo.parse(path, r.stdout);
  }
}

class ProbeException implements Exception {
  ProbeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// `ffmpeg version 2023-07-13-git-9a23…-full_build-www.gyan.dev Copyright…`
/// -> `2023-07-13`;  `ffmpeg version 7.1.1-essentials…` -> `7.1.1`.
String shortVersion(String versionLine) {
  final token = versionLine.replaceFirst('ffmpeg version ', '').split(' ').first.trim();
  final date = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(token);
  if (date != null) return date.group(0)!;
  final semver = RegExp(r'^n?(\d+(?:\.\d+){0,2})').firstMatch(token);
  return semver?.group(1) ?? token;
}
