# Reelsmith specs — read this first
Language: Dart / Flutter (Windows + Android) + Kotlin (Android engine) | Commit: no-vcs | Generated: 2026-11-15 (updated: Android platform; 2026-11-21: Player, Astryx design system)

## How to use
1. Read this file and find the module/submodule for your task (lookup table below).
2. Open that module's `common/README.md` (spine: shared types, cross-module flows).
3. Open the submodule spec; use its **Entry Points** and **Data Flows** sections.
4. Read source only for the methods those sections name, by line range
   (`sed -n 'START,ENDp' file` / Read with offset+limit). Do not read whole files.
5. When your change affects a spec, update the affected sections and append a
   History row in the same change.

There are no HTTP routes or message consumers. Entry points are: `main()`
(→ `_mainWindows` / `_mainAndroid`), UI event handlers (buttons, keys,
drag-drop, window close, Android pickers/intents), the public methods of
`AppController` / `JobQueue`, and the Android platform channels
(`reelsmith/engine`, `reelsmith/progress`, `reelsmith/player`, `reelsmith/player_events`), and "Open with" (Android VIEW intent, Windows single CLI file → Player).

## Modules
| Module | Spine | Submodules (path → keywords) |
|---|---|---|
| core | [core/common/README.md](core/common/README.md) | [core/engines.md](core/engines.md) → MediaEngine, EngineCapabilities, sanitize, OutputRoots, FfmpegEngine, AndroidTaskBuilder, bitrate presets, task maps · [core/commands.md](core/commands.md) → MediaCommandFactory, FFmpeg args, filters, gif, snapshot, merge, CommandException · [core/process.md](core/process.md) → MediaExecutor, run ffmpeg, cancel, progress parse/fraction, toolchain, thumbnails · [core/jobs.md](core/jobs.md) → Job, JobQueue, JobFactory, output paths/roots, fallback, concurrency · [core/models.md](core/models.md) → MediaInfo (ffprobe + Android), options, EditSpec · [core/ai.md](core/ai.md) → AI providers, privacy guard, transports, tool catalog + validation, offline planner, AssistantService, SecretStore, AiServices · [core/settings-util.md](core/settings-util.md) → settings.json, AI settings fields, Windows/POSIX paths, content URIs, time format |
| platform | [platform/common/README.md](platform/common/README.md) | [platform/android-dart.md](platform/android-dart.md) → AndroidEngine, channels, AndroidMediaExecutor, pickers, shared/Open-with intents, AndroidPreviewPlayer (events, size, loop) · [platform/android-native.md](platform/android-native.md) → ReelsmithEngine.kt, Media3 Transformer, MMR, GifEncoder, SilentAudio (merge padding), ExoPlayer texture, ProcessingService, MainActivity |
| app | [app/common/README.md](app/common/README.md) | [app/bootstrap.md](app/bootstrap.md) → main, _mainWindows/_mainAndroid, taskbar, close guard · [app/controller.md](app/controller.md) → AppController, engine attach, library, addPaths, job creation, output actions · [app/shell.md](app/shell.md) → AppScope, adaptive shell, NavigationBar, sidebar, pickers, drag & drop, Astryx design tokens, theme, primitives, isCompact |
| features | [features/common/README.md](features/common/README.md) | [features/library.md](features/library.md) → media list/cards, select, batch/single convert, sheets · [features/player.md](features/player.md) → video player, playlist, fullscreen, autoplay, loop, speed, keyboard, gestures, Open with · [features/convert-panel.md](features/convert-panel.md) → presets UI, caps filtering · [features/editor.md](features/editor.md) → player, timeline, crop, shortcuts, tabs, phone layout · [features/queue.md](features/queue.md) → job list, %, cancel/retry, log, share · [features/settings.md](features/settings.md) → output, theme, concurrency, encoders, AI assistant (keys, provider, model) · [features/assistant.md](features/assistant.md) → editor AI tab, chat, review, What the AI sees, AiEditorHost |

## Task → spec lookup
| Task keywords | Spec |
|---|---|
| add a platform/engine feature, capability, hide an option on Android | core/engines.md + app/controller.md |
| new FFmpeg flag, quality value, codec/container rule, filter order | core/commands.md |
| Android encoding behaviour, bitrate presets, task keys | core/engines.md (AndroidTaskBuilder) + platform/android-native.md (transform) |
| GIF quality/palette/dither (Android) | platform/android-native.md (GifEncoder) |
| GIF/WebP via FFmpeg, snapshot args, frame export, merge (Windows) | core/commands.md |
| progress %, ETA, speed, fraction | core/process.md + core/jobs.md + platform/android-dart.md |
| cancel, cleanup, GPU→CPU retry, concurrency | core/jobs.md + core/process.md |
| ffmpeg not found, extraction, hardware detection | core/process.md + core/engines.md (FfmpegEngine) |
| Android pickers, content URIs, shared intents, permissions | platform/android-native.md + app/shell.md |
| output naming, overwrite policy, subfolder, Movies/Pictures/Music roots | core/jobs.md (planOutput, outputDirFor) |
| probe parsing (ffprobe or Android), rotation, fps | core/models.md + platform/android-native.md (probe) |
| trim/crop/rotate/speed validation | core/models.md (EditSpec) + features/editor.md |
| settings persistence, paths on Android vs Windows | core/settings-util.md |
| startup per platform, taskbar, close guard | app/bootstrap.md |
| add files/folders, duplicates, probing, posters | app/controller.md |
| navigation, phone bottom bar, progress strip, drag & drop, theme | app/shell.md |
| media list, batch vs single convert, options sheet | features/library.md |
| preset/encoder/format dropdowns | features/convert-panel.md |
| video player page, playlist, fullscreen, autoplay, playback speed/loop | features/player.md (+ platform/android-dart.md, platform/android-native.md for ExoPlayer) |
| "Open with Reelsmith", play a file from another app / CLI | app/bootstrap.md + app/controller.md (playPath) + platform/android-native.md (onIntent) |
| colours, radii, spacing, shadows, motion, typography, restyle a widget | app/shell.md (design system) + .claude/skills/reelsmith-design-system |
| PreviewPlayer contract (streams, seek, loop) | features/editor.md + features/player.md + platform/android-dart.md |
| dependency licenses (rule 10) | tool/check_licenses.dart, tool/license_exceptions.txt |
| preview player, timeline, keyboard shortcuts, export tabs | features/editor.md (+ platform/android-dart.md for ExoPlayer) |
| queue page, share/open outputs | features/queue.md |
| settings page | features/settings.md |
| AI assistant, chat editing, tools, providers, API keys, privacy guard | core/ai.md + features/assistant.md |
| AI chat in the editor, assistant panel, suggestion chips, review Accept/Reject, What the AI sees | features/assistant.md (+ core/ai.md for providers/tools/planner) |
| AI provider, API key, model, base URL, Never use online AI, Test connection | features/settings.md (AI assistant) + features/assistant.md |
| foreground service / notification | platform/android-native.md (ProcessingService) |

Related harness docs: `CLAUDE.md`, `docs/harness/{ARCHITECTURE,SPECS,EDGE_CASES,TESTING}.md`.
