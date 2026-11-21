# features — module spine
Source: lib/features/ | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## Responsibility
The five pages (Media, Player, Editor, Queue, Settings) and the shared convert-options panel, each with a desktop
layout and a phone layout (`isCompact`, < 720 dp). Widgets hold only view
state; every action goes through `AppController` (app) or `JobQueue` (core).
Choices are filtered by `AppController.caps` so Android never offers what
the Media3 engine can't do. No engine commands are built here.

## Shared data types
| Type | Defined at | Role |
|---|---|---|
| `PreviewPlayer`, `PreviewPlayerFactory` | lib/features/editor/preview_player.dart:10, :43 | Playback abstraction for the editor preview and the Player page (fake in tests) |
| `MediaKitPreviewPlayer` | lib/features/editor/preview_player.dart:45 | Windows libmpv implementation; Android: `AndroidPreviewPlayer` (platform) |
| `PlayerPageState` | lib/features/player/player_page.dart:32 | Public state for tests: `player`, `isFullscreen`, `position`, `videoSize`, `isPlaying`, control methods |
| `MediaPoster` | lib/features/library/library_page.dart:322 | Poster + duration badge (library tiles, player playlist) |
| `EditorViewState` | lib/features/editor/editor_page.dart:73 | Public state for tests: `start`, `end`, `exportEdit`, `seek`, `setIn`, `setOut`, `snapshot`, `position` |
| `TrimTimeline` | lib/features/editor/trim_timeline.dart:15 | Filmstrip + handles + playhead |
| `CropOverlay` | lib/features/editor/crop_overlay.dart:8 | Draggable crop rect |
| `ConvertOptionsPanel` | lib/features/convert/convert_options_panel.dart:11 | Quality/format/encoder/audio controls |
| `JobTile`, `_JobMenu` | lib/features/queue/queue_page.dart:169, :309 | Job row / phone overflow |
| `mediaSummary`, `outputLocationText`, `convertSummary`, `startConvert`, `showAddSheet`, `showConvertOptionsSheet` | lib/features/library/library_page.dart:211, :453, :465, :471, :484, :518 | Shared helpers |

## Submodules
| Spec | Files | Summary |
|---|---|---|
| [library.md](../library.md) | library/library_page.dart | Media list/cards, selection, single/batch convert, sheets |
| [player.md](../player.md) | player/player_page.dart | Video player: playlist, overlay controls, keyboard/gestures, fullscreen, autoplay, loop, speed |
| [convert-panel.md](../convert-panel.md) | convert/convert_options_panel.dart | Caps-filtered options UI |
| [editor.md](../editor.md) | editor/*.dart | Player, timeline, crop, shortcuts, tool tabs, phone layout |
| [queue.md](../queue.md) | queue/queue_page.dart | Job list, %, controls, logs, phone menu |
| [settings.md](../settings.md) | settings/settings_page.dart | Output, behaviour, theme, encoders, about |

## Cross-module flows
- `LibraryPage` / `EditorPage` → `AppController.convert|animated|snapshot|frames|extractAudio|merge` → `JobFactory` → `JobQueue`
- `ConvertOptionsPanel.onChanged` → `AppController.updateSettings` → `EngineCapabilities.sanitize` → `SettingsStore.save`
- `QueuePage` → `JobQueue.cancel|cancelAll|retry|remove|clearFinished|setPaused`; output actions → `AppController.openOutput|revealOutput|shareOutput` → `MediaEngine`
- `PlayerPage` → `AppController.currentPlayerItem|playerStep|openInEditor`; playback via `AppScope.players`
- `EditorViewState._loadThumbs` → `MediaEngine.filmstrip`; preview via `AppScope.players` (`MediaKitPreviewPlayer` | `AndroidPreviewPlayer`)

## Calls into other modules
app (`AppScope`, `AppController`, `Brand`, ui tokens + widgets), core (models, `JobQueue`, `MediaEngine` via controller, time/path utils).
External: `media_kit`, `media_kit_video`, `file_picker` (Windows custom folder), `window_manager` (player fullscreen on Windows).
