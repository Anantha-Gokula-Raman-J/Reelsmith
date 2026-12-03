import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/ffmpeg/ffmpeg_runner.dart';
import 'package:reelsmith/core/ffmpeg/progress_parser.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/platform/android/android_engine.dart';

/// AndroidEngine over the real `reelsmith/engine` + `reelsmith/progress`
/// channels (mocked natively with TestDefaultBinaryMessengerBinding).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  const initReply = {
    'sdk': 34,
    'device': 'Pixel 8',
    'encoders': ['video/avc', 'video/hevc', 'audio/mp4a-latm'],
    'dirs': {
      'files': '/data/files',
      'cache': '/data/cache',
      'movies': '/sdcard/Movies/Reelsmith',
      'pictures': '/sdcard/Pictures/Reelsmith',
      'music': '/sdcard/Music/Reelsmith',
    },
  };

  void mock(Object? Function(MethodCall call) reply) {
    messenger.setMockMethodCallHandler(engineChannel, (call) async {
      calls.add(call);
      return reply(call);
    });
  }

  setUp(() => calls = []);
  tearDown(() {
    messenger.setMockMethodCallHandler(engineChannel, null);
    messenger.setMockStreamHandler(progressChannel, null);
  });

  Future<AndroidEngine> engine([Object? Function(MethodCall call)? other]) async {
    mock((call) => call.method == 'init' ? initReply : other?.call(call));
    return AndroidEngine.create();
  }

  group('create / init', () {
    test('maps SDK, device, MIME encoders and folders; label shows the Android version', () async {
      final e = await engine();
      expect(e.sdkInt, 34);
      expect(e.device, 'Pixel 8');
      expect(e.encoders, {VideoCodec.h264, VideoCodec.hevc});
      expect(e.label, 'Media3 · Android 14');
      expect(e.outputRoots.videos, '/sdcard/Movies/Reelsmith');
      expect(e.outputRoots.pictures, '/sdcard/Pictures/Reelsmith');
      expect(e.outputRoots.music, '/sdcard/Music/Reelsmith');
      expect(e.tempDir, '/data/cache');
      expect(e.commands, isNotNull);
    });

    test('no MP4 encoder reported → assume H.264; missing fields get defaults', () async {
      mock((call) => {'encoders': <String>[]});
      final e = await AndroidEngine.create();
      expect(e.encoders, {VideoCodec.h264});
      expect(e.sdkInt, 0);
      expect(e.device, 'Android');
      expect(e.dirs, isEmpty);
      expect(e.tempDir, '.');
      expect(e.label, 'Media3 · Android API 0');
    });

    test('null reply and PlatformException become EngineException with a readable message', () async {
      mock((_) => null);
      await expectLater(AndroidEngine.create(), throwsA(isA<EngineException>().having((e) => e.message, 'message', 'Media engine failed to start.')));
      messenger.setMockMethodCallHandler(engineChannel, (_) async => throw PlatformException(code: 'init', message: 'no codecs'));
      await expectLater(
        AndroidEngine.create(),
        throwsA(isA<EngineException>().having((e) => e.toString(), 'toString', 'Media engine failed to start: no codecs')),
      );
    });

    test('SDK → Android version names (API 24–37 → 7–17)', () async {
      const expected = {
        24: '7',
        25: '7',
        26: '8',
        27: '8',
        28: '9',
        29: '10',
        30: '11',
        31: '12',
        32: '12',
        33: '13',
        34: '14',
        35: '15',
        36: '16',
        37: '17',
        40: '17',
        23: 'API 23',
      };
      for (final MapEntry(key: sdk, value: name) in expected.entries) {
        mock((_) => {'sdk': sdk});
        expect((await AndroidEngine.create()).label, 'Media3 · Android $name', reason: 'sdk $sdk');
      }
    });

    test('filesDir falls back to "." when native returns null', () async {
      mock((call) => call.method == 'filesDir' ? '/data/user/0/files' : null);
      expect(await AndroidEngine.filesDir(), '/data/user/0/files');
      mock((_) => null);
      expect(await AndroidEngine.filesDir(), '.');
    });
  });

  group('capabilities', () {
    test('MP4 + device codecs only, CPU backend only, GIF/M4A, share instead of reveal', () async {
      final e = await engine();
      final caps = e.caps;
      expect(caps.containers, {OutputContainer.mp4});
      expect(caps.codecs, {VideoCodec.h264, VideoCodec.hevc});
      expect(caps.animatedFormats, {AnimatedFormat.gif});
      expect(caps.audioFormats, {AudioExportFormat.m4a});
      expect(caps.backendChoice, isFalse);
      expect(caps.share, isTrue);
      expect(caps.revealInFolder, isFalse);
      expect(caps.customOutputFolder, isFalse);
      expect(e.isAvailable(VideoCodec.hevc, EncoderBackend.cpu), isTrue);
      expect(e.isAvailable(VideoCodec.av1, EncoderBackend.cpu), isFalse, reason: 'device has no AV1 encoder');
      expect(e.isAvailable(VideoCodec.h264, EncoderBackend.nvenc), isFalse);
      expect(e.anyHardware, isTrue);
      await e.redetect(); // no-op, must not touch the channel
      expect(calls.map((c) => c.method), ['init']);
    });
  });

  group('probe / thumbnail / filmstrip', () {
    test('probe sends the URI and parses the Android map', () async {
      const uri = 'content://media/external/video/media/7';
      final e = await engine(
        (call) => call.method == 'probe'
            ? {
                'displayName': 'Beach.mp4',
                'durationMs': 4000,
                'size': 1000,
                'video': {'mime': 'video/hevc', 'width': 1920, 'height': 1080, 'fps': 60, 'rotation': 90},
                'audio': <Object?>[],
              }
            : null,
      );
      final m = await e.probe(uri);
      expect((calls.last.arguments as Map)['uri'], uri);
      expect(m.name, 'Beach.mp4');
      expect(m.video!.codec, 'hevc');
      expect(m.displaySize, (1080, 1920));
      expect(m.duration, const Duration(seconds: 4));
    });

    test('probe: null map and native errors become EngineException (native text kept)', () async {
      final e = await engine((_) => null);
      await expectLater(e.probe('content://x/1'), throwsA(isA<EngineException>().having((x) => x.message, 'message', 'Unsupported or corrupt file')));
      mock((call) => call.method == 'probe' ? throw PlatformException(code: 'probe', message: 'Permission denied') : null);
      await expectLater(e.probe('content://x/1'), throwsA(isA<EngineException>().having((x) => x.message, 'message', 'Permission denied')));
      mock((call) => call.method == 'probe' ? throw PlatformException(code: 'probe') : null);
      await expectLater(e.probe('content://x/1'), throwsA(isA<EngineException>().having((x) => x.message, 'message', 'Unsupported or corrupt file')));
    });

    test('thumbnail passes uri/atMs/height; errors → null (never throws)', () async {
      final e = await engine((call) => call.method == 'thumbnail' ? '/data/cache/t.jpg' : null);
      expect(await e.thumbnail('content://x/1', const Duration(milliseconds: 1500), height: 120), '/data/cache/t.jpg');
      expect(calls.last.arguments, {'uri': 'content://x/1', 'atMs': 1500, 'height': 120});
      mock((call) => throw PlatformException(code: 'thumb'));
      expect(await e.thumbnail('content://x/1', Duration.zero), isNull);
    });

    test('filmstrip: one native call; empty for zero duration/count; errors → list of nulls', () async {
      final e = await engine((call) => call.method == 'filmstrip' ? ['/c/0.jpg', null, '/c/2.jpg'] : null);
      expect(await e.filmstrip('content://x/1', const Duration(seconds: 9), 3, height: 64), ['/c/0.jpg', null, '/c/2.jpg']);
      expect(calls.last.arguments, {'uri': 'content://x/1', 'durationMs': 9000, 'count': 3, 'height': 64});
      final before = calls.length;
      expect(await e.filmstrip('content://x/1', Duration.zero, 3), isEmpty);
      expect(await e.filmstrip('content://x/1', const Duration(seconds: 1), 0), isEmpty);
      expect(calls.length, before, reason: 'nothing to ask the native side');
      mock((call) => throw PlatformException(code: 'mmr'));
      expect(await e.filmstrip('content://x/1', const Duration(seconds: 9), 4), [null, null, null, null]);
      mock((_) => null);
      expect(await e.filmstrip('content://x/1', const Duration(seconds: 9), 4), isEmpty);
    });
  });

  group('intents and pickers', () {
    test('open / reveal (= open) / share send the path', () async {
      final e = await engine();
      await e.open('/sdcard/Movies/Reelsmith/a.mp4');
      await e.reveal('/sdcard/Movies/Reelsmith/b.mp4');
      await e.share('/sdcard/Movies/Reelsmith/c.mp4');
      expect(calls.skip(1).map((c) => '${c.method} ${(c.arguments as Map)['path']}'), [
        'open /sdcard/Movies/Reelsmith/a.mp4',
        'open /sdcard/Movies/Reelsmith/b.mp4',
        'share /sdcard/Movies/Reelsmith/c.mp4',
      ]);
    });

    test('pickVideos / pickFolder return content URIs; cancelled picker → empty list', () async {
      final e = await engine(
        (call) => switch (call.method) {
          'pickVideos' => ['content://a/1', 'content://a/2'],
          'pickFolder' => (call.arguments as Map)['recursive'] == true ? ['content://t/1', 'content://t/sub/2'] : ['content://t/1'],
          _ => null,
        },
      );
      expect(await e.pickVideos(), ['content://a/1', 'content://a/2']);
      expect(await e.pickFolder(), ['content://t/1']);
      expect(await e.pickFolder(recursive: true), hasLength(2));
      mock((_) => null);
      expect(await e.pickVideos(), isEmpty);
      expect(await e.pickFolder(), isEmpty);
    });
  });

  group('shared payloads', () {
    test('null / malformed payloads never call back', () async {
      mock((_) => null);
      var n = 0;
      await AndroidEngine.listenShared((_) => n++, onView: (_) => n++);
      await messenger.handlePlatformMessage(engineChannel.name, engineChannel.codec.encodeMethodCall(const MethodCall('shared', {'view': true})), (_) {});
      await messenger.handlePlatformMessage(engineChannel.name, engineChannel.codec.encodeMethodCall(const MethodCall('other', ['content://x/1'])), (_) {});
      expect(n, 0);
    });

    test('VIEW without an onView handler falls back to onUris', () async {
      mock(
        (call) => call.method == 'sharedUris'
            ? {
                'uris': ['content://x/9'],
                'view': true,
              }
            : null,
      );
      final got = <List<String>>[];
      await AndroidEngine.listenShared(got.add);
      expect(got, [
        ['content://x/9'],
      ]);
    });
  });

  group('AndroidMediaExecutor on the real progress EventChannel', () {
    const cmd = BuiltCommand(args: [], expectedDuration: Duration(seconds: 10), task: {'op': 'transform'});
    late MockStreamHandlerEventSink sink;

    void progressStream() {
      messenger.setMockStreamHandler(progressChannel, MockStreamHandler.inline(onListen: (args, events) => sink = events, onCancel: (_) {}));
    }

    test('progress events → fraction, outTime and native messages as log lines; malformed events ignored', () async {
      progressStream();
      final release = Completer<void>();
      final exec = AndroidMediaExecutor();
      mock((call) async {
        if (call.method != 'run') return null;
        final id = (call.arguments as Map)['id'];
        sink.success('not a map');
        sink.success({'id': id}); // no fraction
        sink.success({'id': id, 'fraction': 0.25, 'message': 'Encoding with c2.android.avc.encoder'});
        sink.success({'id': id, 'fraction': 0.5, 'message': ''});
        await release.future;
        return {'ok': true};
      });
      final samples = <ProgressSample>[];
      final logs = <String>[];
      final f = exec.run(cmd, onProgress: samples.add, onLog: logs.add);
      await pumpEventQueue();
      release.complete();
      final r = await f;
      expect(r.ok, isTrue);
      expect(r.stderrTail, isEmpty);
      expect(samples.map((s) => s.fraction), [0.25, 0.5]);
      expect(samples.first.outTime, const Duration(milliseconds: 2500));
      expect(samples.first.speed, isNull, reason: 'speed only after 0.5 s of wall time');
      expect(logs, ['Encoding with c2.android.avc.encoder']);
    });

    test('speed is derived from output time / wall time after 0.5 s', () async {
      final progress = StreamController<Object?>.broadcast();
      const channel = MethodChannel('test/engine_speed');
      messenger.setMockMethodCallHandler(channel, (call) async {
        final id = (call.arguments as Map)['id'];
        await Future<void>.delayed(const Duration(milliseconds: 600));
        progress.add({'id': id, 'fraction': 0.6});
        await pumpEventQueue();
        return {'ok': true};
      });
      final samples = <ProgressSample>[];
      final r = await AndroidMediaExecutor(channel: channel, progress: progress.stream).run(cmd, onProgress: samples.add);
      expect(r.ok, isTrue);
      // 6 s of output in ~0.6 s of wall time ≈ 10x.
      expect(samples.single.speed, allOf(greaterThan(3), lessThan(11)));
      messenger.setMockMethodCallHandler(channel, null);
      await progress.close();
    });

    test('failure without error text → "Processing failed"; null reply → failure', () async {
      final progress = StreamController<Object?>.broadcast();
      const channel = MethodChannel('test/engine_fail');
      messenger.setMockMethodCallHandler(channel, (call) async => {'ok': false});
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      final logs = <String>[];
      final r = await exec.run(cmd, onLog: logs.add);
      expect(r.ok, isFalse);
      expect(r.exitCode, 1);
      expect(r.stderrTail, 'Processing failed');
      expect(logs, isEmpty);
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      expect((await exec.run(cmd)).stderrTail, 'Processing failed');
      messenger.setMockMethodCallHandler(channel, null);
      await progress.close();
    });

    test('already-cancelled token never reaches native; PlatformException without message uses the code', () async {
      final progress = StreamController<Object?>.broadcast();
      const channel = MethodChannel('test/engine_cancel');
      final seen = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen.add(call.method);
        throw PlatformException(code: 'TRANSFORMER_ERROR');
      });
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      final token = CancelToken()..cancel();
      final r = await exec.run(cmd, cancel: token);
      expect(r.cancelled, isTrue);
      expect(seen, isEmpty);
      final logs = <String>[];
      final bad = await exec.run(cmd, onLog: logs.add);
      expect(bad.stderrTail, 'Error: TRANSFORMER_ERROR');
      expect(bad.cancelled, isFalse);
      expect(logs, ['TRANSFORMER_ERROR']);
      messenger.setMockMethodCallHandler(channel, null);
      await progress.close();
    });

    test('cancel while running: native cancel for this id; a failing native cancel is swallowed; late cancel is ignored', () async {
      final progress = StreamController<Object?>.broadcast();
      const channel = MethodChannel('test/engine_cancel2');
      final release = Completer<void>();
      final seen = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen.add(call);
        if (call.method == 'cancel') {
          release.complete();
          throw PlatformException(code: 'gone', message: 'job already finished');
        }
        await release.future;
        return {'ok': false}; // native did not flag cancelled; the token still wins
      });
      final exec = AndroidMediaExecutor(channel: channel, progress: progress.stream);
      final token = CancelToken();
      final f = exec.run(cmd, cancel: token);
      await pumpEventQueue();
      token.cancel();
      final r = await f;
      expect(r.cancelled, isTrue);
      final runId = (seen.first.arguments as Map)['id'];
      expect(seen.map((c) => c.method), ['run', 'cancel']);
      expect((seen.last.arguments as Map)['id'], runId);

      // A token cancelled after its job finished does not call native cancel.
      seen.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen.add(call);
        return {'ok': true};
      });
      final afterwards = CancelToken();
      expect((await exec.run(cmd, cancel: afterwards)).ok, isTrue);
      afterwards.cancel();
      await pumpEventQueue();
      expect(seen.map((c) => c.method), ['run']);
      messenger.setMockMethodCallHandler(channel, null);
      await progress.close();
    });
  });
}
