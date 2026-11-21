// Rule 10 (CLAUDE.md): only MIT / Apache-2.0 / BSD dependencies.
//
// Reads .dart_tool/package_config.json (created by `flutter pub get`), finds
// each package's LICENSE file and classifies it. Packages inside the Flutter
// SDK checkout (BSD) and this app itself are skipped. Exits 1 if any package
// is not MIT / BSD / Apache-2.0, has no LICENSE file, and is not listed in
// tool/license_exceptions.txt (reviewed exceptions, `name: reason`).
//
//   dart run tool/check_licenses.dart
import 'dart:convert';
import 'dart:io';

const allowed = {'MIT', 'BSD', 'Apache-2.0'};

String classify(String text) {
  final t = text.toLowerCase();
  // Order matters: MPL/LGPL texts mention the GPL.
  if (t.contains('mozilla public license')) return 'MPL-2.0';
  if (t.contains('apache license') && t.contains('version 2.0')) return 'Apache-2.0';
  if (t.contains('permission is hereby granted, free of charge')) return 'MIT';
  if (t.contains('redistribution and use in source and binary forms')) return 'BSD';
  if (t.contains('gnu lesser general public license')) return 'LGPL';
  if (t.contains('gnu general public license')) return 'GPL';
  return 'unknown';
}

String norm(String p) => p.replaceAll(r'\', '/').toLowerCase();

void main() {
  final cfg = File('.dart_tool/package_config.json');
  if (!cfg.existsSync()) {
    stderr.writeln('Run `flutter pub get` first.');
    exit(1);
  }
  final pkgs = (jsonDecode(cfg.readAsStringSync())['packages'] as List).cast<Map<String, dynamic>>();
  Directory dirOf(Map<String, dynamic> p) {
    final root = Uri.parse(p['rootUri'] as String);
    return Directory.fromUri(root.isAbsolute ? root : cfg.parent.uri.resolveUri(root));
  }

  final exFile = File('tool/license_exceptions.txt');
  final exceptions = {
    if (exFile.existsSync())
      for (final l in exFile.readAsLinesSync())
        if (l.trim().isNotEmpty && !l.trimLeft().startsWith('#')) l.split(':').first.trim(),
  };
  // <flutter>/packages/flutter → <flutter>/
  final sdkRoot = norm(dirOf(pkgs.firstWhere((p) => p['name'] == 'flutter')).parent.parent.path);

  final bad = <String>[];
  final excepted = <String>[];
  var ok = 0;
  for (final p in pkgs) {
    final name = p['name'] as String;
    if (name == 'reelsmith') continue;
    final dir = dirOf(p);
    if (norm(dir.path).startsWith(sdkRoot)) {
      ok++;
      continue;
    }
    final lic = [
      'LICENSE',
      'LICENSE.md',
      'LICENSE.txt',
      'COPYING',
    ].map((n) => File('${dir.path}${Platform.pathSeparator}$n')).where((f) => f.existsSync()).firstOrNull;
    final kind = lic == null ? 'missing' : classify(lic.readAsStringSync());
    if (allowed.contains(kind)) {
      ok++;
    } else if (exceptions.contains(name)) {
      excepted.add('$name ($kind)');
    } else {
      bad.add('$name: $kind (${dir.path})');
    }
  }
  if (bad.isNotEmpty) {
    stderr.writeln('Not MIT / BSD / Apache-2.0:');
    for (final b in bad) {
      stderr.writeln('  $b');
    }
    exit(1);
  }
  stdout.writeln('licenses OK: $ok packages are MIT / BSD / Apache-2.0');
  if (excepted.isNotEmpty) stdout.writeln('reviewed exceptions (tool/license_exceptions.txt): ${excepted.join(', ')}');
}
