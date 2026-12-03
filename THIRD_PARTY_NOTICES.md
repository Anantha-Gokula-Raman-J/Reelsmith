# Third-party notices

Reelsmith's own source code is MIT-licensed (see `LICENSE`). Release packages
also include or use the following third-party components under their own
licenses.

## FFmpeg (Windows package only)

The Windows ZIP ships `ffmpeg.exe` and `ffprobe.exe` next to `reelsmith.exe`.
Reelsmith runs them as separate programs; it does not link to FFmpeg.

- Build: `2023-07-13-git-9a2335444b-full_build` from https://www.gyan.dev/ffmpeg/builds/
- Configured with `--enable-gpl --enable-version3`, so these binaries are
  licensed under the **GNU General Public License, version 3** (GPL-3.0).
  The license text is in `licenses/FFmpeg-GPL-3.0.txt` inside the Windows ZIP.
- Corresponding source: FFmpeg commit `9a2335444b` at
  https://github.com/FFmpeg/FFmpeg/commit/9a2335444b, plus the build scripts
  and library sources listed at https://www.gyan.dev/ffmpeg/builds/. On
  request, the project owner will provide the corresponding source for the
  shipped binaries (open an issue in this repository).
- FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project.

The Android app does not include FFmpeg; it uses the phone's own codecs through
AndroidX Media3.

## Flutter packages and Android libraries

| Component | License | Use |
|---|---|---|
| Flutter SDK, `flutter_lints`, `integration_test` | BSD-3-Clause | Framework |
| `media_kit`, `media_kit_video`, `media_kit_libs_windows_video` | MIT | Windows playback |
| libmpv (`libmpv-2.dll`, downloaded by `media_kit_libs_windows_video`) | See https://github.com/mpv-player/mpv (LGPL-2.1+/GPL depending on build) | Windows playback engine |
| `file_picker`, `desktop_drop`, `window_manager` | MIT | File dialogs, drag & drop, window |
| AndroidX Media3 (transformer, effect, exoplayer, common), AndroidX Core | Apache-2.0 | Android conversion and playback |
| `dbus` (transitive, Linux only, never built into Windows/Android apps) | MPL-2.0 | — |
| `flutter_secure_storage` 10.3.4 and its platform packages (`_platform_interface`, `_windows` 4.1.0; `_darwin`, `_linux`, `_web` are resolved but not built into the Windows/Android apps) | BSD-3-Clause | Stores AI API keys in Android Keystore / Windows Credential Manager |
| `path_provider` (+ `_android`, `_windows`, `_platform_interface`, and the unused `_foundation`, `_linux`), `xdg_directories` | BSD-3-Clause (Flutter Authors) | Pulled in by `flutter_secure_storage` |
| `jni`, `jni_flutter`, `jni_util`, `hooks`, `code_assets`, `record_use`, `package_config`, `pub_semver`, `logging`, `objective_c` | BSD-3-Clause (Dart project authors) | Transitive: Dart native-assets/JNI plumbing used by the plugins above |
| `yaml` | MIT (Dart project authors) | Transitive build-time dependency |

Dependency licenses are checked by `dart run tool/check_licenses.dart`.
"Licenses" in Settings → About lists every Flutter package with its license text.

## Design

The UI's design tokens follow the Neutral theme of Astryx
(https://github.com/meta/astryx), MIT License, Copyright (c) Meta Platforms, Inc.
and affiliates. Only token values and design rules were adapted; no Astryx code or
fonts are included.

## AI providers (external services)

The optional AI chat editing assistant can talk to a service the user chooses
and configures with their own API key: OpenAI, Anthropic, Google Gemini,
OpenRouter, any OpenAI-compatible server (for example Groq, Mistral, DeepSeek
or a local Ollama), or no service at all (on-device mode, the default). These
are independent third-party services under their own terms and privacy
policies; Reelsmith ships no keys, bundles no models, and is not affiliated
with them. Only text about the clip is sent, never the video or file names
(see the README, "AI chat editing"). API keys are stored in the OS secure
store (Android Keystore / Windows Credential Manager).
