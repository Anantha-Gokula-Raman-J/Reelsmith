# core — module spine
Source: lib/core/ | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## Responsibility
Everything that is not UI or platform glue: the engine contract and
capabilities, turning options into FFmpeg argument lists or Android task maps
(pure), running/cancelling FFmpeg on Windows, parsing progress and ffprobe
output, planning output paths, scheduling jobs, persisting settings.
`core/` never imports `app/`, `features/` or `platform/`.
`command_builder.dart`, `android_task_builder.dart` and `progress_parser.dart` do no I/O.

## Shared data types
| Type | Defined at | Role |
|---|---|---|
| `MediaEngine`, `EngineCapabilities`, `OutputRoots`, `EngineException` | lib/core/engine/media_engine.dart:99, :16, :90, :7 | Platform engine contract |
| `MediaCommandFactory` | lib/core/ffmpeg/command_builder.dart:43 | Builder interface (CommandBuilder, AndroidTaskBuilder) |
| `MediaInfo`, `VideoStreamInfo`, `AudioStreamInfo` | lib/core/models/media_info.dart | Parsed probe result (ffprobe JSON or Android map) |
| `ConvertOptions`, `OutputSettings`, `GifOptions`, option enums | lib/core/models/options.dart | User choices |
| `EditSpec`, `TrimRange`, `CropRect` | lib/core/models/edit_spec.dart:59, :9, :30 | Non-destructive edits |
| `BuiltCommand`, `CommandException` | lib/core/ffmpeg/command_builder.dart:16, :8 | args **or** task + expected duration + warnings + temp files |
| `ProgressSample` | lib/core/ffmpeg/progress_parser.dart:17 | outTime / speed / **fraction** |
| `RunResult`, `CancelToken`, `MediaExecutor` | lib/core/ffmpeg/ffmpeg_runner.dart:19, :10, :30 | Executor abstraction |
| `Job`, `JobKind`, `JobStatus` | lib/core/jobs/job.dart:29, :3, :15 | Unit of queued work |
| `QueueStats` | lib/core/jobs/job_queue.dart:13 | Totals + weighted overall % |
| `AppSettings` | lib/core/settings/app_settings.dart:10 | Persisted preferences |
| `AiClipState`, `AiEditorHost`, `AiToolRegistry`, `AssistantService`, `ChatTransport` | lib/core/ai/{editor_host:14,:143, tools:125, assistant_service:34, transport:99}.dart | AI assistant contract (specs/core/ai.md) |

## Submodules
| Spec | Files | Summary |
|---|---|---|
| [engines.md](../engines.md) | engine/media_engine.dart, ffmpeg_engine.dart, android_task_builder.dart | Engine contract, capabilities, Windows engine, Android task builder |
| [commands.md](../commands.md) | ffmpeg/command_builder.dart | `MediaCommandFactory`, FFmpeg args for every job type |
| [process.md](../process.md) | ffmpeg/ffmpeg_runner.dart, progress_parser.dart, toolchain.dart, thumbnails.dart | Executor, progress parsing, toolchain, thumbnails (Windows) |
| [jobs.md](../jobs.md) | jobs/*.dart | Job creation with safe output paths/roots; queue scheduling, fallback, cleanup |
| [models.md](../models.md) | models/*.dart | Data models (incl. `MediaInfo.fromAndroid`) and validation |
| [ai.md](../ai.md) | ai/*.dart | AI assistant: providers, privacy guard, transports, tools, planner, service, secret store |
| [settings-util.md](../settings-util.md) | settings/app_settings.dart, util/*.dart | Settings JSON, platform-aware path helpers, time format |

## Cross-module flows
- Any export: `AppController.<kind>` (app) `-> JobFactory.<kind> -> JobFactory.planOutput -> MediaCommandFactory.<kind> -> JobQueue.addAll -> JobQueue._pump -> JobQueue._run -> JobQueue._runCommand -> MediaExecutor.run` (`ProcessFfmpegExecutor` → ffmpeg.exe, or `AndroidMediaExecutor` → Kotlin, specs/platform)
- Windows start: `_mainWindows` (app) `-> AppController.init -> FfmpegEngine.create -> FfmpegToolchain.locate/verify/probeHardware -> AppController.attachEngine -> JobFactory.configure`
- Android start: `_mainAndroid` (app) `-> AppController.init -> AndroidEngine.create` (platform) `-> AppController.attachEngine -> JobFactory.configure (AndroidTaskBuilder, OutputRoots)`
- Library add: `AppController.addPaths -> scanVideoFolder | isContentUri -> AppController._probe -> MediaEngine.probe -> MediaInfo.parse | MediaInfo.fromAndroid`; then `MediaEngine.thumbnail`
- AI turn: `AssistantPanel` (features) `-> AssistantService.send -> ChatTransport.complete (OpenAiCompatibleTransport | AnthropicTransport | OfflinePlanner) -> AiToolRegistry.validate -> AiToolExecutor.run -> AiEditorHost (editor) -> EditSpec / AppController -> JobQueue` (specs/core/ai.md)

## Calls into other modules
None. `core` is called by `app`, `features` and `platform`.
External: `dart:io Process` (ffmpeg.exe / ffprobe.exe / taskkill / explorer.exe), `rootBundle`, `ChangeNotifier`.
