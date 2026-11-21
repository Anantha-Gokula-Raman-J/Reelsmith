/// Path helpers for Windows (`\`, drive letters, reserved device names) and
/// POSIX/Android (`/`). We deliberately avoid `package:path` to keep the
/// dependency surface small. The style follows the host OS; tests can force
/// it with [debugWindowsPaths].
library;

import 'dart:io';

const videoExtensions = <String>{
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  'flv',
  'ts',
  'm2ts',
  'mts',
  'wmv',
  'm4v',
  'mpg',
  'mpeg',
  '3gp',
  'ogv',
  'vob',
  'mxf',
  'gif',
};

const _reservedNames = <String>{
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};

/// Test hook: force Windows (`true`) or POSIX (`false`) path semantics.
bool? debugWindowsPaths;

bool get _win => debugWindowsPaths ?? Platform.isWindows;
String get _sep => _win ? '\\' : '/';

String _norm(String p) => _win ? p.replaceAll('/', '\\') : p;

/// `content://` URIs (Android Storage Access Framework) are not file paths.
bool isContentUri(String p) => p.startsWith('content://');

/// File name including extension.
String fileName(String path) {
  final p = _norm(path);
  final trimmed = p.endsWith(_sep) ? p.substring(0, p.length - 1) : p;
  final i = trimmed.lastIndexOf(_sep);
  return i < 0 ? trimmed : trimmed.substring(i + 1);
}

/// File name without the final extension. `archive.tar.gz` -> `archive.tar`,
/// `.hidden` -> `.hidden`.
String baseName(String path) {
  final name = fileName(path);
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return name;
  return name.substring(0, dot);
}

/// Lower-case extension without the dot, or '' when none.
String extensionOf(String path) {
  final name = fileName(path);
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

String dirName(String path) {
  final p = _norm(path);
  final i = p.lastIndexOf(_sep);
  if (i < 0) return '.';
  if (!_win && i == 0) return '/';
  if (_win && i == 2 && p.length > 1 && p[1] == ':') return p.substring(0, 3); // C:\
  return p.substring(0, i);
}

String joinPath(String a, String b) {
  final left = _norm(a);
  final right = _norm(b);
  if (left.isEmpty) return right;
  if (left.endsWith(_sep)) return '$left$right';
  return '$left$_sep$right';
}

bool isVideoPath(String path) => videoExtensions.contains(extensionOf(path));

/// Makes a user/derived string safe as a Windows file name (no directory
/// separators, no reserved characters, no trailing dot/space, no reserved
/// device names, bounded length).
String sanitizeFileName(String input, {int maxLength = 150}) {
  var s = input.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
  while (s.endsWith('.') || s.endsWith(' ')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.isEmpty) s = 'output';
  final stem = s.split('.').first.toUpperCase();
  if (_reservedNames.contains(stem)) s = '_$s';
  if (s.length > maxLength) s = s.substring(0, maxLength).trimRight();
  return s;
}

/// Returns [desired] if nothing exists there, otherwise `name (2).ext`,
/// `name (3).ext`, ... Also avoids any path in [reserved] (outputs already
/// claimed by queued jobs that have not been written yet).
String uniquePath(String desired, {Set<String> reserved = const {}, bool Function(String)? exists}) {
  final check = exists ?? (String p) => File(p).existsSync() || Directory(p).existsSync();
  final lowerReserved = reserved.map((e) => _norm(e).toLowerCase()).toSet();
  bool taken(String p) => check(p) || lowerReserved.contains(_norm(p).toLowerCase());
  if (!taken(desired)) return desired;
  final dir = dirName(desired);
  final stem = baseName(desired);
  final ext = extensionOf(desired);
  for (var i = 2; i < 100000; i++) {
    final candidate = joinPath(dir, ext.isEmpty ? '$stem ($i)' : '$stem ($i).$ext');
    if (!taken(candidate)) return candidate;
  }
  throw StateError('Could not find a free file name for $desired');
}

/// Case-insensitive path equality. NTFS and Android shared storage (FUSE)
/// are both case-insensitive.
bool samePath(String a, String b) {
  String n(String p) => _norm(p).toLowerCase().replaceAll(RegExp(_win ? r'\\+$' : r'/+$'), '');
  return n(a) == n(b);
}

/// Paths longer than MAX_PATH need the `\\?\` prefix for some Win32 APIs.
/// FFmpeg handles long paths itself when the prefix is present. No-op on POSIX.
String longPathSafe(String path) {
  if (!_win) return path;
  final p = _norm(path);
  if (p.length < 248 || p.startsWith(r'\\?\')) return p;
  if (p.startsWith(r'\\')) return r'\\?\UNC\' + p.substring(2);
  return r'\\?\' + p;
}

/// Lists video files in [folder]. Hidden/system names starting with `.` or `~$`
/// are skipped; results are sorted case-insensitively for determinism.
List<String> scanVideoFolder(String folder, {bool recursive = false}) {
  final dir = Directory(folder);
  if (!dir.existsSync()) return const [];
  final out = <String>[];
  try {
    for (final e in dir.listSync(recursive: recursive, followLinks: false)) {
      if (e is! File) continue;
      final name = fileName(e.path);
      if (name.startsWith('.') || name.startsWith(r'~$')) continue;
      if (extensionOf(name) == 'gif') continue; // GIFs are outputs, not sources
      if (isVideoPath(e.path)) out.add(_norm(e.path));
    }
  } on FileSystemException {
    // Access denied on a sub folder: return what we could read.
  }
  out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return out;
}

/// Best-effort file name from a SAF/MediaStore content URI, used before (or
/// when) probing fails: `.../document/primary%3AMovies%2Fclip.mp4` → `clip.mp4`.
/// MediaStore ids such as `video%3A42` give `Video 42`.
String nameFromContentUri(String uri) {
  var last = uri.split('/').last;
  try {
    last = Uri.decodeComponent(last);
  } catch (_) {}
  final afterSlash = last.split('/').last;
  final name = afterSlash.contains(':') ? afterSlash.split(':').last : afterSlash;
  if (name.isEmpty) return 'Video';
  if (RegExp(r'^\d+$').hasMatch(name)) return 'Video $name';
  return name;
}
