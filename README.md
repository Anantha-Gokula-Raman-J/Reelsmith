<p align="center"><img src="assets/branding/reelsmith_icon.png" width="96" alt="Reelsmith icon"></p>

# Reelsmith

**Compress, convert, trim and capture video without losing quality — or just tell it what to do.**

[![Latest release](https://img.shields.io/github/v/release/Anantha-Gokula-Raman-J/Reelsmith?label=release&color=C63F1A)](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-2F7D32)](LICENSE)
![Platforms: Windows and Android](https://img.shields.io/badge/platforms-Windows%20%7C%20Android-0B5CAD)
![Flutter 3.47](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white)
[![Line coverage 97.1%](https://img.shields.io/badge/coverage-97.1%25-2F7D32)](docs/coverage/summary.md)
![650+ automated tests](https://img.shields.io/badge/tests-650%2B-2F7D32)

Reelsmith is a free, open-source video toolkit for **Windows** and **Android**. It shrinks videos without visible quality loss, converts between formats, trims and crops with a live preview, makes GIFs, snapshots and audio files, plays your clips, and lets you describe an edit in plain language ("trim the first 10 seconds and make it vertical for Reels") instead of hunting for the right control.

No account. No upload. Your videos never leave your device — on Windows the work is done by FFmpeg, on Android by the phone's own Media3/MediaCodec hardware.

**[⬇ Download Reelsmith 2.2.0 for Windows (x64 ZIP)](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-windows-x64.zip)** · **[Android APK (arm64)](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-android-arm64-v8a.apk)** · [SHA-256](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-SHA256.txt) · [All releases](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases)

![Reelsmith media library with sample clips, the convert panel and one "Convert 5 videos" action](docs/screenshots/desktop-media-light.png)

## See it in action

A quick tour of the main screens — media library, AI chat editing, player, editor, queue and settings — rendered from the app with sample clips:

![Reelsmith tour: media library, AI chat editing, player, editor, queue and AI settings](docs/media/reelsmith-tour.gif)

[Watch the sharper MP4](docs/media/reelsmith-tour.mp4) (17 s, silent).

Describe the edit; Reelsmith turns it into checked editor steps, shows them live in the preview and asks before keeping them:

![AI chat editing: "Trim to the first 15 seconds and make it vertical for Reels", then "Speed up 2x", with Keep the AI changes? Reject / Accept](docs/screenshots/desktop-editor-ai.png)

| On a phone | Choose who answers |
| --- | --- |
| ![AI chat editing on a phone in dark mode](docs/screenshots/phone-editor-ai.png) | ![Settings: AI assistant providers, saved key and model](docs/screenshots/desktop-settings-ai.png) |

## Engineering highlights

- **One Dart core, two native media engines.** The UI and job system talk to a single `MediaEngine` interface. On Windows it drives bundled FFmpeg as child processes (never through a shell, so any file name is safe); on Android a Kotlin engine runs Media3 Transformer, MediaCodec, a custom GIF encoder and an ExoPlayer texture over platform channels.
- **LLM tool calling, done safely.** One provider-neutral transport speaks the OpenAI chat-completions format and Anthropic's native Messages API. The model can only call 17 JSON-schema tools; every call is validated before it runs, every outbound request passes a text-only privacy guard, and a keyword planner keeps the feature working offline. Changes wait for a human Accept / Reject.
- **Your originals are safe by construction.** Output planning guarantees no output ever equals a source or another queued job's file, even with "overwrite" on. GPU encoders are proven with a real test encode and fall back to CPU automatically; cancelling kills the process and removes partial files.
- **Tested like a product.** 97.1% line coverage; 590 unit and widget tests at phone and desktop sizes, 34 end-to-end tests against real FFmpeg, and end-to-end runs of the real app on Windows and on an Android emulator. One command (`tool\harness.ps1`) runs formatting, static analysis, spec integrity, a dependency-licence policy and every suite.
- **Spec-driven.** Each module has a method-level data-flow spec and an edge-case checklist ([specs/](specs/index.md), [docs/harness](docs/harness)); a code audit's twelve findings each landed with a regression test.
- **Accessible, adaptive design system.** One token set drives light and dark themes with contrast checked in tests, from a 412 dp phone to a desktop window, with reduced motion respected.

```mermaid
flowchart LR
  UI["Flutter UI<br/>Media · Player · Editor · AI · Queue"] --> C[AppController]
  UI --> AI["AssistantService<br/>(LLM or on-device planner)"]
  AI -->|"validated tool calls"| ED[Editor state / EditSpec]
  AI -. "text only, privacy guard" .-> LLM[("OpenAI · Claude · Gemini<br/>OpenRouter · compatible")]
  C --> Q["JobQueue<br/>concurrency · cancel · fallback"]
  ED --> C
  Q --> E{{MediaEngine}}
  E --> W["Windows: FFmpeg + libmpv"]
  E --> A["Android: Kotlin · Media3 · ExoPlayer"]
```

| Layer | Technology |
| --- | --- |
| App | Flutter 3.47 / Dart 3.13, adaptive layouts, Astryx-based design tokens |
| Windows | FFmpeg (NVENC / Quick Sync / AMF + CPU), media_kit (libmpv), window_manager |
| Android | Kotlin, AndroidX Media3 (Transformer, ExoPlayer), MediaCodec, foreground service |
| AI | OpenAI-compatible + Anthropic Messages APIs, tool calling, flutter_secure_storage (Keystore / Credential Manager) |
| Quality | flutter_test, integration_test (Windows + Android), Dart-only coverage report, PowerShell harness |

## Why use it?

Phone videos are huge, every app wants a different format, and "simple" edits usually mean a heavy editor or an upload to someone else's server. Reelsmith keeps the common jobs one step away:

- **Make videos smaller** for sharing or storage without visible quality loss, one file or a whole folder at a time.
- **Get the right format** for a TV, an editor, a website or a chat app (MP4, MKV, MOV, WebM, AVI; H.264, H.265, AV1, VP9).
- **Cut and reshape** a clip: trim, crop to 9:16 or square, rotate, speed up, mute.
- **Pull things out** of a video: a GIF, a full-resolution still, a frame sequence, the audio.
- **Do it by asking** in the AI tab when you don't know where a setting lives.

It is a local toolkit — not a cloud service, a social app or a timeline-based video editor.

## A simple workflow

1. **Add videos.** Drag files or folders onto the window (Windows), use **Add videos**, or *Share to Reelsmith* from your gallery (Android).
2. **Compress or convert.** Pick a quality (the default, *Visually lossless*, is a good start) and press **Convert**. Jobs run in the **Queue** with progress, speed and time left.
3. **Edit one clip.** Open it in the **Editor**: drag the trim handles, crop, rotate, change speed — or type what you want in the **AI** tab and press **Accept**.
4. **Export.** Export the edit as a video, a GIF, a snapshot or audio. Outputs never overwrite your originals.

**Play** anything in the library in the built-in **Player**, or open a video *with* Reelsmith from Explorer or another Android app.

## Features

- **Compress and convert:** single files or batches (folders, sub-folders, drag and drop). Quality presets *Original (stream copy)* · *Visually lossless* (default) · High · Balanced · Smallest · Custom CRF · Target file size. "Keep original if not smaller" never leaves you with a bigger file.
- **Windows codecs:** H.264, H.265/HEVC, AV1, VP9 in MP4, MKV, MOV, WebM, AVI; GPU encoders (NVENC, Quick Sync, AMF) detected with a real test encode and an automatic CPU retry; subtitles, metadata, chapters and 10-bit.
- **Android codecs:** H.264/H.265 (and AV1 where the phone has an encoder) in MP4 using the phone's hardware; outputs land in Movies/Pictures/Music → Reelsmith and appear in the gallery.
- **AI chat editing:** plain-language edits with review before you keep them, bring-your-own-key providers or a fully offline on-device mode (see [AI chat editing](#ai-chat-editing)).
- **Editor:** live preview (libmpv on Windows, ExoPlayer on Android), filmstrip timeline with in/out handles, frame stepping, frame-accurate or lossless keyframe trims, draggable crop with aspect presets, rotate/flip, resize, frame rate, speed 0.25–4×, volume/mute, deinterlace (Windows).
- **Player:** playlist with autoplay, seek bar, ±10 s, speed 0.25–2×, loop, fit/fill, fullscreen (immersive on Android), keyboard shortcuts and double-tap seeking; "Open with Reelsmith" plays a file straight away.
- **Create:** high-quality GIFs (global palette + dithering; animated WebP on Windows), full-resolution PNG/JPEG/WebP snapshots, frame sequences, audio extraction (MP3/AAC/WAV/FLAC/Opus on Windows, AAC/M4A on Android), merging (fast copy or re-encode, silent clips handled).
- **Queue:** per-job progress with speed and ETA, overall progress, 1–3 parallel jobs, pause, cancel (partial files cleaned up), retry, logs; Windows taskbar progress, Android notification and background processing.
- **Design:** built on the [Astryx](https://github.com/meta/astryx) (MIT) Neutral design system with one warm ember accent (contrast-checked in light and dark), one primary action per page, a bento media grid, a floating transport bar in the editor, a floating pill navigation on phones, reduced motion respected.

## AI chat editing

Open a clip in the **Editor** and use the **AI** tab (it opens first). Try:

*"trim from 0:05 to 0:20"* · *"make it vertical for Reels"* · *"speed up 2x"* · *"slow motion"* · *"rotate right"* · *"mute it and export as MP4"* · *"720p, 30 fps"* · *"make a GIF"* · *"snapshot at 0:12"* · *"extract audio as MP3"*

- **Review before you keep it.** Edits show up immediately — trim handles move, the crop box appears, the preview rotates — and a bar asks **Keep the AI changes?** **Reject** puts the edit back exactly as it was; **Accept** keeps it. Exports go to the normal queue.
- **Checked steps only.** The model can only call a fixed set of 17 editor tools (trim, clear trim, speed, rotate, flip, crop, resolution, frame rate, volume, mute, deinterlace, reset, seek, export video/GIF/snapshot/audio). Every call is validated before it runs; an invalid call fails safely and nothing happens. It cannot run commands or touch your files.
- **Bring your own key.** In **Settings → AI assistant** choose **OpenAI**, **Anthropic (Claude)**, **Google Gemini**, **OpenRouter** (free models) or any **OpenAI-compatible** service (Groq, Mistral, DeepSeek, a local Ollama…), paste your key, pick a model and press **Test connection**. Requests are billed to your own account. There is no Reelsmith server.
- **On-device only** (the default): no key, no network. A built-in planner understands the common requests above and runs the same validated tools. It also takes over when a key is missing or the network fails.
- **What the AI sees.** The AI tab shows the exact context and the exact last request, with a Copy button.

## Screenshots

These images are rendered from the app's widget tests with **sample clips and names** (generated gradient posters). Window frames depend on your system.

### Media, Player and Editor

| | Light | Dark |
| --- | --- | --- |
| Media | ![Media library, light](docs/screenshots/desktop-media-light.png) | ![Media library, dark](docs/screenshots/desktop-media-dark.png) |
| Player | ![Player, light](docs/screenshots/desktop-player-light.png) | ![Player, dark](docs/screenshots/desktop-player-dark.png) |
| Editor | ![Editor, light](docs/screenshots/desktop-editor-light.png) | ![Editor, dark](docs/screenshots/desktop-editor-dark.png) |

### Queue and Settings

| Queue | Settings |
| --- | --- |
| ![Queue with progress, speed and ETA](docs/screenshots/desktop-queue-light.png) | ![Settings in dark mode](docs/screenshots/desktop-settings-dark.png) |

### On Android

| Media | Player | Editor |
| --- | --- | --- |
| ![Phone media list](docs/screenshots/phone-media-light.png) | ![Phone player](docs/screenshots/phone-player-light.png) | ![Phone editor](docs/screenshots/phone-editor-light.png) |
| ![Phone media list, dark](docs/screenshots/phone-media-dark.png) | ![Phone player, dark](docs/screenshots/phone-player-dark.png) | ![Phone editor, dark](docs/screenshots/phone-editor-dark.png) |

## Download and run

### Windows

1. **[Download the ZIP](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-windows-x64.zip)** (Windows 10/11 x64). Optionally compare its hash with [Reelsmith-2.2.0-SHA256.txt](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-SHA256.txt).
2. Extract **the entire folder** to a location you will keep.
3. Run **reelsmith.exe**. Keep the DLLs, `ffmpeg.exe`, `ffprobe.exe` and the `data` folder beside it.

### Android (7.0 or newer)

| Phone | File |
| --- | --- |
| Most phones | [Reelsmith-2.2.0-android-arm64-v8a.apk](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-android-arm64-v8a.apk) |
| Older 32-bit phones | [Reelsmith-2.2.0-android-armeabi-v7a.apk](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-android-armeabi-v7a.apk) |
| Not sure / emulators | [universal](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-android-universal.apk) (all CPUs) or [x86_64](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/download/v2.2.0/Reelsmith-2.2.0-android-x86_64.apk) |

Open the APK on the phone and allow installing from that source.

The Windows build is unsigned and the APKs are signed with a development key, so SmartScreen or Play Protect may ask for confirmation. Flutter, Visual Studio and Android Studio are **not needed to use a release**.

## Privacy and your data

Reelsmith works on your files locally. It never uploads videos, frames or audio, and it has no account, analytics or telemetry.

- **Outputs** never overwrite a source file. On Windows they go next to the original (or a folder you choose); on Android to Movies/Pictures/Music → Reelsmith.
- **Settings** are stored at:

~~~text
%LOCALAPPDATA%\Reelsmith\settings.json        (Windows)
app storage, removed with the app                (Android)
~~~

- **AI assistant:** the only network use in the app, and only if you pick an online provider. It sends *text about the clip* (duration, size, frame rate, codecs, whether it has audio, your current edits) and your messages — never the video, file names or paths; a privacy guard blocks any payload that isn't plain text. Keys are stored in the **Android Keystore** / **Windows Credential Manager**, are never shown again after saving, and are not part of the settings file. AI providers are external services under their own terms.

## Build from source

### Prerequisites

- Git and **Flutter** on PATH (Dart **3.10 or newer**, matching `pubspec.yaml`). The current code is built with **Flutter 3.47.7**.
- **Windows:** Visual Studio 2022 with **Desktop development with C++**, plus `ffmpeg.exe` and `ffprobe.exe` in `assets/ffmpeg/`. They are not in git (they exceed GitHub's file size limit): download a Windows build such as the *full* build from [gyan.dev](https://www.gyan.dev/ffmpeg/builds/) and copy `bin/ffmpeg.exe` and `bin/ffprobe.exe` into `assets/ffmpeg/`.
- **Android:** Android SDK 36 and a device or emulator on Android 7.0+ (minSdk 24).

Follow Flutter's [Windows](https://docs.flutter.dev/platform-integration/windows/setup) and [Android](https://docs.flutter.dev/platform-integration/android/setup) setup guides, then check:

~~~powershell
flutter doctor -v
flutter devices
~~~

### Clone, test and build

~~~powershell
git clone https://github.com/Anantha-Gokula-Raman-J/Reelsmith.git
cd Reelsmith
flutter pub get
flutter analyze
flutter test --exclude-tags e2e
flutter build windows --release      # build\windows\x64\runner\Release\reelsmith.exe
flutter build apk --release --split-per-abi
~~~

The first Windows build downloads libmpv (media_kit); the first Android build downloads Media3 from Google Maven. Dependencies need internet during setup; the app itself works offline (except the optional online AI providers).

## Development checks

Before changing code, read [CLAUDE.md](CLAUDE.md) (rules of the road) and the [spec index](specs/index.md); [docs/harness](docs/harness) holds the architecture, behaviour specs, edge-case checklist and testing guide.

~~~powershell
powershell -ExecutionPolicy Bypass -File tool\harness.ps1             # format, analyze, specs, licenses, unit/widget, FFmpeg e2e, Windows app e2e
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Quick      # skip the FFmpeg and Windows app e2e
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Android    # plus on-device Android e2e (emulator or phone connected)
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Coverage   # plus the line coverage report
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Build      # plus release builds
~~~

| Suite | Where | What it proves |
| --- | --- | --- |
| Unit + widget (590 tests) | `test/core`, `test/widgets` | Commands, jobs, models, AI tools/guard/planner/transports, every page at desktop and phone width, light and dark |
| FFmpeg e2e (34 tests) | `test/e2e` | Real `ffmpeg.exe` conversions, GIF, snapshots, audio, merge, cancel, GPU→CPU fallback |
| Windows app e2e | `integration_test/windows_flow_test.dart` | The real app: FFmpeg engine, libmpv playback, AI chat edit → export |
| Android e2e | `integration_test/android_engine_test.dart`, `app_flow_test.dart` | Media3 engine on a device, the phone UI, ExoPlayer, AI chat edit → export |

## Code coverage

Line coverage of `lib/` is **97.1%** (6,772 of 6,971 lines), from the unit, widget and real-FFmpeg suites together. Files no test loads still count, with estimated code lines, so the total isn't flattered.

| Area | Coverage |
| --- | ---: |
| `lib/core` — engines, FFmpeg commands, jobs, models, settings | 99.2–100% |
| `lib/core/ai` — tools, privacy guard, planner, transports, assistant | 99.9% |
| `lib/platform/android` — Media3 engine and ExoPlayer channels | 100% |
| `lib/app` — controller, shell, theme | 99.7% |
| `lib/features` — media, player, editor, assistant, queue, settings | 94.6–100% |
| `lib/ui` — tokens and primitives | 97.8% |

Not covered on purpose: `lib/main.dart` (platform bootstrap, exercised by the e2e apps) and the media_kit player binding (needs libmpv; tests use a fake player). Kotlin code is covered by the Android e2e suites, not by the line report.

Generate the report yourself — it needs only the Dart SDK (no lcov/genhtml):

~~~powershell
powershell -ExecutionPolicy Bypass -File tool\coverage.ps1                 # unit + widget + FFmpeg e2e
powershell -ExecutionPolicy Bypass -File tool\coverage.ps1 -Quick -Min 90  # host tests only; fail below 90 %
powershell -ExecutionPolicy Bypass -File tool\coverage.ps1 -Open           # open the HTML report when done
~~~

It writes `coverage/html/index.html` (sortable per-folder and per-file table, source pages with hit and missed lines) and `coverage/summary.md`. The latest summary is committed at [docs/coverage/summary.md](docs/coverage/summary.md).

### Regenerate screenshots and the app icon

~~~powershell
flutter test tool/screenshots/screenshots_test.dart   # docs/screenshots (needs the local Windows fonts)
dart run tool/generate_icon.dart                      # Windows .ico, Android mipmaps, in-app PNG
~~~

Review screenshots before committing them. Use sample clips and names only — never personal videos or paths.

## Project structure

~~~text
lib/
  main.dart             Bootstrap per platform (Windows: window, MediaKit, taskbar; Android: Media3 engine)
  app/                  AppController (state hub, playlist), theme from tokens, adaptive shell
  core/engine/          MediaEngine, capabilities, FfmpegEngine, AndroidTaskBuilder
  core/ffmpeg/          FFmpeg command builder, progress parser, runner, toolchain, thumbnails
  core/jobs/            Jobs, queue (concurrency, cancel, fallback), output planning
  core/ai/              AI providers, privacy guard, tools + validation, offline planner, assistant
  core/models/          MediaInfo, options, EditSpec
  platform/android/     Android engine and ExoPlayer channels
  features/             Media, Player, Editor, AI assistant, Queue, Settings (desktop + phone layouts)
  ui/                   Design tokens and primitives
android/app/src/main/kotlin/   Media3 Transformer jobs, GIF encoder, ExoPlayer texture, foreground service
test/                   core, widgets (desktop + phone), e2e (real FFmpeg), coverage tool
integration_test/       Android engine + app flow, Windows app flow
specs/                  Module specs (entry points, data flows, edge cases)
docs/harness/           Architecture, behaviour specs, edge cases, testing guide
tool/                   Harness, Android e2e, coverage, license check, icon, screenshots
~~~

## Keyboard shortcuts (Windows)

| Where | Keys |
| --- | --- |
| Anywhere | Ctrl+O add files · Ctrl+Shift+O add folder · Ctrl+1…5 pages (Media, Player, Editor, Queue, Settings) |
| Player | Space/K play · ←/→ 5 s · J/L 10 s · ↑/↓ volume · M mute · F fullscreen · Esc · N/P next/previous |
| Editor | Space/K play · ←/→ frame · Shift+←/→ 1 s · J/L ±5 s · I/O set in/out · S snapshot · Home/End |

## Contributing

Bug reports, documentation improvements and focused pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

Use sample clips in issues and screenshots. Do not upload personal videos, API keys or file paths that reveal your user name.

## Current scope and limitations

- Windows x64 and Android 7.0+ only; no web, macOS, Linux or iOS app.
- Android outputs are MP4 (plus GIF, images and AAC/M4A audio); the other containers and codecs are Windows-only.
- The on-device assistant understands common requests only; anything else needs an online provider and your own key.
- Release signing, real-provider AI calls, secure key storage on real devices and older Android 7 hardware need manual release checks.

## License

Reelsmith source code is available under the [MIT License](LICENSE). Third-party components keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Dart dependencies are MIT (media_kit, file_picker, desktop_drop, window_manager) or BSD-3-Clause (`flutter_secure_storage`, the Flutter SDK); Android uses AndroidX Media3 and Core (Apache-2.0). FFmpeg is bundled with the Windows package only, as a separate program under its own GPL license; libmpv is downloaded by media_kit for Windows builds. `dart run tool/check_licenses.dart` (a harness step) enforces this; the one reviewed exception is `dbus` (MPL-2.0, Linux-only, never built into the Windows or Android apps). **Settings → About → Licenses** lists every package.

## Author

Designed, built and maintained by **[Anantha Gokula Raman J](https://github.com/Anantha-Gokula-Raman-J)**: product design, the Flutter UI, the FFmpeg and Kotlin Media3 engines, the AI tool-calling layer, and the test and coverage tooling.
