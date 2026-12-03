import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/engine/media_engine.dart';
import '../core/jobs/job.dart';
import '../core/jobs/job_factory.dart';
import '../core/jobs/job_queue.dart';
import '../core/models/edit_spec.dart';
import '../core/models/media_info.dart';
import '../core/models/options.dart';
import '../core/settings/app_settings.dart';
import '../core/util/path_utils.dart';

enum ToolStatus { initializing, ready, error }

/// A file in the media library. [path] is a file path (Windows) or a
/// `content://` URI (Android).
class LibraryItem {
  LibraryItem(this.path);
  final String path;
  MediaInfo? info;
  String? error;
  bool selected = true;
  bool probing = true;
  String? poster;

  String get name => info?.name ?? (isContentUri(path) ? nameFromContentUri(path) : fileName(path));
  bool get usable => info != null && error == null;
}

enum AppPage { library, player, editor, queue, settings }

typedef EngineLoader = Future<MediaEngine> Function(void Function(String status) onStatus);

/// Application state hub. UI widgets read from it via [AppScope] and call
/// its methods; it owns the library, settings, the engine and the job queue.
class AppController extends ChangeNotifier {
  AppController({required this.queue, required SettingsStore store, JobFactory? factory, Future<MediaInfo> Function(String path)? prober, this.engineLoader})
    : _store = store,
      factory = factory ?? JobFactory(),
      _prober = prober {
    _settings = _store.load();
    queue.concurrency = _settings.concurrency;
  }

  final JobQueue queue;
  final JobFactory factory;
  final SettingsStore _store;
  final EngineLoader? engineLoader;
  Future<MediaInfo> Function(String path)? _prober;

  late AppSettings _settings;
  AppSettings get settings => _settings;

  ToolStatus toolStatus = ToolStatus.initializing;
  String toolMessage = 'Starting…';

  /// FFmpeg (Windows) or Media3 (Android); null until [init] succeeds.
  MediaEngine? engine;

  /// Capabilities of the active engine (FFmpeg's full set before init so
  /// desktop tests and the first frame render every option).
  EngineCapabilities get caps => engine?.caps ?? EngineCapabilities.ffmpeg;

  final List<LibraryItem> items = [];
  AppPage page = AppPage.library;
  LibraryItem? editorItem;

  /// Item shown on the Player page (null → first playable item).
  LibraryItem? playerItem;

  int _probing = 0;
  final _probeWaiters = <Completer<void>>[];

  /// Starts the platform engine via [engineLoader].
  Future<void> init() async {
    final loader = engineLoader;
    if (loader == null) return;
    try {
      final e = await loader((s) {
        toolMessage = s;
        notifyListeners();
      });
      attachEngine(e);
    } on EngineException catch (e) {
      toolStatus = ToolStatus.error;
      toolMessage = e.message;
      notifyListeners();
    } catch (e) {
      toolStatus = ToolStatus.error;
      toolMessage = 'Failed to prepare the media engine: $e';
      notifyListeners();
    }
  }

  /// Binds an engine: executor, command builder, output roots, prober and
  /// settings sanitized to its capabilities. Separated for tests.
  void attachEngine(MediaEngine e) {
    engine = e;
    queue.executor = e.executor;
    factory.configure(builder: e.commands, tempDir: () => e.tempDir, roots: e.outputRoots);
    _prober ??= e.probe;
    final caps = e.caps;
    var s = _settings.copyWith(
      convert: caps.sanitize(_settings.convert),
      gif: caps.sanitizeGif(_settings.gif),
      snapshotFormat: caps.snapshotFormats.contains(_settings.snapshotFormat) ? null : caps.snapshotFormats.first,
      audioFormat: caps.audioFormats.contains(_settings.audioFormat) ? null : caps.audioFormats.first,
    );
    if (caps.backendChoice && !s.backendAutoSelected) {
      // First run: prefer a working GPU encoder (fast) — matches legacy NVENC default.
      final c = s.convert;
      final gpu = [EncoderBackend.nvenc, EncoderBackend.qsv, EncoderBackend.amf].where((b) => e.isAvailable(c.codec, b)).firstOrNull;
      s = s.copyWith(convert: gpu == null ? c : c.copyWith(backend: gpu), backendAutoSelected: true);
    } else if (!e.isAvailable(s.convert.codec, s.convert.backend)) {
      s = s.copyWith(convert: s.convert.copyWith(backend: EncoderBackend.cpu));
    }
    _settings = s;
    _store.save(_settings);
    toolStatus = ToolStatus.ready;
    toolMessage = e.label;
    notifyListeners();
  }

  /// Re-run encoder detection (Settings → Encoders → Re-detect).
  Future<void> redetect() async {
    final e = engine;
    if (e == null) return;
    await e.redetect();
    attachEngine(e);
  }

  bool backendAvailable(VideoCodec codec, EncoderBackend backend) => engine?.isAvailable(codec, backend) ?? backend == EncoderBackend.cpu;

  void updateSettings(AppSettings s) {
    _settings = s.copyWith(convert: (engine?.caps.sanitize(s.convert) ?? s.convert).normalized());
    queue.concurrency = _settings.concurrency;
    _store.save(_settings);
    notifyListeners();
  }

  void go(AppPage p) {
    page = p;
    notifyListeners();
  }

  bool _revealAiSettings = false;

  /// Opens Settings scrolled to the AI assistant section ("Add key" in the editor).
  void openAiSettings() {
    _revealAiSettings = true;
    go(AppPage.settings);
  }

  /// True once after [openAiSettings]; the Settings page scrolls to the AI section.
  bool takeAiSettingsReveal() {
    final r = _revealAiSettings;
    _revealAiSettings = false;
    return r;
  }

  // ---------------------------------------------------------------------------
  // Library
  // ---------------------------------------------------------------------------

  List<LibraryItem> get selectedItems => items.where((i) => i.selected && i.usable).toList();

  /// Adds files, folders (scanned for videos) and Android content URIs.
  /// Duplicates are ignored. Returns how many new items were added.
  Future<int> addPaths(Iterable<String> paths) async {
    final files = <String>[];
    for (final p in paths) {
      if (isContentUri(p)) {
        files.add(p);
      } else if (Directory(p).existsSync()) {
        files.addAll(scanVideoFolder(p, recursive: _settings.recursiveScan));
      } else if (File(p).existsSync() && isVideoPath(p)) {
        files.add(Platform.isWindows ? p.replaceAll('/', '\\') : p);
      }
    }
    final added = <LibraryItem>[];
    for (final f in files) {
      if (items.any((i) => samePath(i.path, f)) || added.any((i) => samePath(i.path, f))) continue;
      added.add(LibraryItem(f));
    }
    if (added.isEmpty) return 0;
    items.addAll(added);
    notifyListeners();
    await Future.wait(added.map(_probe));
    return added.length;
  }

  Future<void> _probe(LibraryItem item) async {
    while (_probing >= 4) {
      final c = Completer<void>();
      _probeWaiters.add(c);
      await c.future;
    }
    _probing++;
    try {
      final prober = _prober;
      if (prober == null) throw StateError('The media engine is not ready yet');
      final info = await prober(item.path);
      if (!info.hasVideo && !info.hasAudio) throw StateError('No playable streams');
      item.info = info;
      item.error = null;
    } catch (e) {
      item.error = e.toString().replaceFirst('Bad state: ', '');
      item.selected = false;
    } finally {
      item.probing = false;
      _probing--;
      if (_probeWaiters.isNotEmpty) _probeWaiters.removeAt(0).complete();
      notifyListeners();
    }
    final info = item.info;
    final e = engine;
    if (info != null && info.hasVideo && e != null) {
      final at = info.duration > const Duration(seconds: 10) ? Duration(microseconds: info.duration.inMicroseconds ~/ 10) : Duration.zero;
      item.poster = await e.thumbnail(item.path, at, height: 120);
      notifyListeners();
    }
  }

  void toggleSelected(LibraryItem item, [bool? value]) {
    if (!item.usable) return;
    item.selected = value ?? !item.selected;
    notifyListeners();
  }

  void selectAll(bool value) {
    for (final i in items) {
      if (i.usable) i.selected = value;
    }
    notifyListeners();
  }

  void removeItems(Iterable<LibraryItem> remove) {
    final set = remove.toSet();
    items.removeWhere(set.contains);
    if (editorItem != null && set.contains(editorItem)) editorItem = null;
    if (playerItem != null && set.contains(playerItem)) playerItem = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Player
  // ---------------------------------------------------------------------------

  /// Items the Player can play, in library order (video or audio-only).
  List<LibraryItem> get playlist => items.where((i) => i.usable).toList();

  /// The item the Player shows: [playerItem] if still playable, else the first.
  LibraryItem? get currentPlayerItem {
    final list = playlist;
    final p = playerItem;
    if (p != null && list.contains(p)) return p;
    return list.firstOrNull;
  }

  void openInPlayer(LibraryItem item) {
    if (!item.usable) return;
    playerItem = item;
    page = AppPage.player;
    notifyListeners();
  }

  /// Opens a path or URI in the Player, adding it to the library first if
  /// needed ("Open with Reelsmith"). Returns false if it isn't playable.
  Future<bool> playPath(String path) async {
    await addPaths([path]);
    final normalized = !isContentUri(path) && Platform.isWindows ? path.replaceAll('/', r'\') : path;
    final item = items.where((i) => samePath(i.path, normalized)).firstOrNull;
    if (item == null || !item.usable) return false;
    openInPlayer(item);
    return true;
  }

  /// Next (+1) or previous (-1) playlist item, wrapping around; null if none.
  LibraryItem? playerNeighbour(int step) {
    final list = playlist;
    final cur = currentPlayerItem;
    if (list.length < 2 || cur == null) return null;
    return list[(list.indexOf(cur) + step) % list.length];
  }

  void playerStep(int step) {
    final n = playerNeighbour(step);
    if (n != null) openInPlayer(n);
  }

  void openInEditor(LibraryItem item) {
    if (!item.usable || !item.info!.hasVideo) return;
    editorItem = item;
    page = AppPage.editor;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Job creation
  // ---------------------------------------------------------------------------

  List<Job> _enqueue(List<Job> jobs) {
    queue.addAll(jobs);
    return jobs;
  }

  /// Paths no new output may take (rule 3): every library source plus the
  /// inputs of unfinished jobs, so e.g. `a.mkv` → MP4 never overwrites a
  /// library `a.mp4` even with "Same folder" + "Overwrite".
  Set<String> get _protectedPaths => {...items.map((i) => i.path), ...queue.activeInputs};

  List<Job> convert(List<LibraryItem> targets, {EditSpec edit = EditSpec.empty, ConvertOptions? options}) {
    final jobs = <Job>[];
    for (final t in targets.where((t) => t.usable)) {
      jobs.add(
        factory.convert(
          media: t.info!,
          options: options ?? _settings.convert,
          out: _settings.output,
          reserved: {...queue.reservedOutputs, ...jobs.map((j) => j.outputPath)},
          protectedPaths: _protectedPaths,
          edit: edit,
        ),
      );
    }
    return _enqueue(jobs);
  }

  Job animated(LibraryItem item, {EditSpec edit = EditSpec.empty, GifOptions? gif}) => _enqueue([
    factory.animated(
      media: item.info!,
      gif: gif ?? _settings.gif,
      out: _settings.output,
      reserved: queue.reservedOutputs,
      protectedPaths: _protectedPaths,
      edit: edit,
    ),
  ]).first;

  Job snapshot(LibraryItem item, Duration at, {EditSpec edit = EditSpec.empty}) => _enqueue([
    factory.snapshot(
      media: item.info!,
      at: at,
      format: _settings.snapshotFormat,
      out: _settings.output,
      reserved: queue.reservedOutputs,
      protectedPaths: _protectedPaths,
      edit: edit,
    ),
  ]).first;

  Job frames(LibraryItem item, Duration every, {EditSpec edit = EditSpec.empty}) => _enqueue([
    factory.frames(
      media: item.info!,
      every: every,
      format: _settings.snapshotFormat,
      out: _settings.output,
      reserved: queue.reservedOutputs,
      protectedPaths: _protectedPaths,
      edit: edit,
    ),
  ]).first;

  List<Job> extractAudio(List<LibraryItem> targets, {EditSpec edit = EditSpec.empty, AudioExportFormat? format}) {
    final jobs = <Job>[];
    for (final t in targets.where((t) => t.usable)) {
      jobs.add(
        factory.audio(
          media: t.info!,
          format: format ?? _settings.audioFormat,
          bitrateKbps: _settings.audioBitrateKbps,
          out: _settings.output,
          reserved: {...queue.reservedOutputs, ...jobs.map((j) => j.outputPath)},
          protectedPaths: _protectedPaths,
          edit: edit,
        ),
      );
    }
    return _enqueue(jobs);
  }

  Job merge(List<LibraryItem> targets, {required bool reencode}) => _enqueue([
    factory.merge(
      inputs: targets.where((t) => t.usable).map((t) => t.info!).toList(),
      reencode: reencode,
      options: _settings.convert,
      out: _settings.output,
      reserved: queue.reservedOutputs,
      protectedPaths: _protectedPaths,
    ),
  ]).first;

  // ---------------------------------------------------------------------------
  // Output actions (delegated to the engine: Explorer on Windows, intents on Android)
  // ---------------------------------------------------------------------------

  Future<void> openOutput(String path) async => engine?.open(path);
  Future<void> revealOutput(String path) async => engine?.reveal(path);
  Future<void> shareOutput(String path) async => engine?.share(path);
}
