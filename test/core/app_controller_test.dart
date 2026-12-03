import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/engine/media_engine.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/core/util/path_utils.dart';

import '../support/fakes.dart';

/// Engine whose GPU availability and thumbnails are controllable.
class _GpuEngine extends FakeEngine {
  _GpuEngine({this.gpus = const {}});
  Set<EncoderBackend> gpus;
  int redetects = 0;
  final thumbs = <(String, Duration, int)>[];

  @override
  bool isAvailable(VideoCodec codec, EncoderBackend backend) => backend == EncoderBackend.cpu || gpus.contains(backend);

  @override
  Future<void> redetect() async => redetects++;

  @override
  Future<String?> thumbnail(String input, Duration at, {int height = 90}) async {
    thumbs.add((input, at, height));
    return '$input.jpg';
  }
}

void main() {
  late Directory tmp;
  late FakeExecutor exec;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_ctrl_');
    exec = FakeExecutor()..hold = true;
  });
  tearDown(() {
    exec
      ..hold = false
      ..releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  SettingsStore store() => SettingsStore(joinPath(tmp.path, 'settings.json'));

  AppController controller({Future<MediaInfo> Function(String path)? prober, EngineLoader? loader, SettingsStore? s}) => AppController(
    queue: JobQueue(exec, notifyInterval: Duration.zero),
    store: s ?? store(),
    prober: prober,
    engineLoader: loader,
  );

  /// Real (empty) video files so addPaths accepts them.
  String video(String name) {
    final f = File(joinPath(tmp.path, name))..writeAsStringSync('x');
    return f.path;
  }

  Future<MediaInfo> fixtureProbe(String path) async => Fixtures.media(path, Fixtures.mp4H264(duration: 30));

  group('init / attachEngine', () {
    test('loader status messages are shown while starting, then the engine label', () async {
      final seen = <String>[];
      late AppController c;
      c = controller(
        loader: (onStatus) async {
          onStatus('Checking FFmpeg…');
          seen.add(c.toolMessage);
          return _GpuEngine();
        },
      );
      expect(c.toolStatus, ToolStatus.initializing);
      await c.init();
      expect(seen, ['Checking FFmpeg…']);
      expect(c.toolStatus, ToolStatus.ready);
      expect(c.toolMessage, 'Fake engine');
      expect(c.engine, isNotNull);
    });

    test('a non-EngineException failure is reported with a generic prefix; no loader → nothing happens', () async {
      final c = controller(loader: (_) async => throw StateError('dll missing'));
      await c.init();
      expect(c.toolStatus, ToolStatus.error);
      expect(c.toolMessage, startsWith('Failed to prepare the media engine:'));
      expect(c.toolMessage, contains('dll missing'));

      final none = controller();
      await none.init();
      expect(none.toolStatus, ToolStatus.initializing);
      expect(none.engine, isNull);
      expect(none.caps, same(EngineCapabilities.ffmpeg), reason: 'full caps before init');
      expect(none.backendAvailable(VideoCodec.h264, EncoderBackend.cpu), isTrue);
      expect(none.backendAvailable(VideoCodec.h264, EncoderBackend.nvenc), isFalse);
    });

    test('first run with backend choice prefers a working GPU (NVENC > QSV > AMF) and remembers it', () async {
      final s = store();
      final c = controller(s: s);
      c.attachEngine(_GpuEngine(gpus: {EncoderBackend.qsv, EncoderBackend.amf}));
      expect(c.settings.convert.backend, EncoderBackend.qsv);
      expect(c.settings.backendAutoSelected, isTrue);
      expect(s.load().convert.backend, EncoderBackend.qsv, reason: 'persisted');

      // Later runs keep the user's choice even if more GPUs appear…
      final again = controller(s: s);
      again.attachEngine(_GpuEngine(gpus: {EncoderBackend.nvenc, EncoderBackend.qsv}));
      expect(again.settings.convert.backend, EncoderBackend.qsv);

      // …but fall back to CPU when the chosen GPU disappeared.
      final gone = controller(s: s);
      gone.attachEngine(_GpuEngine());
      expect(gone.settings.convert.backend, EncoderBackend.cpu);
    });

    test('first run without any GPU stays on CPU', () {
      final c = controller();
      c.attachEngine(_GpuEngine());
      expect(c.settings.convert.backend, EncoderBackend.cpu);
      expect(c.settings.backendAutoSelected, isTrue);
    });

    test('redetect: no-op without an engine; otherwise re-runs detection and re-applies settings', () async {
      final c = controller();
      await c.redetect();
      final e = _GpuEngine();
      c.attachEngine(e);
      var notified = 0;
      c.addListener(() => notified++);
      await c.redetect();
      expect(e.redetects, 1);
      expect(c.toolStatus, ToolStatus.ready);
      expect(notified, greaterThan(0));
      expect(c.backendAvailable(VideoCodec.h264, EncoderBackend.cpu), isTrue);
    });

    test('updateSettings applies concurrency to the queue and normalizes the codec', () {
      final c = controller();
      c.updateSettings(
        c.settings.copyWith(
          concurrency: 3,
          convert: const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.h264),
        ),
      );
      expect(c.queue.concurrency, 3);
      expect(c.settings.convert.codec, isIn([VideoCodec.vp9, VideoCodec.av1]), reason: 'WebM cannot hold H.264');
    });
  });

  group('library', () {
    test('folders are scanned (videos only, sorted); duplicates and non-videos ignored', () async {
      final dir = Directory(joinPath(tmp.path, 'folder'))..createSync();
      File(joinPath(dir.path, 'b.mkv')).writeAsStringSync('x');
      File(joinPath(dir.path, 'A.mp4')).writeAsStringSync('x');
      File(joinPath(dir.path, 'notes.txt')).writeAsStringSync('x');
      File(joinPath(dir.path, 'out.gif')).writeAsStringSync('x');
      final c = controller(prober: fixtureProbe);
      expect(await c.addPaths([dir.path, video('c.mov'), joinPath(tmp.path, 'missing.mp4'), joinPath(tmp.path, 'x.txt')]), 3);
      expect(c.items.map((i) => i.name), ['A.mp4', 'b.mkv', 'c.mov']);
      expect(await c.addPaths([dir.path]), 0, reason: 'already in the library');
    });

    test('content URIs are added as-is and named from the URI until probed', () async {
      final gate = Completer<void>();
      final c = controller(
        prober: (p) async {
          await gate.future;
          return MediaInfo.fromAndroid(p, {
            'displayName': 'Clip.mp4',
            'durationMs': 1000,
            'video': {'mime': 'video/avc', 'width': 64, 'height': 64},
          });
        },
      );
      final f = c.addPaths(['content://com.android.providers.media.documents/document/video%3A7']);
      await pumpEventQueue();
      expect(c.items.single.name, 'Video 7');
      expect(c.items.single.probing, isTrue);
      gate.complete();
      await f;
      expect(c.items.single.name, 'Clip.mp4');
      expect(c.items.single.usable, isTrue);
    });

    test('at most 4 probes run at once; the rest wait their turn', () async {
      var running = 0, peak = 0;
      final c = controller(
        prober: (p) async {
          running++;
          peak = running > peak ? running : peak;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return fixtureProbe(p);
        },
      );
      expect(await c.addPaths([for (var i = 0; i < 9; i++) video('v$i.mp4')]), 9);
      expect(peak, 4);
      expect(c.items.every((i) => i.usable && !i.probing), isTrue);
    });

    test('probe errors: engine not ready, no streams, prober exception — item unusable and deselected', () async {
      final notReady = controller();
      await notReady.addPaths([video('a.mp4')]);
      expect(notReady.items.single.error, 'The media engine is not ready yet');
      expect(notReady.items.single.selected, isFalse);

      final empty = controller(prober: (p) async => MediaInfo.parse(p, '{"streams":[],"format":{"duration":"1"}}'));
      await empty.addPaths([video('b.mp4')]);
      expect(empty.items.single.error, 'No playable streams');

      final broken = controller(prober: (p) async => throw const EngineException('Unsupported or corrupt file'));
      await broken.addPaths([video('c.mp4')]);
      expect(broken.items.single.error, 'Unsupported or corrupt file');
      expect(broken.items.single.usable, isFalse);
      expect(broken.selectedItems, isEmpty);
      broken.toggleSelected(broken.items.single);
      expect(broken.items.single.selected, isFalse, reason: 'unusable items cannot be selected');
    });

    test('posters: engine thumbnail at 10% for clips > 10 s, first frame otherwise; none for audio-only', () async {
      final e = _GpuEngine();
      final c = controller();
      c.attachEngine(e); // prober comes from the engine (FakeEngine → 120.5 s fixture)
      await c.addPaths([video('long.mp4')]);
      expect(e.thumbs.single.$2, const Duration(microseconds: 12050000));
      expect(e.thumbs.single.$3, 120);
      expect(c.items.single.poster, '${c.items.single.path}.jpg');

      final short = _GpuEngine();
      final c2 = AppController(
        queue: JobQueue(exec, notifyInterval: Duration.zero),
        store: store(),
        prober: (p) async => Fixtures.media(p, Fixtures.mp4H264(duration: 5)),
      )..attachEngine(short);
      await c2.addPaths([video('short.mp4')]);
      expect(short.thumbs.single.$2, Duration.zero);

      final audio = _GpuEngine();
      final c3 = AppController(
        queue: JobQueue(exec, notifyInterval: Duration.zero),
        store: store(),
        prober: (p) async => Fixtures.media(p, Fixtures.audioOnly),
      )..attachEngine(audio);
      await c3.addPaths([video('tone.mp4')]);
      expect(audio.thumbs, isEmpty);
      expect(c3.items.single.poster, isNull);
    });

    test('select all / toggle / remove clears editor and player references', () async {
      final c = controller(prober: fixtureProbe);
      await c.addPaths([video('a.mp4'), video('b.mp4')]);
      final [a, b] = c.items;
      c.selectAll(false);
      expect(c.selectedItems, isEmpty);
      c.toggleSelected(a);
      expect(c.selectedItems, [a]);
      c.toggleSelected(a, false);
      expect(c.selectedItems, isEmpty);
      c.openInEditor(a);
      c.openInPlayer(b);
      c.removeItems([a, b]);
      expect(c.items, isEmpty);
      expect(c.editorItem, isNull);
      expect(c.playerItem, isNull);
    });
  });

  group('player', () {
    test('playlist order, neighbours wrap, step opens the Player', () async {
      final c = controller(prober: fixtureProbe);
      await c.addPaths([video('1.mp4'), video('2.mp4'), video('3.mp4')]);
      final [one, two, three] = c.items;
      expect(c.currentPlayerItem, one);
      expect(c.playerNeighbour(-1), three);
      c.playerStep(1);
      expect(c.page, AppPage.player);
      expect(c.currentPlayerItem, two);
      c.removeItems([two]);
      expect(c.currentPlayerItem, one, reason: 'removed item falls back to the first');
      c.removeItems([three]);
      expect(c.playerNeighbour(1), isNull, reason: 'single item: no neighbour');
      c.playerStep(1);
      expect(c.currentPlayerItem, one);
    });

    test('playPath adds and opens a file (forward slashes accepted); unplayable → false', () async {
      final c = controller(prober: (p) async => p.contains('bad') ? throw const EngineException('corrupt') : fixtureProbe(p));
      final p = video('clip.mp4');
      expect(await c.playPath(p.replaceAll(r'\', '/')), isTrue);
      expect(c.page, AppPage.player);
      expect(c.playerItem!.path, p);
      expect(await c.playPath(video('bad.mp4')), isFalse);
      expect(await c.playPath(joinPath(tmp.path, 'nope.mp4')), isFalse);
    });

    test('editor only opens usable items with video', () async {
      final c = controller(prober: (p) async => Fixtures.media(p, Fixtures.audioOnly));
      await c.addPaths([video('tone.mp4')]);
      c.openInEditor(c.items.single);
      expect(c.editorItem, isNull);
      expect(c.page, AppPage.library);
      c.openInPlayer(c.items.single);
      expect(c.page, AppPage.player, reason: 'audio-only plays in the Player');
    });

    test('openAiSettings reveals the AI section exactly once', () {
      final c = controller();
      expect(c.takeAiSettingsReveal(), isFalse);
      c.openAiSettings();
      expect(c.page, AppPage.settings);
      expect(c.takeAiSettingsReveal(), isTrue);
      expect(c.takeAiSettingsReveal(), isFalse);
      c.go(AppPage.queue);
      expect(c.page, AppPage.queue);
    });
  });

  group('jobs and output actions', () {
    late AppController c;
    late LibraryItem a, b;

    setUp(() async {
      c = controller(prober: fixtureProbe);
      c.updateSettings(
        c.settings.copyWith(
          output: OutputSettings(location: OutputLocation.custom, customFolder: joinPath(tmp.path, 'out')),
        ),
      );
      await c.addPaths([video('a.mp4'), video('b.mp4')]);
      [a, b] = c.items;
    });

    test('frames, audio extraction and merge are queued with planned, distinct outputs', () {
      final frames = c.frames(a, const Duration(seconds: 2));
      expect(frames.kind, JobKind.frames);
      expect(frames.outputIsDirectory, isTrue);
      final audio = c.extractAudio([a, b], format: AudioExportFormat.mp3);
      expect(audio.map((j) => j.kind), [JobKind.audio, JobKind.audio]);
      expect(audio.map((j) => extensionOf(j.outputPath)).toSet(), {'mp3'});
      expect(audio.first.outputPath, isNot(audio.last.outputPath));
      final defaultFormat = c.extractAudio([a]).single;
      expect(extensionOf(defaultFormat.outputPath), c.settings.audioFormat.extension);
      expect(defaultFormat.outputPath, isNot(audio.first.outputPath), reason: 'reserved by the unfinished job');
      final merge = c.merge([a, b], reencode: false);
      expect(merge.kind, JobKind.merge);
      expect(merge.inputPaths, [a.path, b.path]);
      expect(c.queue.jobs, hasLength(5));
    });

    test('unusable items are skipped by batch actions', () async {
      a.error = 'broken';
      expect(c.extractAudio([a, b]).single.inputPaths, [b.path]);
      expect(c.convert([a]), isEmpty);
    });

    test('open / reveal / share delegate to the engine (no engine → no-op)', () async {
      await c.openOutput('x'); // engine not attached yet: nothing to do
      final e = _GpuEngine();
      c.attachEngine(e);
      await c.openOutput(r'C:\o\a.mp4');
      await c.revealOutput(r'C:\o\b.mp4');
      await c.shareOutput(r'C:\o\c.mp4');
      expect(e.opened, [r'C:\o\a.mp4', r'C:\o\b.mp4']);
      expect(e.shared, [r'C:\o\c.mp4']);
    });
  });
}
