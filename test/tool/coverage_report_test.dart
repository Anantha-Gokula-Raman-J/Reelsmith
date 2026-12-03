import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/coverage_report.dart';

void main() {
  const lcov = '''
SF:C:\\work\\app\\lib\\core\\a.dart
DA:1,3
DA:2,0
DA:4,1
LF:3
LH:2
end_of_record
SF:C:\\work\\app\\lib\\ui\\b.dart
DA:10,0
end_of_record
SF:C:\\work\\app\\lib\\core\\a.dart
DA:2,5
end_of_record
''';

  test('parses records, normalises paths and merges repeated files', () {
    final files = parseLcov(lcov, root: 'C:\\work\\app');
    expect(files.keys, containsAll(['lib/core/a.dart', 'lib/ui/b.dart']));
    final a = files['lib/core/a.dart']!;
    expect(a.found, 3);
    expect(a.hit, 3, reason: 'line 2 was hit by the second record');
    expect(a.pct, 100);
    expect(a.folder, 'lib/core');
    final b = files['lib/ui/b.dart']!;
    expect(b.hit, 0);
    expect(b.pct, 0);
  });

  test('ignores malformed lines and DA outside a record', () {
    final files = parseLcov('DA:1,1\nSF:x.dart\nDA:bad\nDA:2\nDA:3,1\nend_of_record\n');
    expect(files['x.dart']!.found, 1);
  });

  test('unloaded lib files count as 0 % and are marked', () {
    final tmp = Directory.systemTemp.createTempSync('cov_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final lib = Directory('${tmp.path}/lib/core')..createSync(recursive: true);
    File('${lib.path}/a.dart').writeAsStringSync('void a() {}');
    File('${lib.path}/gen.g.dart').writeAsStringSync('');
    File('${lib.path}/notes.txt').writeAsStringSync('');
    final files = parseLcov('SF:${tmp.path}/lib/core/a.dart\nDA:1,1\nend_of_record\n', root: tmp.path);
    File('${lib.path}/b.dart').writeAsStringSync('void b() {}');
    addUnloaded(files, Directory('${tmp.path}/lib'), tmp.path);
    expect(files.keys.toSet(), {'lib/core/a.dart', 'lib/core/b.dart'});
    expect(files['lib/core/b.dart']!.loaded, isFalse);
    expect(files['lib/core/b.dart']!.pct, 0);
    expect(files['lib/core/a.dart']!.loaded, isTrue);
  });

  test('estimates code lines of unloaded files (skips comments, directives, closers)', () {
    final lines = estimateCodeLines([
      "import 'dart:io';", // 1
      '', // 2
      '/// Doc', // 3
      'class A {', // 4
      '  @override', // 5
      '  int f() {', // 6
      '    return 1;', // 7
      '  }', // 8
      '  /* block', // 9
      '     still */', // 10
      '  // note', // 11
      '}', // 12
      'final x = 2;', // 13
    ]);
    expect(lines, [6, 7, 13]);
  });

  test('html index and file pages escape source and show totals', () {
    final f = FileCoverage('lib/x.dart')
      ..hits[1] = 2
      ..hits[2] = 0;
    final index = indexHtml([f], title: 'T', generated: 'now');
    expect(index, contains('50.0%'));
    expect(index, contains('lib/'));
    expect(index, contains('lib__x.dart.html'));
    final page = fileHtml(f, ['final a = <int>[];', 'print(a);', '// no code']);
    expect(page, contains('&lt;int&gt;'));
    expect(page, contains('class="h"'));
    expect(page, contains('class="m"'));
  });

  test('summary lists folders and the lowest files', () {
    final a = FileCoverage('lib/a/x.dart')..hits.addAll({1: 1, 2: 1});
    final b = FileCoverage('lib/b/y.dart')..hits.addAll({1: 0, 2: 1});
    final c = FileCoverage('lib/b/z.dart')..loaded = false;
    final md = summaryMd([a, b, c], generated: 'now');
    expect(md, contains('**75.0%**'));
    expect(md, contains('| lib/a | 2 | 2 | 100.0 |'));
    expect(md, contains('lib/b/z.dart (not loaded, estimated)'));
    expect(md.indexOf('z.dart'), lessThan(md.indexOf('y.dart')), reason: 'lowest first');
  });

  test('run fails cleanly without a tracefile and honours --min', () async {
    final tmp = Directory.systemTemp.createTempSync('cov_run_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(await run(['--lcov', '${tmp.path}/missing.info']), 2);
    final info = File('${tmp.path}/lcov.info')..writeAsStringSync('SF:lib/main.dart\nDA:1,0\nDA:2,1\nend_of_record\n');
    final out = '${tmp.path}/out';
    final code = await run(['--lcov', info.path, '--out', out, '--min', '100']);
    expect(code, 1);
    expect(File('$out/html/index.html').existsSync(), isTrue);
    expect(File('$out/summary.md').readAsStringSync(), contains('Coverage summary'));
  });

  test('several --lcov files are merged (host + e2e tracefiles)', () async {
    final tmp = Directory.systemTemp.createTempSync('cov_merge_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final host = File('${tmp.path}/lcov.info')..writeAsStringSync('SF:lib/main.dart\nDA:1,0\nDA:2,1\nend_of_record\n');
    final e2e = File('${tmp.path}/e2e.info')..writeAsStringSync('SF:lib/main.dart\nDA:1,4\nend_of_record\n');
    final out = '${tmp.path}/out';
    expect(await run(['--lcov', host.path, '--lcov', e2e.path, '--out', out]), 0);
    expect(File('$out/html/lib__main.dart.html').readAsStringSync(), contains('2 of 2 lines hit'));
    expect(await run(['--lcov', host.path, '--lcov', '${tmp.path}/nope.info', '--out', out]), 2);
  });
}
