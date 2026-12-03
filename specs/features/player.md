# Player spec
Source: lib/features/player/player_page.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-21

## 1. Overview
Full video player for library items. Playback goes through `PreviewPlayer`
(`MediaKitPreviewPlayer` on Windows / libmpv, `AndroidPreviewPlayer` on Android /
ExoPlayer texture, `FakePreviewPlayer` in tests). The playlist is
`AppController.playlist` (usable library items); the current item is
`AppController.currentPlayerItem`. Overlay controls auto-hide while playing;
keyboard shortcuts; touch gestures; in-app fullscreen (overlay entry) plus
platform fullscreen (Android immersive + orientation, Windows window
fullscreen). Target of "Open with Reelsmith" (see app/bootstrap.md).
Depends on: app/controller.md (player APIs), features/editor.md (PreviewPlayer
contract), platform/android-dart.md (AndroidPreviewPlayer), ui tokens (app/shell.md).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `PlayerPage({onAddFiles})` | player_page.dart:23 | Page for `AppPage.player`; empty state offers "Add videos" |
| `PlayerPageState.togglePlay` | player_page.dart:128 | Play/pause button, Space/K, desktop click on video |
| `PlayerPageState.seekBy` | player_page.dart:133 | ±5 s arrows, ±10 s J/L and buttons, double-tap left/right third |
| `PlayerPageState.setVolume` / `toggleMute` | player_page.dart:145 / :150 | Volume slider, ↑/↓, M |
| `PlayerPageState.setRate` | player_page.dart:161 | Speed menu (`playerSpeeds` 0.25–2×) |
| `PlayerPageState.toggleLoop` | player_page.dart:167 | Loop button (`PreviewPlayer.setLooping`) |
| `PlayerPageState.toggleFit` | player_page.dart:173 | Fit (contain) ↔ Fill (cover) |
| `PlayerPageState.setFullscreen` | player_page.dart:198 | Fullscreen button, F, Esc, double-tap middle, system back exits |
| test getters `player`, `isFullscreen`, `position`, `videoSize`, `isPlaying` | player_page.dart:59-63 | Widget + on-device tests |

## 3. Data Flows
- Open from library: `MediaTile Play / compact menu 'play'` (library_page.dart:290, :760) -> `AppController.openInPlayer` (app_controller.dart:248) -> `HomeShell.build` (app.dart:137) -> `PlayerPageState.build` (:280) -> `_sync` (:96) -> post-frame `PreviewPlayer.open -> setVolume -> setRate -> setLooping -> play`
- Player tab with nothing chosen: `PlayerPageState.build` -> `AppController.currentPlayerItem` (app_controller.dart:241, first playable item) -> `_sync`
- Player creation: `didChangeDependencies` (:66) -> `AppScope.players(context)()` -> subscribe `positionStream/durationStream/playingStream/videoSizeStream/errorStream/completedStream` -> post-frame `_focus.requestFocus`
- Autoplay next: `completedStream` -> `_onCompleted` (:115) -> (autoplay on, not looping, not last) `AppController.playerStep(1)` (app_controller.dart:274) -> `openInPlayer` -> `_sync`
- Scrub: `_Controls` seek `Slider.onChanged` -> `PreviewPlayer.seek(fast: true)` (key frames) ; `onChangeEnd` -> `PreviewPlayer.seek(exact)` -> `_armHide`
- Keyboard: `Focus.onKeyEvent` -> `_onKey` (:228) -> `togglePlay | seekBy | setVolume | toggleMute | setFullscreen | AppController.playerStep` -> `_poke`
- Fullscreen on: `setFullscreen(true)` (:198) -> insert `_FullscreenLayer` (:389) into root overlay -> page shows placeholder `_stageSlot` (:369) -> `_platformFullscreen` (:212: Android `SystemChrome.setEnabledSystemUIMode(immersiveSticky)` + landscape/portrait by `videoSize`; Windows `windowManager.setFullScreen`)
- Fullscreen off: Esc / button / `PopScope.onPopInvokedWithResult` -> `setFullscreen(false)` -> remove overlay -> `_platformFullscreen(false)`
- Controls visibility: `MouseRegion.onHover` / button press -> `_poke` (:185) -> `_armHide` (:190, `Motion.hideDelay` 2.5 s while playing) -> `_controlsVisible = false`
- Playback error: `errorStream` -> `_error` -> `_Stage` shows `playerError` text

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `PlayerPageState.build` | Empty state or desktop (`_desktop` :305, playlist panel ≥ 1180 px) / compact (`_compact` :341) layout | context |
| `didChangeDependencies` | Creates one `PreviewPlayer` per page instance and wires streams | — |
| `_sync` | Opens a new item exactly once (by path), resets pos/size/error | `LibraryItem?` |
| `togglePlay` | `PreviewPlayer.playOrPause` | — |
| `seekBy` | Clamped relative seek + flash chip | `Duration` |
| `setVolume` / `toggleMute` | 0–100; mute remembers the previous level | `double` |
| `setRate` | Playback speed | `double` |
| `toggleLoop` | Loop current item | — |
| `toggleFit` | `BoxFit.contain` ↔ `cover` passed to `buildView(fit:)` | — |
| `setFullscreen` | In-app overlay + platform fullscreen | `bool` |
| `_onKey` | Space/K, ←/→, J/L, ↑/↓, M, F, Esc, N/P | `KeyEvent` |
| `_onCompleted` | Autoplay next unless looping / last / autoplay off | — |
| `_Stage.build` (:403) | Video layer with gestures; flash chip; scrim; controls (siblings — gestures never wrap controls) | — |
| `_Controls.build` (:519) | Seek bar, time, prev/next (≥ 2 items), ±10 s (wide), mute + volume (wide), speed, loop, fit (wide), fullscreen | `compact` = stage < 560 px |
| `_Playlist.build` (:681) | "Up next" list, autoplay switch, current item marked Playing/Paused | `compact` |

## 5. Edge Cases
- No playable items -> EmptyState "Nothing to play yet" (player_page.dart:284).
- Current item removed from the library -> `playerItem` reset, falls back to first playable (app_controller.dart:225, :241).
- Unreadable/probing items are not in the playlist (`usable`) (app_controller.dart:238).
- Single item -> no prev/next buttons; `playerNeighbour` returns null (app_controller.dart:267).
- Last item ends with autoplay on -> stays (no wrap); N/P wrap around.
- Loop on -> `completedStream` does not advance (`_onCompleted` :115).
- Seek past the end / before 0 -> clamped (`_clampPos` :139).
- Controls never hide while paused or while scrubbing (`_armHide` :190).
- Double-tap detector sits only on the video layer, so control buttons respond immediately (:403).
- Only one `buildView` is mounted at a time: the page shows a placeholder while fullscreen owns the view (:369).
- System back while fullscreen exits fullscreen instead of leaving the app (`PopScope`, :280).
- `windowManager` / `SystemChrome` unavailable (tests) -> errors swallowed; in-app fullscreen still works (:212).
- Page disposed while fullscreen -> overlay removed and platform fullscreen restored (`dispose` :260).
- Keyboard focus is taken post-frame so shortcuts work despite the shell's autofocus (:66).
- Video size unknown -> 16:9 stage on phones; portrait sizes clamp aspect to 0.56–2.4 (:341).
- Android rotated sources -> display size swapped by `AndroidPreviewPlayer.handleEvent` (platform/android-dart.md).

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-21 | no-vcs | Created: Player page (playlist, overlay controls, keyboard, gestures, fullscreen, autoplay, loop, speed, fit) | all |
| 2026-12-03 | no-vcs | Redesign: cinematic stage (radius 20, soft shadow), floating dark-glass control panel with accent seek bar and white circular play button, playlist on the muted tone with accent "Playing" row, `playerAddVideos` empty-state primary | build, _desktop, _compact, _Stage, _Controls, _Playlist |
