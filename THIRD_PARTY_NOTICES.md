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

Dependency licenses are checked by `dart run tool/check_licenses.dart`.
"Licenses" in Settings → About lists every Flutter package with its license text.

## Design

The UI's design tokens follow the Neutral theme of Astryx
(https://github.com/meta/astryx), MIT License, Copyright (c) Meta Platforms, Inc.
and affiliates. Only token values and design rules were adapted; no Astryx code or
fonts are included.
