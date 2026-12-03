# Library (Media page) spec
Source: lib/features/library/library_page.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
The Media page in two layouts. Desktop: selectable rows (poster, summary,
path, row actions), selection menu, and the right-hand convert panel (≥980 px)
or stacked panel. Phone (`isCompact`): `_CompactLibrary` with selectable
cards (check badge on the poster, overflow menu, long-press → editor), header
actions (add sheet, select all, selection menu) and a bottom convert bar
whose options open in a draggable bottom sheet. Shared helpers:
`outputLocationText`, `convertSummary`, `startConvert`, `showAddSheet`,
`showConvertOptionsSheet`, `mediaSummary`.
Depends on: app (`AppScope`, `AppController`), features/convert-panel, ui widgets.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `LibraryPage.build` | library_page.dart:22 | Compact → `_CompactLibrary`; empty → `_EmptyLibrary` (:60, primary "Add files" key `addFiles`, quiet "Add folder"); ≥ 1040 px grid + 360 px options panel, else stacked |
| `_MediaGrid.build` | library_page.dart:98 | Desktop header (title + selection context; secondary Add / Add folder / More; primary `convertSelected` "Convert N videos" rightmost), select-all row, bento grid (columns from width, extent from `_MediaCard.heightFor`) |
| `_SelectionMenu.build` | library_page.dart:195 | Extract audio, merge fast/re-encode, GIFs, remove/clear |
| `_MediaCardState.build` | library_page.dart:306 | Bento card: 16:9 poster (zoom 1.03 on hover), duration badge, select dot, Play disc (shown on hover, on keyboard focus, after a touch and always on Android/iOS); name, specs, size + Edit / Convert only / Remove; hover lift 2 px; selected = accent ring |
| `_ConvertPanel.build` | library_page.dart:563 | Desktop options (no button — the primary lives in the header) + "Saves to … Change" metadata |
| `mediaSummary` / `mediaSpecs` | library_page.dart:248, :267 | Info line / card specs line |

| `outputLocationText` | library_page.dart:453 | Where outputs go (fixed roots on Android) |
| `convertSummary` | library_page.dart:465 | `Visually lossless · H.265 · MP4` |
| `startConvert` | library_page.dart:471 | Convert + snackbar (phone + row menu) |
| `showAddSheet` | library_page.dart:484 | Phone: Videos / Folder sheet |
| `showConvertOptionsSheet` | library_page.dart:518 | Phone: draggable options sheet (Done in header) |
| `_CompactLibrary.build` | library_page.dart:561 | Phone page |
| `_CompactTile.build` | library_page.dart:679 | Phone card |

## 3. Data Flows
- Select all: `_MediaGrid.build (:119/:123) | _CompactLibrary.build (:619) -> AppController.selectAll`
- Toggle: `_MediaCardState.build (:243/:248) | _CompactTile.build (:694) -> AppController.toggleSelected`
- Play: `_MediaCardState.build (Play button :290) | _CompactTile menu 'play' (:760) -> AppController.openInPlayer` (specs/features/player.md)
- Open editor: `_MediaCardState.build (:292) | _CompactTile.build (long-press :695, menu :757) -> AppController.openInEditor`
- Single convert (desktop): `_MediaCardState.build (:299) -> AppController.convert([item]) -> JobFactory.convert -> JobQueue.addAll`
- Single convert (phone menu): `_CompactTile.build -> startConvert -> AppController.convert`
- Batch convert: `_MediaGrid.build (header primary) | _CompactLibrary.build (convert bar) -> startConvert -> AppController.convert(selectedItems)`
- Options: `_ConvertPanel.build (:396) | showConvertOptionsSheet (:547) -> ConvertOptionsPanel.onChanged -> AppController.updateSettings`
- Add (phone): `_CompactLibrary.build -> showAddSheet -> onAddFiles | onAddFolder (_HomeShellState._addFiles | _addFolder)`
- Remove: `_MediaGrid.build (:132) | _SelectionMenu.build (:196, :201) | _MediaCardState.build (:311) | _CompactTile.build (:761) -> AppController.removeItems`
- Extract audio / merge / GIFs: `_SelectionMenu.build (:175 / :180, :185 / :190) -> AppController.extractAudio | merge | animated`
- Snackbar "View": `-> AppController.go(AppPage.queue)`; desktop "Change": `_ConvertPanel.build (:407) -> AppController.go(AppPage.settings)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `LibraryPage.build` | Layout | `onAddFiles`, `onAddFolder` |
| `_MediaGrid.build` / `_MediaCardState.build` / `_ConvertPanel.build` | Desktop UI | `item` / — |
| `_CompactLibrary.build` / `_CompactTile.build` | Phone UI | `onAddFiles`, `onAddFolder` / `item` |
| `_SelectionMenu.build` | Batch actions | `selected` |
| `startConvert` | Convert + feedback | `context`, `selected` |
| `showAddSheet` / `showConvertOptionsSheet` | Sheets | `context`, callbacks |
| `outputLocationText` / `convertSummary` / `mediaSummary` | Text helpers | `c` / `o` / `info` |

## 5. Edge Cases
- Empty library → EmptyState (phone: "Add videos to start" + Add videos / Add a folder; error message when the engine failed); add buttons disabled until ready
- Unreadable items: error text, unselectable, "Remove unreadable" (desktop); name from content URI when no probe
- No double-tap on rows (it delayed icon clicks); phone uses long-press for the editor
- Convert disabled with no selection or engine not ready; labels "Convert", "Convert 1 video" / "Convert N videos" (desktop) or "Convert N" (phone); snackbar reports jobs that failed at creation
- Phone options sheet: Done button in the header so it is always reachable; content limited by caps
- Merge needs ≥ 2 selected; extract/GIF need ≥ 1
- Fixed output roots shown as Movies/Pictures/Music → Reelsmith

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Phone layout (`_CompactLibrary`, `_CompactTile`, sheets), shared helpers (`startConvert`, `convertSummary`, `outputLocationText`); line refs refreshed | LibraryPage.build, new helpers |
| 2026-11-21 | no-vcs | Play action on desktop tiles and the phone menu; poster widget made public as MediaPoster (reused by the player playlist); selection styled with the focus ring | _MediaTile.build, _CompactTile.build, MediaPoster |
| 2026-12-03 | no-vcs | Redesign: `_MediaList`/`_MediaTile` → `_MediaGrid` + bento `_MediaCard` (hover lift + poster zoom, accent selection ring); "Convert N" primary moved to the page header; `_EmptyLibrary` (one primary + quiet folder action); phone convert bar = raised sticky card (key `convertBar`) above the floating nav; `mediaSpecs` | LibraryPage.build, _EmptyLibrary, _MediaGrid.build, _MediaCardState.build, _ConvertPanel.build, _CompactLibrary.build, _CompactTile.build, MediaPoster |
| 2026-12-03 | no-vcs | Play disc reachable without a mouse: visible on keyboard focus, after the first touch on a card and always on touch platforms (key `cardPlayDisc`) | _MediaCardState.build |
| 2026-12-04 | no-vcs | "Make GIFs of whole videos" queued nothing: a lazy `map(...).length` never called `animated()`; now a list literal; widget coverage (test/widgets/coverage_library_test.dart) | _SelectionMenu |
