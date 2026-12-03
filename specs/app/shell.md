# Shell, scope & design system spec
Source: lib/app/app.dart, lib/app/theme.dart, lib/ui/tokens.dart, lib/ui/widgets.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15 (updated 2026-11-21: Astryx redesign, Player nav; 2026-12-03: ember accent redesign)

## 1. Overview
`AppScope` (InheritedNotifier over `AppController`) plus the injected
`PreviewPlayerFactory` and `AiServices` (`ReelsmithApp(ai:)`; main.dart passes
`AiServices(secrets: SecureSecretStore())`; null → in-memory key store for tests). `ReelsmithApp` builds `MaterialApp`; its `builder`
swaps in the touch type scale at phone widths. `HomeShell` picks the layout:
desktop (quiet `_Sidebar` with an accent indicator pill + raised page surface
(radius 20) on the canvas, shortcuts, drag-drop on Windows) or phone
(`_CompactShell`: page, then — below it, never over it — a progress pill
while busy and a floating pill `NavigationBar` with badges that respects the
bottom safe area). Every page is wrapped in one `PageEntrance` (fade + 8 px
rise; reduce-motion → none). Navigation: Media, Player, Editor, Queue,
Settings (Ctrl+1..5). Pickers use the Android SAF engine methods on Android
and `file_picker` elsewhere.
Design system = Astryx Neutral foundation (github.com/meta/astryx, MIT)
refreshed 2026-12: one warm **ember** accent (`Ember` ramp, from the brand
gradient) for the single primary action per page, selection/focus rings,
nav indicator and progress; layered tonal surfaces (canvas `body` → `surface`
→ `card` → `raised`), hairline borders, radii 6/10/14/20/28/pill, shadows only
on floating things; page titles 30 px desktop / 26 px phone, w700, −0.5
tracking; tabular figures in every text role.
`ui/tokens.dart` (palette, `AppTokens` semantic colours + shadows, `Radii`,
`Space`, `Motion`, `ControlSize`, `Tone`, `Elevation`), `theme.dart`
(`buildTheme` maps tokens onto Material components, pins the platform font),
`ui/widgets.dart` (primitives + `isCompact`). Rules: skill
`.claude/skills/reelsmith-design-system`.
Hierarchy per page: nav → title + one-line context → at most ONE filled accent
action (desktop: rightmost in the header; phone: sticky bottom bar / pinned
tool footer) → content → secondary (outlined / ghost / icon) → metadata.
The sidebar's "Add videos" is tonal (raised neutral) so pages own the accent.
External: `file_picker`, `desktop_drop`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AppScope.of` / `read` / `players` / `ai` | app.dart:32, :33, :34, :35 | Controller / player factory / AI services access |
| `messengerKey` / `navigatorKey` | app.dart:33, :36 | Snackbars & dialogs from main.dart |
| `ReelsmithApp.build` | app.dart:44 | MaterialApp (themeMode from settings; `builder` → `buildTheme(touch: true)` when compact, :59) |
| `_nav` | app.dart:76 | Media, Player, Editor, Queue, Settings + shortcuts Ctrl+1..5 |
| `_HomeShellState._pickFiles` | app.dart:94 | `AndroidEngine.pickVideos` or `FilePicker.pickFiles` |
| `_HomeShellState._addFiles` / `_addFolder` | app.dart:106, :114 | Pick → `addPaths` (folder: SAF tree on Android) |
| `_HomeShellState.build` | app.dart:133 | Page switch incl. `PlayerPage(onAddFiles)`; `PageEntrance(key: page)`; compact → `_CompactShell`; desktop page surface (key `pageSurface`, radius 20), shortcuts, Windows DropTarget (:195) |
| `_CompactShell.build` | app.dart:224 | Below the page (key `phoneNav`): progress pill (key `miniProgress` :249), floating pill `NavigationBar` (:279) with badges, bottom inset padding |
| `_Sidebar.build` | app.dart:320 | Brand, tonal "Add videos" (key `sidebarAdd`), nav, mini % card, tool status dot (`· GPU` only with backend choice :511) |
| `_NavTileState.build` | app.dart:422 | Hover tint, press scale, selected = quiet fill + accent indicator pill (key `navIndicator`) + accent icon, badge (Queue badge accent) |
| `buildTheme(brightness, {touch})` | theme.dart:34 | Tokens → ThemeData: desktop base 14 px ×1.2 (titles 30), touch 16 px ×1.1736 (titles 26); ember accent; tabular figures; component themes |
| `AppTokens.light` / `darkTokens` / `of` | tokens.dart:144, :283 | Semantic colours (body, surface, card, raised, muted, accent/onAccent/accentHover/accentTint/textAccent, text, border, overlay, focusRing = accent, status + muted) |
| `AppTokens.shadow` / `ring` / `tone` | tokens.dart:287, :302, :315 | Soft low/med/high shadows (floating only); dark hairline ring; badge colours per `Tone` (incl. `accent`) |
| `Neutral` / `Ember` / `Radii` / `Space` / `Motion` / `ControlSize` | tokens.dart:28, :54, :71, :88, :101, :133 | Ramps; role radii 6/10/14/20/28/pill; 4 px spacing; 125/260/300/700 ms, press 0.98, hover lift 2 px, poster zoom 1.03, `Motion.of` / `reduced` |
| `Surface` / `SectionLabel` / `SectionCard` / `IconDisc` / `PageHeader` | widgets.dart:37, :76, :102, :142, :169 | Tonal surface, muted group label, titled card, tinted icon tile, page header (headlineLarge title + context + actions, primary last) |
| `PressScale` / `PageEntrance` | widgets.dart:210, :240 | Press feedback (Listener, no arena delay); one page entrance |
| `ToolTab` / `ToolTabs` | widgets.dart:262, :273 | Segmented, scrollable icon+label tabs (fit 6 tools at 330 px and on phone) |
| `Field` / `Choice` / `StatusChip` / `StatusDot` / `Kbd` | widgets.dart:328, :352, :390, :425, :454 | Form label, dropdown, tone badge, dot, shortcut hint |
| `jobStatusChip` / `EmptyState` / `PercentBar` | widgets.dart:481, :492, :539 | Job status badge, empty state (tinted disc + title + one primary + optional quiet secondary), progress bar |
| `isCompact` | widgets.dart:589 | < 720 dp |

## 3. Data Flows
- Add files: `_HomeShellState._addFiles -> _HomeShellState._pickFiles -> AndroidEngine.pickVideos | FilePicker.platform.pickFiles (external) -> AppController.go -> AppController.addPaths`
- Add folder: `_HomeShellState._addFolder -> AndroidEngine.pickFolder | FilePicker.platform.getDirectoryPath (external) -> AppController.go -> AppController.addPaths -> (0 added) showSnackBar`
- Drag & drop (Windows): `DropTarget.onDragDone (external, app.dart:196) -> AppController.go -> AppController.addPaths`
- Shortcut nav (desktop): `CallbackShortcuts (Ctrl+1..5 over _nav) -> AppController.go`
- Phone nav: `NavigationBar.onDestinationSelected -> AppController.go` (floating pill, `bottomNavigationBar` slot so the body ends above it); strip tap → `AppController.go(AppPage.queue)`
- Progress: `JobQueue (notify) -> ListenableBuilder -> _Sidebar.build | _CompactShell.build -> JobQueue.stats -> PercentBar`
- Page render: `_HomeShellState.build -> PageEntrance(key: page) -> LibraryPage | PlayerPage | EditorPage | QueuePage | SettingsPage` (fade + 8 px rise, `Motion.entrance` via `Motion.of`)
- Theming: `ReelsmithApp.build -> buildTheme(light|dark) -> AppTokens (ThemeExtension)`; compact: `MaterialApp.builder -> isCompact -> buildTheme(touch: true)`; widgets: `AppTokens.of(context) -> k.<role> | k.shadow(Elevation)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AppScope.of` / `read` / `players` | Access | `context` |
| `ReelsmithApp.build` | Root | `controller`, `playerFactory`, `ai?` |
| `_HomeShellState._pickFiles` / `_addFiles` / `_addFolder` | Pickers | — |
| `_HomeShellState.build` | Shell | — |
| `_CompactShell.build` | Phone shell | `body` |
| `_Sidebar.build` / `_NavTileState.build` | Desktop sidebar / nav item | `onAddFiles` / `item`, `selected`, `badge`, `badgeAccent` |
| `buildTheme` / `isCompact` | Theme / breakpoint | `brightness`, `touch` / `context` |
| `PageEntrance` / `PressScale` / `ToolTabs` / `EmptyState` | Motion + primitives | `child` / `child` / `tabs` / `icon`, `title`, `message`, `action`, `secondary`, `tone` |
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
- Reduce-motion: durations go through `Motion.of` → zero; `PageEntrance` renders the page directly
- Selection uses `AppTokens.focusRing` (= ember accent ring), never elevation or heavy fills
- One accent primary per page (test/widgets/redesign_test.dart counts filled buttons whose fill is `k.accent`); tonal buttons are secondary
- Phone: the floating nav and the progress pill sit in `bottomNavigationBar`, so page content (e.g. Media's `convertBar`) always ends above them; bottom safe area is added as padding
- Token contrast (≥ 4.5:1 text, ≥ 3:1 accent UI) is asserted for both themes in redesign_test.dart

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Adaptive shell (`_CompactShell`, NavigationBar, progress strip), `_pickFiles` with Android SAF, Windows-only drag-drop, `isCompact`, EmptyState padding; line refs refreshed | _HomeShellState.*, _CompactShell.build, isCompact |
| 2026-11-21 | no-vcs | Astryx Neutral redesign: tokens.dart (AppTokens, Radii, Space, Motion, ControlSize), buildTheme(touch), new primitives (Surface, PageHeader, StatusDot, Kbd), SideNav restyle, Player nav item, Ctrl+1..5 | ReelsmithApp.build, _nav, _Sidebar, _NavTileState, buildTheme, AppTokens.*, widgets.* |
| 2026-12-03 | no-vcs | `AppScope.ai` / `ReelsmithApp(ai:)` (AI services injected like the player factory); Media card play disc visible on hover, keyboard focus and touch (library_page.dart `_MediaCardState`) | AppScope, ReelsmithApp.build |
| 2026-12-03 | no-vcs | 2026 redesign: ember accent (Ember ramp; light #C63F1A / dark #FF7D55), raised/accentTint/textAccent tokens, Tone.accent, radii 14/20, display page titles + tabular figures, PageEntrance, PressScale, ToolTabs, SectionLabel, IconDisc, EmptyState(secondary, tone); tonal sidebar add + accent nav indicator; floating pill phone nav | _HomeShellState.build, _CompactShell.build, _Sidebar.build, _NavTileState.build, buildTheme, AppTokens.*, widgets.* |

