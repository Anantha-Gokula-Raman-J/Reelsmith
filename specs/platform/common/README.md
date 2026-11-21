# platform — module spine
Source: lib/platform/android/, android/app/src/main/kotlin/com/reelsmith/reelsmith/ | Language: Dart + Kotlin | Commit: no-vcs | Generated: 2026-11-15

## Responsibility
The Android implementation of `MediaEngine` and `PreviewPlayer`. Dart side
talks to Kotlin over channels; Kotlin does all media work with AndroidX
Media3 (Transformer, ExoPlayer), MediaMetadataRetriever, a native GIF
encoder, the Storage Access Framework pickers, MediaStore, intents and a
foreground service.

## Channels (shared contract)
| Channel | Kind | Dart side | Kotlin side |
|---|---|---|---|
| `reelsmith/engine` | MethodChannel | `engineChannel` android_engine.dart (top) | `ReelsmithEngine.onMethodCall` ReelsmithEngine.kt:106 |
| `reelsmith/progress` | EventChannel `{id, fraction}` | `progressChannel` | `ReelsmithEngine.emitProgress` :100 |
| `reelsmith/player` | MethodChannel | `playerChannel` android_preview_player.dart (top) | `ReelsmithPlayerHost.onMethodCall` ReelsmithPlayer.kt:70 (create/open/play/pause/seek{fast}/volume/rate/loop/dispose) |
| `reelsmith/player_events` | EventChannel `{id,pos,dur,buf,playing,ended,rotation,w,h,error?}` | `playerEvents` | `ReelsmithPlayerHost.emit` :51 |

Engine methods: `init`, `filesDir`, `probe`, `thumbnail`, `filmstrip`, `run`,
`cancel`, `pickVideos`, `pickFolder`, `open`, `share`, `sharedUris`
(ReelsmithEngine.kt:109–120); native → Dart `shared` (onIntent).

## Shared data types
| Type | Defined at | Role |
|---|---|---|
| Task map (`BuiltCommand.task`) | built by lib/core/engine/android_task_builder.dart | `op` = transform / gif / snapshot / frames + parameters |
| Probe map | ReelsmithEngine.kt:214 → `MediaInfo.fromAndroid` media_info.dart:45 | displayName, size, durationMs, video{…}, audio[…] |
| `RunningJob` | ReelsmithEngine.kt:83 | cancelled flag, transformer, fraction, title |

## Submodules
| Spec | Files | Summary |
|---|---|---|
| [android-dart.md](../android-dart.md) | lib/platform/android/*.dart | AndroidEngine, AndroidMediaExecutor, AndroidPreviewPlayer |
| [android-native.md](../android-native.md) | android/app/src/main/kotlin/.../*.kt | ReelsmithEngine, GifEncoder, ReelsmithPlayerHost, ProcessingService, MainActivity |

## Cross-module flows
- Start: `_mainAndroid (app) -> AndroidEngine.filesDir -> AppController.init -> AndroidEngine.create -> ReelsmithEngine.init`
- Job: `JobQueue._runCommand (core) -> AndroidMediaExecutor.run -> ReelsmithEngine.run -> ReelsmithEngine.transform | gif | snapshot | frames -> emitProgress -> AndroidMediaExecutor (listener) -> JobQueue onProgress`
- Preview: `EditorViewState.initState (features) -> AndroidPreviewPlayer -> ReelsmithPlayerHost.onMethodCall('create') -> ExoPlayer -> SurfaceProducer texture`

## Calls into other modules
core (engine contract, task builder, models, executor types). External: AndroidX Media3, androidx.core, Android framework, Flutter embedding.
