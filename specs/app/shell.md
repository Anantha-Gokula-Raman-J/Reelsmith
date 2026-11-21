# Shell, scope & design system spec
Source: lib/app/app.dart, lib/app/theme.dart, lib/ui/tokens.dart, lib/ui/widgets.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15 (updated 2026-11-21: Astryx redesign, Player nav)

## 1. Overview
`AppScope` (InheritedNotifier over `AppController`) plus the injected
`PreviewPlayerFactory`. `ReelsmithApp` builds `MaterialApp`; its `builder`
swaps in the touch type scale at phone widths. `HomeShell` picks the layout:
desktop (Astryx SideNav `_Sidebar` + raised page surface, shortcuts,
drag-drop on Windows) or phone (`_CompactShell`: page + live progress strip
+ M3 `NavigationBar` with badges). Navigation: Media, Player, Editor, Queue,
Settings (Ctrl+1..5). Pickers use the Android SAF engine methods on Android
and `file_picker` elsewhere.
Design system = Astryx (github.com/meta/astryx, MIT) Neutral theme:
`ui/tokens.dart` (palette, `AppTokens` semantic colours + shadows, `Radii`,
`Space`, `Motion`, `ControlSize`, `Tone`, `Elevation`), `theme.dart`
(`buildTheme` maps tokens onto Material components, pins the platform font),
`ui/widgets.dart` (primitives + `isCompact`). Rules: skill
`.claude/skills/reelsmith-design-system`.
External: `file_picker`, `desktop_drop`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AppScope.of` / `read` / `players` | app.dart:27, :28, :29 | Controller / player factory access |
| `messengerKey` / `navigatorKey` | app.dart:33, :36 | Snackbars & dialogs from main.dart |
| `ReelsmithApp.build` | app.dart:44 | MaterialApp (themeMode from settings; `builder` → `buildTheme(touch: true)` when compact, :59) |
| `_nav` | app.dart:76 | Media, Player, Editor, Queue, Settings + shortcuts Ctrl+1..5 |
| `_HomeShellState._pickFiles` | app.dart:94 | `AndroidEngine.pickVideos` or `FilePicker.pickFiles` |
| `_HomeShellState._addFiles` / `_addFolder` | app.dart:106, :114 | Pick → `addPaths` (folder: SAF tree on Android) |
| `_HomeShellState.build` | app.dart:133 | Page switch incl. `PlayerPage(onAddFiles)` (:137); compact → `_CompactShell` (:147); desktop shortcuts (:188–190), Windows DropTarget (:196) |
| `_CompactShell.build` | app.dart:224 | Progress strip (key `miniProgress` :242), divider + NavigationBar with badges (:253) |
| `_Sidebar.build` | app.dart:286 | Brand, primary "Add videos", WORKSPACE nav, mini % (`Surface` low), tool status dot (`· GPU` only with backend choice :450) |
| `_NavTileState.build` | app.dart:378 | Hover tint, selected = raised surface (light) / ring (dark), badge |
| `buildTheme(brightness, {touch})` | theme.dart:31 | Tokens → ThemeData: desktop base 14 px ×1.2, touch 16 px ×1.1736; monochrome accent; component themes |
| `AppTokens.light` / `darkTokens` / `of` | tokens.dart:103 | Semantic colours (body, surface, card, accent, text, border, overlay, focusRing, status + muted) |
| `AppTokens.shadow` / `ring` / `tone` | tokens.dart:223, :238, :251 | Astryx low/med/high shadows; dark inset ring; badge colours per `Tone` |
| `Radii` / `Space` / `Motion` / `ControlSize` | tokens.dart:47, :62, :75, :92 | Role radii 6/10/12/28/pill; 4 px spacing; 125/300/700 ms + `Motion.of` (reduce motion) |
| `Surface` / `SectionCard` / `PageHeader` | widgets.dart:36, :74, :112 | Elevated surface, titled card, page title row |
| `Field` / `Choice` / `StatusChip` / `StatusDot` / `Kbd` | widgets.dart:142, :166, :204, :239, :263 | Form label, dropdown, tone badge, dot, shortcut hint |
| `jobStatusChip` / `EmptyState` / `PercentBar` | widgets.dart:285, :295, :337 | Job status badge, empty state, progress bar |
| `isCompact` | widgets.dart:387 | < 720 dp |

## 3. Data Flows
- Add files: `_HomeShellState._addFiles -> _HomeShellState._pickFiles -> AndroidEngine.pickVideos | FilePicker.platform.pickFiles (external) -> AppController.go -> AppController.addPaths`
- Add folder: `_HomeShellState._addFolder -> AndroidEngine.pickFolder | FilePicker.platform.getDirectoryPath (external) -> AppController.go -> AppController.addPaths -> (0 added) showSnackBar`
- Drag & drop (Windows): `DropTarget.onDragDone (external, app.dart:196) -> AppController.go -> AppController.addPaths`
- Shortcut nav (desktop): `CallbackShortcuts (Ctrl+1..5 over _nav) -> AppController.go`
- Phone nav: `NavigationBar.onDestinationSelected -> AppController.go`; strip tap → `AppController.go(AppPage.queue)`
- Progress: `JobQueue (notify) -> ListenableBuilder -> _Sidebar.build | _CompactShell.build -> JobQueue.stats -> PercentBar`
- Page render: `_HomeShellState.build -> LibraryPage | PlayerPage | EditorPage | QueuePage | SettingsPage` (AnimatedSwitcher, `Motion.fast`)
- Theming: `ReelsmithApp.build -> buildTheme(light|dark) -> AppTokens (ThemeExtension)`; compact: `MaterialApp.builder -> isCompact -> buildTheme(touch: true)`; widgets: `AppTokens.of(context) -> k.<role> | k.shadow(Elevation)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AppScope.of` / `read` / `players` | Access | `context` |
| `ReelsmithApp.build` | Root | `controller`, `playerFactory` |
| `_HomeShellState._pickFiles` / `_addFiles` / `_addFolder` | Pickers | — |
| `_HomeShellState.build` | Shell | — |
| `_CompactShell.build` | Phone shell | `body` |
| `_Sidebar.build` / `_NavTileState.build` | Desktop sidebar / nav item | `onAddFiles` / `item`, `selected`, `badge` |
| `buildTheme` / `isCompact` | Theme / breakpoint | `brightness`, `touch` / `context` |
| `AppTokens.of` / `shadow` / `ring` / `tone` | Token access | `context` / `Elevation` / `Tone` |
| External callees | `AndroidEngine.pickVideos` / `pickFolder` (specs/platform/android-dart.md), `FilePicker`, `DropTarget` | — |

## 5. Edge Cases
- Picker cancelled → no-op; folder with no new videos → snackbar
- Drag-drop wired only on Windows; shortcuts only in the desktop layout
- Strip hidden on the Queue page and when idle; Queue badge = active jobs, Media badge = item count
- Page surface is a `Material` so ink/ListTile backgrounds render; snackbars use `persist: false`
- Edge-to-edge on Android: `SafeArea(bottom: false)` + status-bar style per brightness
- `BrandMark` falls back to a gradient icon if the PNG is missing
- Touch type scale is larger: anything that budgets pixels per label must derive it from the text style (trim ruler, trim_timeline.dart `_Ruler`)
- Font family pinned per platform (Segoe UI / Roboto); Figtree (Astryx default) is OFL and not bundled
- Reduce-motion: durations go through `Motion.of` → zero
- Selection uses `AppTokens.focusRing` (blue ring), never elevation or heavy fills

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Adaptive shell (`_CompactShell`, NavigationBar, progress strip), `_pickFiles` with Android SAF, Windows-only drag-drop, `isCompact`, EmptyState padding; line refs refreshed | _HomeShellState.*, _CompactShell.build, isCompact |
| 2026-11-21 | no-vcs | Astryx Neutral redesign: tokens.dart (AppTokens, Radii, Space, Motion, ControlSize), buildTheme(touch), new primitives (Surface, PageHeader, StatusDot, Kbd), SideNav restyle, Player nav item, Ctrl+1..5 | ReelsmithApp.build, _nav, _Sidebar, _NavTileState, buildTheme, AppTokens.*, widgets.* |
