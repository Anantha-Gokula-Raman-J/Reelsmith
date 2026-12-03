# Android Dart side (AndroidEngine, AndroidMediaExecutor, AndroidPreviewPlayer) spec
Source: lib/platform/android/{android_engine,android_preview_player}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
`AndroidEngine` (android_engine.dart:20) implements `MediaEngine` by calling
the native `reelsmith/engine` channel; its `commands` is an
`AndroidTaskBuilder` built with the device's encoders and its `executor` is
`AndroidMediaExecutor` (:191), which sends task maps and turns
`reelsmith/progress` events into `ProgressSample(fraction)`.
`AndroidPreviewPlayer` (android_preview_player.dart:14) implements
`PreviewPlayer` over `reelsmith/player` with an ExoPlayer texture.
Depends on: core/engine, core/ffmpeg (executor types), core/models, features/editor (PreviewPlayer).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AndroidEngine.create` | android_engine.dart:39 | `init` → sdk, encoders (MIME list), dirs |
| `AndroidEngine.filesDir` | android_engine.dart:61 | Settings folder before engine creation |
| `AndroidEngine.listenShared` | android_engine.dart:70 | Share-to / Open-with videos: pull launch `sharedUris`, then handle native `shared` calls; payload `{uris, view}` (bare list = share); VIEW → `onView`, SEND → `onUris`; `file://` → path |
| `AndroidEngine.caps` | android_engine.dart:108 | MP4, device codecs, GIF, AAC, share; no CPU/GPU picker |
| `AndroidEngine.outputRoots` | android_engine.dart:130 | Movies/Pictures/Music/Reelsmith |
| `AndroidEngine.probe` | android_engine.dart:136 | `probe` → `MediaInfo.fromAndroid` |
| `AndroidEngine.thumbnail` | android_engine.dart:147 | `thumbnail` → cached JPEG path |
| `AndroidEngine.filmstrip` | android_engine.dart:156 | `filmstrip` (one native retriever) |
| `AndroidEngine.isAvailable` | android_engine.dart:174 | cpu backend + device encoder |
| `AndroidEngine.open` / `reveal` / `share` | android_engine.dart:183, :186, :189 | intents via MediaStore URI |
| `AndroidEngine.pickVideos` | android_engine.dart:192 | SAF multi-select → content URIs |
| `AndroidEngine.pickFolder` | android_engine.dart:195 | SAF tree → video URIs (optional recursion) |
| `AndroidMediaExecutor.run` | android_engine.dart:211 | run task, progress, cancel, result mapping |
| `AndroidPreviewPlayer` (ctor → `_create`) | android_preview_player.dart:15, :42 | `create` → id + textureId; subscribe events (injectable channel/events for tests) |
| `AndroidPreviewPlayer.handleEvent` | android_preview_player.dart:65 | Native event → pos/dur/playing, rotation, display size (`w`/`h` arrive with rotation applied by `ReelsmithPlayerHost.emit`), `ended` edge → `completedStream`, `error` (deduped) → `errorStream` |
| `AndroidPreviewPlayer.open/play/pause/playOrPause/seek(fast:)/setVolume/setRate/setLooping` | android_preview_player.dart:126–150 | Player commands (`seek` sends `fast`; `loop` method) |
| `AndroidPreviewPlayer.buildView(fit:)` | android_preview_player.dart:153 | `Texture` in `RotatedBox(rotation)` inside `FittedBox(fit)` sized to the display size |
| `AndroidPreviewPlayer.dispose` | android_preview_player.dart:190 | release native player; the Dart side is always released |

## 3. Data Flows
- Engine start: `AppController.init -> AndroidEngine.create -> engineChannel.invokeMapMethod('init') -> ReelsmithEngine.init (native)`
- Probe: `AppController._probe -> AndroidEngine.probe -> ReelsmithEngine.probe (native) -> MediaInfo.fromAndroid`
- Poster: `AppController._probe -> AndroidEngine.thumbnail -> ReelsmithEngine.thumbnail (native)`
- Filmstrip: `EditorViewState._loadThumbs -> AndroidEngine.filmstrip -> ReelsmithEngine.filmstrip (native)`
- Pick files: `_HomeShellState._pickFiles -> AndroidEngine.pickVideos -> ReelsmithEngine.pickVideos (native) -> AppController.addPaths`
- Pick folder: `_HomeShellState._addFolder -> AndroidEngine.pickFolder -> ReelsmithEngine.pickFolder -> ReelsmithEngine.onActivityResult -> ReelsmithEngine.listTree (native) -> AppController.addPaths`
- Run job: `JobQueue._runCommand -> AndroidMediaExecutor.run -> progress listen (filter id) -> invokeMapMethod('run') -> ReelsmithEngine.run (native)`
- Cancel: `JobQueue.cancel -> CancelToken.cancel -> AndroidMediaExecutor.run (whenCancelled) -> invokeMethod('cancel') -> ReelsmithEngine.cancel (native)`
- Shared from other apps: `_mainAndroid -> AndroidEngine.listenShared -> invokeMethod('sharedUris') (launch) | engineChannel handler 'shared' (while running) -> deliver -> (view) onView -> AppController.addPaths(rest) -> AppController.playPath(first) | (share) onUris -> AppController.addPaths`
- Player page: `PlayerPageState.didChangeDependencies -> AppScope.players -> AndroidPreviewPlayer._create`; events `ReelsmithPlayerHost.emit -> AndroidPreviewPlayer.handleEvent -> videoSizeStream | completedStream | errorStream -> PlayerPageState`
- Share / open: `AppController.shareOutput|openOutput -> AndroidEngine.share|open -> ReelsmithEngine.share|open (native)`
- Preview: `EditorViewState.initState -> AppScope.players -> AndroidPreviewPlayer._create -> ReelsmithPlayerHost.onMethodCall('create') (native)`; `AndroidPreviewPlayer.open -> AndroidPreviewPlayer._call -> ReelsmithPlayerHost 'open'`; position: `ReelsmithPlayerHost.emit -> AndroidPreviewPlayer._create (listener) -> positionStream -> EditorViewState._onPosition`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AndroidEngine.create` | Build engine | — |
| `AndroidEngine.filesDir` | App files dir | — |
| `AndroidEngine.listenShared` | Shared videos | `onUris` callback |
| `AndroidEngine.probe` | Probe | `path` (content URI or file path) |
| `AndroidEngine.thumbnail` | One frame | `input`, `at`, `height` |
| `AndroidEngine.filmstrip` | Timeline frames | `input`, `duration`, `count`, `height` |
| `AndroidEngine.pickVideos` / `pickFolder` | System pickers | — / `recursive` |
| `AndroidEngine.open` / `reveal` / `share` | Intents | `path` |
| `AndroidMediaExecutor.run` | Execute task | `cmd`, `onProgress`, `onLog`, `cancel` |
| `AndroidPreviewPlayer._create` / `_call` | Native player | — / `method`, `args` |
| `AndroidPreviewPlayer.open/play/pause/playOrPause/seek/setVolume/setRate/buildView/dispose` | PreviewPlayer API | per method |
| External callees | `ReelsmithEngine.*`, `ReelsmithPlayerHost.*` (native, see android-native.md); `MediaInfo.fromAndroid` media_info.dart:45 | — |

## 5. Edge Cases
- `init` failure / null → `EngineException('Media engine failed to start…')` (android_engine.dart:39–58); no MP4 encoder found → assume H.264
- `probe` PlatformException → `EngineException` with native message (e.g. "Unsupported or corrupt file")
- `thumbnail`/`filmstrip` errors → null / list of nulls (never throw)
- Executor: task null → immediate failure; already-cancelled token → cancelled result; events for other ids ignored; speed derived from output time ÷ wall time after 0.5 s; native `cancelled: true` → cancelled; `error` text → `stderrTail`; PlatformException → `Error: …`; progress subscription always cancelled (android_engine.dart:201–237)
- Player: calls before `create` completes are awaited (`_ready`); calls after dispose ignored; rotation from events applied as quarter turns when the SurfaceProducer doesn't handle it; double dispose is a no-op
- Shared videos: `file://` URIs become POSIX paths, content URIs pass through; empty lists never call back; duplicates are dropped by `addPaths`; a content URI the sender did not grant shows as "Unsupported or corrupt file"
- Labels: SDK → Android version name (`_release` :86); API 24–37 map to Android 7–17
- Player create failure: `_create` catches the native `create` error, reports it once on `errorStream` and turns every later command into a no-op (no unhandled async errors in pages) (android_preview_player.dart:42–)
- Player dispose: a native `dispose` PlatformException (native player already gone) is ignored and the Dart side (subscription, all streams) is always released; second dispose is a no-op (:190–)
- Executor cancel: errors from the native `cancel` call are ignored; a token cancelled after the run finished sends nothing (`finished` flag) (android_engine.dart:227–247)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec (Android platform work) | all |
| 2026-11-15 | no-vcs | `listenShared`: Share-to / Open-with videos now reach the library (Dart side was missing); line refs refreshed | AndroidEngine.listenShared |
| 2026-11-15 | no-vcs | `_release` labels for Android 7–10 (minSdk 24) | AndroidEngine.label |
| 2026-11-21 | no-vcs | Player support: handleEvent (size, ended, error), seek fast flag, setLooping, buildView(fit) with aspect FittedBox, injectable channel; listenShared onView + map payload | AndroidPreviewPlayer.*, AndroidEngine.listenShared |
| 2026-12-04 | no-vcs | Edge cases: preview-player create failure reported once then no-op; dispose always releases the Dart side; executor ignores native cancel errors and never cancels a finished run; line refs refreshed | AndroidPreviewPlayer._create/dispose, AndroidMediaExecutor.run |
