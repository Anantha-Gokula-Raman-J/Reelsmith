# Reelsmith

<img src="assets/branding/reelsmith_icon.png" width="96" align="right" alt="Reelsmith icon">

**Compress, convert, trim & capture without losing quality.** A video toolkit
for **Windows** and **Android**, built with Flutter — FFmpeg on Windows,
Android's own Media3/MediaCodec on phones.

## Features

**Compress & convert**
- Single file or batch (multi-select, whole folders, optional sub-folders;
  drag & drop on Windows, "Share to Reelsmith" on Android)
- Quality presets: *Original (stream copy)* bit-identical · *Visually lossless* (default) ·
  High · Balanced · Smallest · Custom · Target file size (MB)
- Windows: H.264, H.265/HEVC, AV1, VP9 in MP4, MKV, MOV, WebM, AVI; GPU encoders
  (NVENC, Quick Sync, AMF) detected with a real test encode and automatic CPU retry;
  subtitles (MKV), metadata & chapters, 10-bit
- Android: H.264/H.265 (and AV1 where the phone has an encoder) in MP4, using the
  phone's hardware encoders
- "Keep original if not smaller": never ends up with a bigger file

**Player**
- Built-in video player for your media list: playlist with autoplay, seek bar,
  ±10 s, speed 0.25–2×, loop, volume/mute, fit/fill, fullscreen (immersive on
  Android), keyboard shortcuts and double-tap seeking
- "Open with Reelsmith" plays a video straight away (Android intent, Windows command line)

**Editor**
- Live preview (libmpv on Windows, ExoPlayer on Android), filmstrip timeline with
  draggable in/out handles, frame stepping, keyboard shortcuts on desktop
- Trim (frame-accurate re-encode, or lossless keyframe cut), draggable crop with
  aspect presets, rotate/flip, resize, frame rate, speed 0.25–4×, volume/mute,
  deinterlace (Windows)

**Create**
- High-quality GIF (global palette + dithering; animated WebP on Windows)
- Snapshots: full-resolution PNG/JPEG/WebP of the exact frame, frame sequences
- Extract audio (Windows: MP3/AAC/WAV/FLAC/Opus/original; Android: AAC/M4A),
  merge videos (fast or re-encode, silent clips handled)

**Queue**
- Per-job % with speed and ETA, duration-weighted overall %, 1–3 parallel jobs,
  pause, cancel (cleans up partial files), retry, logs
- Windows taskbar progress; Android progress notification + background processing

**Design** — UI built on the open-source [Astryx](https://github.com/meta/astryx) (MIT)
Neutral design system: monochrome accent, quiet layered surfaces, role-based radii, light
and dark themes. Screenshots: `docs/screenshots/`.

**Phone-first layout on Android** — bottom navigation, selectable media cards,
convert options in a bottom sheet, a stacked editor and share actions. Outputs go
to Movies/Pictures/Music → Reelsmith and appear in the gallery.

## Download
Get the latest build from [Releases](https://github.com/Anantha-Gokula-Raman-J/Reelsmith/releases/latest).

| Platform | File | How to run |
|---|---|---|
| Windows 10/11 x64 | `Reelsmith-<version>-windows-x64.zip` | Extract the whole folder and run `reelsmith.exe`. Keep the DLLs, `ffmpeg.exe`, `ffprobe.exe` and the `data` folder beside it. |
| Android 7.0+, most phones | `…-android-arm64-v8a.apk` | Open the APK on the phone and allow installing from that source. |
| Older 32-bit phones | `…-android-armeabi-v7a.apk` | Same as above. |
| Not sure / emulators | `…-android-universal.apk` (all CPUs) or `…-x86_64.apk` | Same as above. |

Builds are unsigned (Windows) and signed with a development key (Android), so
Windows SmartScreen and Play Protect may ask for confirmation. Verify downloads
against the `SHA256` file in the release.

![Reelsmith player and media list](docs/screenshots/desktop-player-dark.png)

## Keyboard shortcuts (Windows)
| Where | Keys |
|---|---|
| Anywhere | Ctrl+O add files · Ctrl+Shift+O add folder · Ctrl+1…5 pages (Media, Player, Editor, Queue, Settings) |
| Player | Space/K play · ←/→ 5 s · J/L 10 s · ↑/↓ volume · M mute · F fullscreen · Esc · N/P next/previous |
| Editor | Space/K play · ←/→ frame · Shift+←/→ 1 s · J/L ±5 s · I/O set in/out · S snapshot · Home/End |

## Build & run
Requirements: Flutter (stable, Dart ≥ 3.10). Windows: Visual Studio 2022 with
*Desktop development with C++*, plus `assets/ffmpeg/ffmpeg.exe` and `ffprobe.exe`.
The FFmpeg binaries are not in git (they exceed GitHub's file size limit):
download a Windows build such as the *full* build from
https://www.gyan.dev/ffmpeg/builds/ and copy `bin/ffmpeg.exe` and `bin/ffprobe.exe`
into `assets/ffmpeg/`. The Windows build installs them next to `reelsmith.exe`.
Android: Android SDK 36, a device/emulator on Android 7.0+ (minSdk 24; Android 7–10 ask for storage access to save outputs).

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release      # -> build\windows\x64\runner\Release\reelsmith.exe
flutter run -d <android-device>
flutter build apk --release          # -> build\app\outputs\flutter-apk\app-release.apk
```

The first Windows build downloads libmpv (media_kit); the first Android build
downloads Media3 from Google Maven. `android/gradle.properties` disables Kotlin
incremental compilation because the project and the Pub cache are on different
drives on the development machine.

## Verify (harness)
```powershell
powershell -ExecutionPolicy Bypass -File tool\harness.ps1            # host + FFmpeg
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Android   # + on-device tests (emulator running)
```
See [CLAUDE.md](CLAUDE.md), [specs/](specs/index.md) and [docs/harness](docs/harness)
for architecture, method-level specs, the edge-case checklist and the testing guide.

## License
Reelsmith is released under the [MIT License](LICENSE). Contributions are welcome,
see [CONTRIBUTING.md](CONTRIBUTING.md).

Third-party components keep their own licenses, see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Dart dependencies are MIT (media_kit, file_picker, desktop_drop, window_manager,
image) plus the Flutter SDK (BSD). Android uses AndroidX Media3 and Core
(Apache-2.0). FFmpeg is bundled on Windows only, as a separate executable under
its own (GPL) license; libmpv is downloaded by media_kit for Windows builds.
"Licenses" in Settings → About lists the packages.
`dart run tool/check_licenses.dart` (a harness step) enforces this; the one reviewed
exception is `dbus` (MPL-2.0, Linux-only transitive dependency, never built into the
Windows or Android apps), see `tool/license_exceptions.txt`.
