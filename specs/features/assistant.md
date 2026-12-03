# Assistant (AI chat editing) spec
Source: lib/features/assistant/{assistant_panel,ai_context_view}.dart, lib/features/editor/editor_page.dart (AiEditorHost), lib/features/settings/ai_settings_section.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-12-03

## 1. Overview
The editor's first tool tab **AI** (sparkle icon) hosts `AssistantPanel`: a chat
that turns plain-language requests into validated editor actions. The panel only
renders and forwards text; the turn logic, tool validation, transports, privacy
guard and the on-device planner live in `lib/core/ai` ([core/ai.md](../core/ai.md)).
`EditorViewState` implements `AiEditorHost` — it exposes a text-only
`AiClipState` (probed MediaInfo + current EditSpec/trim/crop/playhead/caps) and
applies validated calls: `applyEdit` moves the trim handles, toggles the crop
overlay (and its aspect chip) and updates rotation/flip/speed/volume…;
exports call the same `AppController` methods as the tabs with the current
edit and return a short step text ("Added to the queue: MP4, visually lossless").
One `AssistantService` per open clip (created in `initState` from
`AppScope.ai(context).createAssistant`, disposed with the view; a running turn
is cancelled first). Layout: header "Assistant" + status dot + model label
("{model} · {provider}" / "On-device only") + **What the AI sees**; setup banner
when the chosen service is not ready ("Add key" → Settings AI section); start
screen "What should change?" with suggestion chips; message list (user bubble
accent, assistant bubble raised, compact ✓/✕ step cards, error bubble, info
line) auto-scrolling to the newest; review bar "Keep the AI changes?" + edit
summary + Reject / Accept (only while `hasPendingReview`); pill composer
"Describe an edit…" (Semantics "Message"; Enter / IME Send sends; Send ↔ Stop;
input disabled while running). The composer is the tool's primary — no pinned
footer action. Phone: header in one row; the trim row is hidden on the AI tab and,
while the keyboard is open, transport + timeline hide and the preview shrinks so
the conversation and composer stay above the keyboard.
"What the AI sees": dialog (desktop) / full-screen dialog (phone) with the exact
context text (`buildContext`, clip JSON pretty-printed), the exact last request
(`lastSentPayload`, pretty-printed, or a note that nothing was sent), Copy, and the
privacy line. Settings → **AI assistant** (`AiSettingsSection`) manages provider,
keys, model, base URL, local-only and the connection test.
Depends on: app (AppScope.ai, AppController), core/ai, editor, design tokens.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AssistantPanel` / `_AssistantPanelState.build` | assistant_panel.dart:16, :103 | Header, banner, start screen / list, review bar, composer; < 240 px tall → scrolls as a whole |
| `_AssistantPanelState._send` | assistant_panel.dart:94 | Chip or composer → `AssistantService.send` (ignored while running) |
| `_AssistantPanelState._checkReady` | assistant_panel.dart:84 | `AiServices.isReady(settings)` per settings object → banner + status dot |
| `_AssistantPanelState._onService` | assistant_panel.dart:69 | Rebuild + auto-scroll to the newest entry |
| `_EntryView.build` | assistant_panel.dart:439 | Bubble / step card / error / info per `AiEntryKind` (keys `aiUserBubble`, `aiAssistantBubble`, `aiStepOk`, `aiStepFail`, `aiErrorBubble`, `aiInfo`) |
| `assistantSuggestions` | assistant_panel.dart:11 | Start-screen chips (all understood by the on-device planner) |
| `showAiContext` / `AiContextView.build` | ai_context_view.dart:13, :53 | "What the AI sees" (keys `aiContextText`, `aiLastRequest`, `aiCopyContext`) |
| `prettyJson` / `prettyContext` | ai_context_view.dart:31, :40 | Pretty-print the payload / the clip JSON after the context marker |
| `EditorViewState.state` | editor_page.dart:206 | `AiClipState` (frame size = crop space `srcW×srcH`, `exportEdit`, playhead, caps, local-only `sourceName`) |
| `EditorViewState.applyEdit` | editor_page.dart:227 | Trim → start/end, crop → overlay + aspect chip, rest → `edit` |
| `EditorViewState.exportVideo` / `exportGif` / `extractAudio` / `snapshot` / `seek` | editor_page.dart:271, :279, :287, :353, :298 | Queue jobs via AppController with the current edit; a job that fails at once → thrown message (failed step) |
| `EditorViewState.toolTabs` | editor_page.dart:90 | Tab controller (AI first); the phone layout reacts to the active tool |
| `AiSettingsSection` | ai_settings_section.dart:11 | Settings → AI assistant (see specs/features/settings.md) |
| `AppController.openAiSettings` / `takeAiSettingsReveal` | app_controller.dart:152, :158 | "Add key" → Settings scrolled to the AI section |

## 3. Data Flows
- Send: `ActionChip | composer onSubmitted | aiSend -> _AssistantPanelState._send -> AssistantService.send -> (per round) AiToolRegistry.validate -> AiToolExecutor.run -> EditorViewState.applyEdit | seek | exportVideo | exportGif | snapshot | extractAudio`
- Edit visible: `EditorViewState.applyEdit -> setState -> TrimTimeline(start,end) + CropOverlay + _buildPreview (rotation/flip) + _adjustTab`
- Export: `EditorViewState.exportVideo -> EngineCapabilities.sanitize -> AppController.convert(options:) -> JobQueue`; `exportGif -> AppController.animated(gif:)`; `extractAudio -> AppController.extractAudio(format:)`; `snapshot(at) -> AppController.snapshot`
- Review: `AssistantService (turn end, hasPendingReview) -> review bar -> acceptReview | rejectReview -> EditorViewState.applyEdit(base)`
- Stop: `aiStop -> AssistantService.cancel -> CancelToken -> HttpPoster (force close) -> info "Stopped."`
- Setup: `_checkReady -> AiServices.isReady -> banner -> aiAddKey -> AppController.openAiSettings -> AiSettingsSection.initState (takeAiSettingsReveal) -> Scrollable.ensureVisible`
- Transparency: `aiWhatSees -> showAiContext -> AssistantService.buildContext + lastSentPayload -> prettyContext / prettyJson -> Clipboard (Copy)`
- Dispose: `EditorViewState.dispose -> AssistantService.cancel (if running) -> dispose after the turn unwinds`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AssistantPanel` | AI tool body | `service`, `editSummary` |
| `_AssistantPanelState._send` | Send a request | `text?` |
| `showAiContext` | Transparency view | `context`, `service` |
| `EditorViewState.applyEdit` / `seek` | Host edits | `EditSpec` / `Duration` |
| `EditorViewState.exportVideo` / `exportGif` / `snapshot` / `extractAudio` | Host exports | `container, quality` / `fps?, width?` / `at?` / `format` |
| `AppController.openAiSettings` | Add key | — |
| External callees | `AiServices.createAssistant` / `isReady` / `modelLabel` / `providerFor` ([core/ai.md](../core/ai.md)), `AssistantService.*` | — |

## 5. Edge Cases
- The composer is a text field: editor shortcuts (Space, I, O, S, J/K/L…) are ignored while it (or any field) has focus — `_onKey` checks for an `EditableText` ancestor of the primary focus (the old `widget is EditableText` check never matched)
- `send` is ignored while running; input disabled; Stop shows instead of Send
- Review bar only when `hasPendingReview && !running`; a new send accepts implicitly; Reject restores trim/crop/edit and adds "Changes undone."
- Export via AI with invalid edits → failed step with the first `validationErrors` message; a job failing at once (e.g. stream copy with filters) → failed step with the queue message
- Leaving the editor mid-turn cancels it; host calls after dispose are no-ops / fail with "The editor was closed."
- Nothing in context or payload contains the file name or path (host `sourceName` is local only; tool results are scrubbed) — asserted in assistant_test.dart
- Setup banner hidden for on-device mode; status dot neutral (on-device), success (ready), warning (missing key/base URL)
- Phone: keyboard inset is read from `View.of(context)` because the Scaffold strips it from the body's MediaQuery; panel scrolls as a whole when < 240 px (tab transitions)
- Chips use phrases the on-device planner understands, so they work with no AI service

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-12-03 | no-vcs | Initial spec: AI tab (AssistantPanel), What the AI sees, editor as AiEditorHost, Settings AI section, openAiSettings | all |
