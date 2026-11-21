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
| `LibraryPage.build` | library_page.dart:21 | Compact → `_CompactLibrary` (:23); wide row / stacked |
| `_MediaList.build` | library_page.dart:58 | Desktop list, header counts, select-all |
| `_SelectionMenu.build` | library_page.dart:158 | Extract audio, merge fast/re-encode, GIFs, remove/clear |
| `_MediaTile.build` | library_page.dart:234 | Desktop row actions |
| `_ConvertPanel.build` | library_page.dart:368 | Desktop options + "Convert N videos" |
| `mediaSummary` | library_page.dart:211 | Info line |
| `outputLocationText` | library_page.dart:453 | Where outputs go (fixed roots on Android) |
| `convertSummary` | library_page.dart:465 | `Visually lossless · H.265 · MP4` |
| `startConvert` | library_page.dart:471 | Convert + snackbar (phone + row menu) |
| `showAddSheet` | library_page.dart:484 | Phone: Videos / Folder sheet |
| `showConvertOptionsSheet` | library_page.dart:518 | Phone: draggable options sheet (Done in header) |
| `_CompactLibrary.build` | library_page.dart:561 | Phone page |
| `_CompactTile.build` | library_page.dart:679 | Phone card |

## 3. Data Flows
- Select all: `_MediaList.build (:119/:123) | _CompactLibrary.build (:619) -> AppController.selectAll`
- Toggle: `_MediaTile.build (:243/:248) | _CompactTile.build (:694) -> AppController.toggleSelected`
- Play: `_MediaTile.build (Play button :290) | _CompactTile menu 'play' (:760) -> AppController.openInPlayer` (specs/features/player.md)
- Open editor: `_MediaTile.build (:292) | _CompactTile.build (long-press :695, menu :757) -> AppController.openInEditor`
- Single convert (desktop): `_MediaTile.build (:299) -> AppController.convert([item]) -> JobFactory.convert -> JobQueue.addAll`
- Single convert (phone menu): `_CompactTile.build -> startConvert -> AppController.convert`
- Batch convert: `_ConvertPanel.build (:431) | _CompactLibrary.build (convert bar) -> startConvert -> AppController.convert(selectedItems)`
- Options: `_ConvertPanel.build (:396) | showConvertOptionsSheet (:547) -> ConvertOptionsPanel.onChanged -> AppController.updateSettings`
- Add (phone): `_CompactLibrary.build -> showAddSheet -> onAddFiles | onAddFolder (_HomeShellState._addFiles | _addFolder)`
- Remove: `_MediaList.build (:132) | _SelectionMenu.build (:196, :201) | _MediaTile.build (:311) | _CompactTile.build (:761) -> AppController.removeItems`
- Extract audio / merge / GIFs: `_SelectionMenu.build (:175 / :180, :185 / :190) -> AppController.extractAudio | merge | animated`
- Snackbar "View": `-> AppController.go(AppPage.queue)`; desktop "Change": `_ConvertPanel.build (:407) -> AppController.go(AppPage.settings)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `LibraryPage.build` | Layout | `onAddFiles`, `onAddFolder` |
| `_MediaList.build` / `_MediaTile.build` / `_ConvertPanel.build` | Desktop UI | `item` / — |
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
