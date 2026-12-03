# Editor spec
Source: lib/features/editor/{editor_page,trim_timeline,crop_overlay,preview_player}.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
`EditorPage` shows an empty state/picker or an `EditorView` keyed by the item
path. `EditorViewState` owns the `PreviewPlayer` (from `AppScope.players`:
media_kit on Windows, `AndroidPreviewPlayer` on Android), playhead
(`ValueNotifier`), trim `start/end`, `EditSpec edit`, crop state and filmstrip
thumbnails (via `MediaEngine.filmstrip`). `exportEdit` folds trim+crop into the
`EditSpec` passed to every export. Desktop: preview column + 330–380 px tool
panel. Phone (`isCompact`): `_buildCompact` stacks preview (≤ 32 % height),
transport, 52 px timeline, two-line trim row and the tabbed tools. Tabs:
AI (assistant, first and selected on open — specs/features/assistant.md), Adjust, Export, GIF, Snapshot, Audio — options filtered by `AppController.caps`.
`EditorViewState` implements `AiEditorHost` (state, applyEdit, seek, exports).
Depends on: app, core models/time utils, convert-panel, platform player (via factory).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `EditorPage.build` | editor_page.dart:25 | Empty state with candidates, else `EditorView` |
| `EditorViewState.initState` | editor_page.dart:106 | Create player, subscribe, open file, load filmstrip |
| `EditorViewState._loadThumbs` | editor_page.dart:131 | `MediaEngine.filmstrip` (14 frames) |
| `EditorViewState.exportEdit` | editor_page.dart:102 | Trim/crop folded into EditSpec |
| `EditorViewState.seek` / `togglePlay` / `step` | editor_page.dart:160, :166, :173 | Transport |
| `EditorViewState.setIn` / `setOut` | editor_page.dart:178, :185 | Trim points |
| `EditorViewState.snapshot` | editor_page.dart:210 | Snapshot at playhead |
| `EditorViewState.validationErrors` | editor_page.dart:216 | Disable exports + banner |
| `EditorViewState._onKey` | editor_page.dart:218 | Keyboard shortcuts (desktop) |
| `EditorViewState.build` | editor_page.dart:257 | Compact → `_buildCompact` (:260) |
| `EditorViewState._buildCompact` | editor_page.dart:334 | Phone layout |
| `EditorViewState._buildTransport` / `_buildTrimRow` | editor_page.dart:426, :505 | Floating transport pill (key `transportPill`; accent play `playPause`, time, loop, mute, `snapshotButton`; < 640 px compact); trim row (< 760 icons; < 520 two-line) with accent clip length when trimmed |
| `EditorTool` / `EditorViewState.tools` / `toolTabs` | editor_page.dart:23, :416, :90 | Ordered tool list (AI, Adjust, Export, GIF, Snapshot, Audio); state-owned `TabController` (the phone layout reacts to the AI tab) |
| `EditorViewState.state` / `applyEdit` / `exportVideo` / `exportGif` / `extractAudio` / `snapshot([at])` | editor_page.dart:206, :227, :271, :279, :287, :353 | `AiEditorHost` for the assistant (specs/features/assistant.md); `snapshot()` from the UI shows a snackbar |
| `EditorViewState._buildPanel` / `_toolBody` / `_toolAction` | editor_page.dart:736, :776, :786 | `ToolTabs` (scrollable segmented, fits 6) + `TabBarView` + the active tool's single accent action pinned at the bottom (`continueExport`, `exportClip`, `createGif`, `captureFrame`, `extractAudio`; AI → none, the composer is its primary, and its body is not wrapped in the tab scroll view) |
| `EditorViewState._adjustTab` / `_exportTab` / `_gifTab` / `_snapshotTab` / `_audioTab` | editor_page.dart:709, :907, :936, :1034, :1124 | Tool bodies (no filled buttons; secondary actions only) |

| `TrimTimeline` | trim_timeline.dart:15 | Filmstrip, handles, playhead; ruler ticks adapt to width (:260) |
| `CropOverlay` | crop_overlay.dart:8 | Draggable crop rect |
| `PreviewPlayer` / `MediaKitPreviewPlayer` | preview_player.dart:10, :45 | Playback contract shared with the Player page: position/playing/duration + `videoSizeStream`, `completedStream`, `errorStream`, `seek(fast:)`, `setLooping`, `buildView(fit:)` (Android impl in specs/platform/android-dart.md; Player in specs/features/player.md) |

## 3. Data Flows
- Open: `_CompactTile | _MediaTile | EditorPage.build -> AppController.openInEditor -> EditorPage.build -> EditorViewState.initState -> AppScope.players -> PreviewPlayer.open -> EditorViewState._loadThumbs -> MediaEngine.filmstrip`
- Playhead: `PreviewPlayer.positionStream -> EditorViewState._onPosition -> (loop) PreviewPlayer.seek(start)`
- Play: `_onKey(Space/K) | play button -> EditorViewState.togglePlay -> EditorViewState.seek -> PreviewPlayer.playOrPause`
- Frame step: `_onKey(←/→) | buttons -> EditorViewState.step -> PreviewPlayer.pause -> EditorViewState.seek -> clampDuration -> PreviewPlayer.seek`
- Set in/out: `_onKey(I/O) | buttons | _TimeBoxState._commit -> EditorViewState.setIn | EditorViewState.setOut -> clampDuration`
- Drag handles: `TrimTimeline.build -> _TrimTimelineState._apply -> _TrimTimelineState._at -> onStartChanged|onEndChanged -> onSeek -> EditorViewState.seek`
- Crop: `EditorViewState._adjustTab -> CropRect.centeredAspect`; `CropOverlay (pan) -> _CropOverlayState._begin -> _CropOverlayState._update -> CropRect.evenAligned`
- Export: `EditorViewState._toolAction(export) -> EditorViewState.exportEdit -> AppController.convert -> JobFactory.convert -> JobQueue.addAll`
- GIF: `EditorViewState._toolAction(gif) -> AppController.animated`; Snapshot: `_onKey(S) | button -> EditorViewState.snapshot -> AppController.snapshot`
- Frames: `EditorViewState._snapshotTab (:977) -> AppController.frames`; Audio: `EditorViewState._toolAction(audio) -> AppController.extractAudio`
- Option changes: tabs `-> AppController.updateSettings` (:809, :831, :947, :1047, :1059)
- Open recent snapshot: `EditorViewState._snapshotTab (:1002) -> AppController.openOutput -> MediaEngine.open`
- Dispose: `EditorViewState.dispose (:146) -> PreviewPlayer.dispose`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `EditorPage.build` | Page | — |
| `EditorViewState.initState` / `dispose` / `_loadThumbs` / `_onPosition` | Lifecycle | `item` / `p` |
| `EditorViewState.seek` / `togglePlay` / `step` | Transport | `to` / — / `frames` |
| `EditorViewState.setIn` / `setOut` | Trim | `at?` |
| `EditorViewState.snapshot` | Capture | — |
| `EditorViewState._onKey` | Shortcuts | `node`, `e` |
| `EditorViewState._buildCompact` / `_buildTransport` / `_buildTrimRow` | Layout | `t` |
| `EditorViewState._adjustTab` / `_exportTab` / `_gifTab` / `_snapshotTab` / `_audioTab` | Tools | `t` |
| `_TrimTimelineState._apply` / `_at` | Timeline math | trim_timeline.dart:64, :51 |
| `_CropOverlayState._begin` / `_update` | Crop drag | crop_overlay.dart:97, :103 |
| `_TimeBoxState._commit` | Typed timecode | editor_page.dart:1107 |

## 5. Edge Cases
- Interlaced source → deinterlace pre-enabled (editor_page.dart:111); the switch is hidden when `caps.deinterlace` is false (Android)
- ffprobe/probe duration preferred; player duration used only when it was zero
- Loop keeps playback inside the selection; play outside the range jumps to start
- `setIn` ≤ end − 100 ms; `setOut` ∈ [start + 100 ms, duration]
- Shortcuts ignored while a text field has focus
- Timeline: grab decided at pointer-down; handles never cross; ruler label count = width ÷ ~72 px (1–6) so phones don't overflow
- Phone transport shows `mm:ss / mm:ss` (no ms) to fit; time boxes share width (`width: null`)
- Export/GIF/audio buttons disabled when `validationErrors` non-empty
- GIF tab: format selector only when the engine supports > 1 animated format (Android: GIF only); snapshot/audio format lists from caps; audio bitrate disabled when `caps.audioBitrate` is false
- Leaving the editor disposes the player and the assistant (a running turn is cancelled first)
- Shortcuts are ignored when the primary focus is inside any `EditableText` (ancestor check: the assistant composer and the time boxes)
- Phone + AI tab: trim row hidden; with the keyboard open (`View.of(context).viewInsets`) transport and timeline hide and the preview shrinks

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Phone layout (`_buildCompact`, two-line trim row, compact time label), filmstrip via `MediaEngine.filmstrip`, caps-filtered tabs, adaptive ruler, open via `AppController.openOutput`; line refs refreshed | build, _buildCompact, _buildTrimRow, _buildTransport, _loadThumbs, tabs, _Ruler |
| 2026-11-21 | no-vcs | PreviewPlayer contract extended (videoSize/completed/error streams, seek fast flag, setLooping, buildView fit) for the Player page; editor uses defaults | PreviewPlayer, MediaKitPreviewPlayer |
| 2026-12-03 | no-vcs | AI tab first (`EditorTool.ai`, `AssistantPanel`), `EditorViewState implements AiEditorHost`, state-owned `toolTabs`, phone layout for the AI tab/keyboard, `snapshot([at])`, shortcut guard fixed for text fields | tools, toolTabs, state, applyEdit, exportVideo, exportGif, extractAudio, snapshot, seek, _onKey, _buildCompact, _buildPanel, _toolBody, _toolAction, dispose |
| 2026-12-03 | no-vcs | Redesign: preview-first layout (radius 20 stage), floating transport pill, `EditorTool` + `ToolTabs` (room for a 6th "AI" tab), per-tool primary pinned in a footer (`_toolAction`; Adjust → "Continue to export"), timeline selected-range tint (`trimSelection`), tool panel on the muted tone | build, _buildCompact, _buildTransport, _buildTrimRow, _buildPanel, _toolBody, _toolAction, TrimTimeline |
| 2026-12-04 | no-vcs | Snapshot tab "Recent snapshots" grid moved to `_recentSnapshots()` inside a `ListenableBuilder(listenable: c.queue)` — it never refreshed before (the controller does not forward queue changes); widget coverage for every tab (test/widgets/coverage_editor_test.dart) | _snapshotTab, _recentSnapshots |
