# AI assistant core spec
Source: lib/core/ai/*.dart (barrel `ai.dart`) | Language: Dart | Commit: no-vcs | Generated: 2026-12-03

## 1. Overview
`lib/core/ai` turns a chat message into validated editor actions without the
model ever seeing the video. Each round sends **text only**: the system prompt,
a JSON description of the clip (`AiClipState.describe`, no file name/path), the
trimmed conversation and the tool schemas. The model can only answer with text
or **tool calls**; every call is parsed (`ToolCallParser`), validated
(`AiToolRegistry.validate`) and run locally by `AiToolExecutor` against an
`AiEditorHost` (implemented by the editor, specs/features/assistant.md).
Layers: `providers` (catalog) → `privacy_guard` → `transport` /
`direct_transports` (OpenAI-compatible, Anthropic) or `offline_planner` (a
network-free `ChatTransport`) → `assistant_service` (rounds, limits, review,
fallbacks) → `ai_services` (factory + key handling over `secret_store`).
Bring-your-own-key: keys live only in `SecretStore` (Android Keystore /
Windows Credential Manager through `flutter_secure_storage`), are read per
request and never shown again. Settings (`aiMode`, `aiModels`,
`aiCustomBaseUrl`, `aiLocalOnly`) hold no secrets (specs/core/settings-util.md).
Only the `INTERNET` permission (Android manifest) and `dart:io HttpClient`
use the network, and only for the chosen provider. Depends on: core/models
(EditSpec, options), core/engine (EngineCapabilities), core/settings. No UI imports.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AiMode` / `AiProtocol` | providers.dart:6, :9 | Provider ids and wire protocol (none / OpenAI chat / Anthropic Messages) |
| `AiProviders.forMode` / `all` | providers.dart:136, :134 | Catalog in Settings order: OpenAI, Anthropic, Gemini, OpenRouter, Other, On-device |
| `AiProviders.detect` | providers.dart:139 | Guess provider from a pasted key prefix (`sk-ant-`, `sk-or-`, `AIza`, `sk-`) |
| `AiProviders.allows` | providers.dart:150 | Model id check (non-empty, ≤ 120, no whitespace; OpenRouter free-only via `AiModelInfo.looksFree`, :17) |
| `AiProviders.chatEndpoint` / `isLocalHost` | providers.dart:159, :173 | Normalise a custom base URL; https only, http only to localhost/127.0.0.1/10.0.2.2/::1 |
| `PrivacyGuard.assertTextOnly` | privacy_guard.dart:65 | Reject any payload that is not plain text (throws `PrivacyViolation`) |
| `PrivacyGuard.inspectString` / `isClean` | privacy_guard.dart:101, :134 | Media bytes, local URIs, paths, media file names in a string |
| `NetworkTransport.postJson` | transport.dart:168 | Guard → post → decode → `mapHttpError` (:197) |
| `IoHttpPoster.post` | transport.dart:127 | `dart:io HttpClient`, timeout and cancel force-close |
| `AiException.userMessage` / `setupCodes` / `retryableCodes` | transport.dart:28, :49, :52 | Chat-safe error texts; which codes fall back to on-device |
| `CancelToken` | transport.dart:64 | Cancel with listeners (`onCancel`), `throwIfCancelled` → `AiCancelled` |
| `OpenAiCompatibleTransport.complete` | direct_transports.dart:42 | OpenAI / Gemini / OpenRouter / custom `/chat/completions` (90 s) |
| `AnthropicTransport.complete` | direct_transports.dart:95 | Native Messages API (120 s, `max_tokens` 16000, refusal → `refused`) |
| `AnthropicTransport.convert` / `convertTools` / `toOpenAiMessage` | direct_transports.dart:162, :150, :136 | OpenAI-format history ⇄ typed content blocks |
| `ToolCallParser.parse` | tool_call_parser.dart:22 | `tool_calls` array, or JSON written into the text content |
| `AiClipState.describe` | editor_host.dart:96 | The exact clip JSON the model sees |
| `AiEditorHost` | editor_host.dart:143 | applyEdit, seek, exportVideo/Gif, snapshot, extractAudio |
| `AiToolRegistry.forState` / `openAiTools` | tools.dart:129, :136 | Capability-filtered catalog and function schemas |
| `AiToolRegistry.validate` | tools.dart:218 | Name, params, types, ranges, cross-field rules; nothing runs |
| `AiToolExecutor.run` / `scrub` | tool_executor.dart:16, :37 | Run a valid call (never throws); remove file name / paths from the result |
| `OfflinePlanner.plan` / `complete` | offline_planner.dart:155, :49 | Rule-based text → tool calls, no network |
| `AssistantService.send` | assistant_service.dart:124 | One turn (rounds, limits, fallbacks, review); never throws |
| `AssistantService.cancel` / `acceptReview` / `rejectReview` / `clear` | assistant_service.dart:101, :103, :111, :94 | Stop, keep, restore, reset |
| `AssistantService.buildContext` | assistant_service.dart:121 | System prompt + `CURRENT CLIP (metadata only): {json}` (also the "What the AI sees" text) |
| `AssistantService.sentPayloadLog` / `lastSentPayload` | assistant_service.dart:80, :81 | Last 20 sent payloads, memory only |
| `SecretStore` / `MemorySecretStore` / `SecureSecretStore` | secret_store.dart:10, :24, :52 | Key storage; failure reads as "no key" |
| `AiServices.transportFor` / `createAssistant` | ai_services.dart:38, :75 | Transport for the effective mode; bound assistant reading settings each turn |
| `AiServices.saveKey` / `hasKey` / `removeKey` / `readKey` | ai_services.dart:88, :85, :94, :80 | Key lifecycle (`reelsmith.ai.key.<mode>`) |
| `AiServices.isReady` / `testConnection` / `modelLabel` | ai_services.dart:97, :106, :32 | Setup banner, Settings test, "{model} · {provider}" |

## 3. Data Flows
- Turn: `AssistantService.send -> PrivacyGuard.inspectString(user text) -> acceptReview (implicit) -> loop (round < maxRounds): AiToolRegistry.forState(host.state) -> buildContext -> PrivacyGuard.assertTextOnly(messages) [network only] -> _recordSent -> ChatTransport.complete -> ToolCallParser.parse -> (no calls) assistant entry | (calls) per call: validate -> AiToolExecutor.run -> AiEditorHost.* -> step entry + tool message -> next round` (assistant_service.dart:124–238)
- Transport (OpenAI-compatible): `AiServices.transportFor -> OpenAiCompatibleTransport.complete -> key() -> NetworkTransport.postJson -> PrivacyGuard.assertTextOnly -> IoHttpPoster.post -> mapHttpError | choices[0].message -> ChatReply`
- Transport (Anthropic): `AnthropicTransport.complete -> convert(messages) -> convertTools -> postJson(typedBlocks: true, opaque: thinking blocks) -> toOpenAiMessage -> _remember(raw blocks per turn)`; server-side fallback header only for models in `supportsFallbacks` (:91)
- Validation: `AiToolRegistry.validate -> _coerce (aliases, number suffixes like "2x", "30fps") -> required check -> _crossCheck (clip open, past end, no audio, upscaling, quality "original" with filters)`
- Execution: `AiToolExecutor._run (per tool) -> EditSpec copyWith -> _apply -> _checkEdit (EditSpec.validate) -> AiEditorHost.applyEdit | exportVideo | exportGif | snapshot | extractAudio | seek -> scrub`
- Review: `send (first mutating valid call) -> _reviewBase = host.state.edit -> turn end: _pendingReview = !sameEdit(base, edit) -> acceptReview | rejectReview -> host.applyEdit(base) + info "Changes undone."`
- Fallback: `transport.complete throws AiException -> setupCodes: step "X is not set up yet; using the on-device assistant" (nothing sent, last logged payload removed) | retryableCodes: step "Online models unavailable (code); finishing on the device" -> OfflinePlanner.complete` (:158–172)
- Offline: `OfflinePlanner.complete -> contextFrom(messages, tools) -> plan -> _clause -> tool_calls (ids offline_N)`; after tool results `_summarize` writes the final reply; no plan → `helpText`
- Keys: `AiServices.saveKey -> SecretStore.write(reelsmith.ai.key.<mode>)`; `transportFor -> readKey` at request time; `isReady -> hasKey | custom local host (no key needed)`
- Test: `AiServices.testConnection -> transportFor.complete(no tools, "Reply with OK.") -> AiConnectionResult`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AiServices.createAssistant` | Editor creates one assistant per clip | `host`, `settings()` |
| `AssistantService.send` | Chat turn | `text` |
| `AssistantService.cancel` / `acceptReview` / `rejectReview` / `clear` | UI buttons | — |
| `AiServices.isReady` / `testConnection` / `modelLabel` / `providerFor` / `modelFor` | Banner, Settings, header | `AppSettings` |
| `AiServices.saveKey` / `removeKey` / `hasKey` | Settings key field | `mode`, `key` |
| `AiProviders.detect` / `allows` / `chatEndpoint` | Settings validation | key / model / base URL |
| `AiToolRegistry.validate` | Tests, service | `name`, `args` |
| `AiToolExecutor.run` | Service | `host`, `AiValidCall` |
| `OfflinePlanner.plan` | Tests, fallback | `text`, `PlanContext` |
| `PrivacyGuard.assertTextOnly` / `inspectString` | Service, transports | payload / string |
| External callees | `dart:io HttpClient`, `flutter_secure_storage`, `EditSpec.validate/outputDuration` (specs/core/models.md), `EngineCapabilities` (specs/core/engines.md) | — |

## 5. Edge Cases
- Privacy guard blocks: media keys (`image`, `video`, `audio`, `file`, `frames`, `thumbnail`…), multi-part `content` arrays (except typed text/tool/thinking blocks for Anthropic), media part types, `source` blocks, base64 runs ≥ 100 chars or media base64 signatures, `data:…;base64,`, `file:// content:// blob:` URIs, drive/UNC/Android/Unix paths, and media file extensions in any string, including keys (privacy_guard.dart:65–142). User text that trips it is refused before the turn starts ("Only plain text instructions are sent").
- The guard runs twice for network transports (service, then `postJson`); a violation maps to `privacy_violation` and nothing is sent. Offline planner payloads are never guarded or logged.
- Invalid tool calls (unknown name, unknown/duplicate/ill-typed param, range, past the end, no audio, upscaling, "original" with filters, tool left out by caps) → tool message `invalid call: …` and the model may retry in the next round; `AiClipState.none` → "No clip is open in the editor."
- Limits per turn: 6 rounds (then "I stopped after several steps…"), 12 tool calls (extra ones fail with "too many tool calls in one turn"); history trimmed to 24 messages and never starts inside a tool exchange (:257–269).
- Cancel: `CancelToken` force-closes the HTTP client → `AiCancelled` → info "Stopped."; remaining calls in the batch fail with "cancelled"; unanswered user message is dropped from history.
- Error mapping: 401 invalid key, 402/429 quota, 403/404 model unavailable, 408 timeout, 5xx upstream, `stop_reason: refusal` → `refused`; setup codes (`api_key_missing`, `custom_endpoint_missing`) and retryable codes finish on-device, others show `userMessage`.
- `aiLocalOnly` forces `AiMode.offline` (`aiEffectiveMode`); OpenRouter accepts free models only (`paid_model_not_allowed`); custom http only to local hosts; local custom servers need no key.
- Tool results are scrubbed: the source file name becomes "the current clip", path-like text becomes "done", max 300 chars. `sourceName` is never part of `describe()`.
- Anthropic thinking blocks are kept in memory and returned unchanged; the guard skips only those exact objects (identity), so a forged block still fails.
- Some models write tool calls in text/fenced JSON; the parser accepts them as `inline_N` calls. Malformed arguments → `error` on the parsed call.
- `SecureSecretStore` swallows every storage failure (read → null, write/delete → false); a restored backup that cannot decrypt reads as "no key". `saveKey` refuses empty keys, whitespace inside, and `offline`.
- Unexpected exceptions in a turn → "Something went wrong in the assistant. Your clip is unchanged by this message."; `finally` always resets `running` and computes review state.
- Tools by capability: `deinterlace` needs `caps.deinterlace`; `export_gif` needs GIF; `export_video` / `extract_audio` enums come from caps. `crop_aspect` inverts the ratio for 90°/270° rotation; `set_volume` > 0 unmutes; `set_resolution` equal to source height clears the scale.
- Not exercised automatically: real provider calls and device secure storage (manual rows in docs/harness/EDGE_CASES.md).

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-12-03 | no-vcs | Initial spec: providers, privacy guard, transports, tool catalog/validation/executor, offline planner, assistant service, secret store, AiServices | all |
