// Turns coverage/lcov.info into an HTML report and a Markdown summary without
// genhtml/lcov (Perl) — only the Dart SDK.
//
//   flutter test --coverage --exclude-tags e2e
//   flutter test --coverage --coverage-path coverage/e2e.info --tags e2e   (optional, merged)
//   dart run tool/coverage_report.dart [--lcov file]... [--out coverage] [--min 80]
//
// Writes coverage/html/index.html (folders + files, sortable by coverage),
// coverage/html/<file>.html (source with hit/missed lines) and coverage/summary.md.
// Files under lib/ that no test loaded are listed as "not loaded" (0 %).
// With --min N the exit code is 1 when total line coverage is below N %.
import 'dart:convert';
import 'dart:io';

class FileCoverage {
  FileCoverage(this.path);
  final String path;
  final Map<int, int> hits = {}; // line → hit count
  bool loaded = true;

  int get found => hits.length;
  int get hit => hits.values.where((h) => h > 0).length;
  double get pct => found == 0 ? (loaded ? 100 : 0) : hit * 100 / found;
  String get folder {
    final i = path.lastIndexOf('/');
    return i < 0 ? '.' : path.substring(0, i);
  }
}

/// Parses lcov tracefile text. Paths are normalised to forward slashes and made
/// relative to [root] when they start with it.
Map<String, FileCoverage> parseLcov(String text, {String root = ''}) {
  final files = <String, FileCoverage>{};
  FileCoverage? cur;
  final normRoot = root.replaceAll('\\', '/');
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('SF:')) {
      var p = line.substring(3).replaceAll('\\', '/');
      if (normRoot.isNotEmpty && p.toLowerCase().startsWith('${normRoot.toLowerCase()}/')) p = p.substring(normRoot.length + 1);
      cur = files.putIfAbsent(p, () => FileCoverage(p));
    } else if (line.startsWith('DA:') && cur != null) {
      final parts = line.substring(3).split(',');
      if (parts.length < 2) continue;
      final ln = int.tryParse(parts[0]);
      final h = int.tryParse(parts[1]);
      if (ln == null || h == null) continue;
      // Several test runs (merged tracefiles) report the same line: sum the hits.
      cur.hits[ln] = (cur.hits[ln] ?? 0) + h;
    } else if (line == 'end_of_record') {
      cur = null;
    }
  }
  return files;
}

/// Line numbers that probably hold executable code (for files no test loaded, so
/// they weigh on the total instead of counting as zero lines). Skips blanks,
/// comments, directives, annotations, declarations' opening lines and lone closers.
List<int> estimateCodeLines(List<String> source) {
  final result = <int>[];
  var inBlock = false;
  final skip = RegExp(r'^(import|export|part|library)\b|^@\w+$|^[}\])]+[;,)]*$|^(abstract |sealed |final |base )*(class|enum|mixin|extension)\b');
  for (var i = 0; i < source.length; i++) {
    final s = source[i].trim();
    if (inBlock) {
      if (s.contains('*/')) inBlock = false;
      continue;
    }
    if (s.startsWith('/*')) {
      inBlock = !s.contains('*/');
      continue;
    }
    if (s.isEmpty || s.startsWith('//') || skip.hasMatch(s)) continue;
    result.add(i + 1);
  }
  return result;
}

/// Adds lib/ files no test loaded, so they count as 0 % (with estimated code
/// lines) instead of vanishing from the total.
void addUnloaded(Map<String, FileCoverage> files, Directory lib, String root) {
  if (!lib.existsSync()) return;
  final normRoot = root.replaceAll('\\', '/');
  for (final f in lib.listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart') || f.path.endsWith('.g.dart')) continue;
    var p = f.absolute.path.replaceAll('\\', '/');
    if (p.toLowerCase().startsWith('${normRoot.toLowerCase()}/')) p = p.substring(normRoot.length + 1);
    if (files.containsKey(p)) continue;
    final cov = FileCoverage(p)..loaded = false;
    for (final ln in estimateCodeLines(f.readAsLinesSync())) {
      cov.hits[ln] = 0;
    }
    files[p] = cov;
  }
}

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s);

String _bar(double pct) {
  final tone = pct >= 90
      ? 'hi'
      : pct >= 70
      ? 'mid'
      : 'lo';
  return '<div class="bar"><span class="$tone" style="width:${pct.toStringAsFixed(1)}%"></span></div>';
}

String _pageName(String path) => '${path.replaceAll('/', '__')}.html';

const _css = '''
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--line:#e7e5e4;--hi:#15803d;--mid:#b45309;--lo:#b91c1c;--hit:#dcfce7;--miss:#fee2e2}
@media (prefers-color-scheme:dark){:root{--bg:#1c1917;--fg:#f5f5f4;--muted:#a8a29e;--line:#3f3a36;--hit:#14532d66;--miss:#7f1d1d66}}
body{margin:0;font:14px/1.5 "Segoe UI",Roboto,system-ui,sans-serif;background:var(--bg);color:var(--fg)}
main{max-width:1100px;margin:0 auto;padding:32px 24px}
h1{font-size:28px;letter-spacing:-.5px;margin:0 0 4px}
.sub{color:var(--muted);margin:0 0 24px}
.total{display:flex;gap:32px;align-items:baseline;margin-bottom:24px}
.total b{font-size:40px;font-variant-numeric:tabular-nums}
table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
th,td{text-align:left;padding:6px 10px;border-bottom:1px solid var(--line)}
th{color:var(--muted);font-weight:500;cursor:pointer;user-select:none}
td.n{text-align:right;width:90px}
tr.folder td{font-weight:600;background:color-mix(in srgb,var(--line) 40%,transparent)}
.bar{width:140px;height:8px;border-radius:99px;background:var(--line);overflow:hidden}
.bar span{display:block;height:100%}
.hi{background:var(--hi)}.mid{background:var(--mid)}.lo{background:var(--lo)}
a{color:inherit}
pre{margin:0;font:12.5px/1.55 "Cascadia Mono",Consolas,monospace}
.src td{padding:0 10px;border:0;white-space:pre}
.src td.ln{color:var(--muted);text-align:right;width:1%;user-select:none}
.src td.hc{color:var(--muted);text-align:right;width:1%}
tr.h{background:var(--hit)} tr.m{background:var(--miss)}
.nl{color:var(--muted)}
''';

const _sortJs = '''
<script>
document.querySelectorAll('th[data-k]').forEach(th=>th.onclick=()=>{
  const t=th.closest('table'),k=+th.dataset.k,rows=[...t.querySelectorAll('tbody tr.file')];
  const dir=th.dataset.d=th.dataset.d==='1'?'-1':'1';
  rows.sort((a,b)=>{const x=a.children[k].dataset.v??a.children[k].textContent,y=b.children[k].dataset.v??b.children[k].textContent;
    const nx=parseFloat(x),ny=parseFloat(y);return (isNaN(nx)?x.localeCompare(y):nx-ny)*dir});
  const body=t.querySelector('tbody');body.innerHTML='';rows.forEach(r=>body.appendChild(r));
});
</script>''';

String indexHtml(List<FileCoverage> files, {required String title, required String generated}) {
  final found = files.fold<int>(0, (a, f) => a + f.found);
  final hit = files.fold<int>(0, (a, f) => a + f.hit);
  final total = found == 0 ? 0.0 : hit * 100 / found;
  final folders = <String, List<FileCoverage>>{};
  for (final f in files) {
    folders.putIfAbsent(f.folder, () => []).add(f);
  }
  final b = StringBuffer()
    ..writeln('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">')
    ..writeln('<title>${_esc(title)}</title><style>$_css</style></head><body><main>')
    ..writeln('<h1>${_esc(title)}</h1><p class="sub">Generated $generated · ${files.length} files</p>')
    ..writeln('<div class="total"><div><b>${total.toStringAsFixed(1)}%</b> lines</div><div>$hit of $found lines hit</div>${_bar(total)}</div>')
    ..writeln(
      '<table><thead><tr><th data-k="0">File</th><th data-k="1" class="n">Lines</th><th data-k="2" class="n">Hit</th><th data-k="3" class="n">%</th><th></th></tr></thead><tbody>',
    );
  for (final folder in folders.keys.toList()..sort()) {
    final fs = folders[folder]!..sort((a, b) => a.path.compareTo(b.path));
    final ff = fs.fold<int>(0, (a, f) => a + f.found);
    final fh = fs.fold<int>(0, (a, f) => a + f.hit);
    final fp = ff == 0 ? 0.0 : fh * 100 / ff;
    b.writeln(
      '<tr class="folder"><td>${_esc(folder)}/</td><td class="n">$ff</td><td class="n">$fh</td><td class="n">${fp.toStringAsFixed(1)}</td><td>${_bar(fp)}</td></tr>',
    );
    for (final f in fs) {
      final name = f.path.substring(f.path.lastIndexOf('/') + 1);
      final link = f.loaded
          ? '<a href="${_pageName(f.path)}">${_esc(name)}</a>'
          : '${_esc(name)} <span class="nl">(not loaded by any test; code lines estimated)</span>';
      b.writeln(
        '<tr class="file"><td data-v="${_esc(f.path)}">&nbsp;&nbsp;$link</td><td class="n">${f.found}</td><td class="n">${f.hit}</td>'
        '<td class="n" data-v="${f.pct.toStringAsFixed(3)}">${f.pct.toStringAsFixed(1)}</td><td>${_bar(f.pct)}</td></tr>',
      );
    }
  }
  b.writeln('</tbody></table></main>$_sortJs</body></html>');
  return b.toString();
}

String fileHtml(FileCoverage f, List<String> source) {
  final b = StringBuffer()
    ..writeln('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>${_esc(f.path)}</title><style>$_css</style></head><body><main>')
    ..writeln('<p class="sub"><a href="index.html">← All files</a></p><h1>${_esc(f.path)}</h1>')
    ..writeln('<p class="sub">${f.hit} of ${f.found} lines hit · ${f.pct.toStringAsFixed(1)}%</p>')
    ..writeln('<table class="src"><tbody>');
  for (var i = 0; i < source.length; i++) {
    final ln = i + 1;
    final h = f.hits[ln];
    final cls = h == null
        ? ''
        : h > 0
        ? ' class="h"'
        : ' class="m"';
    b.writeln('<tr$cls><td class="ln">$ln</td><td class="hc">${h ?? ''}</td><td><pre>${_esc(source[i])}</pre></td></tr>');
  }
  b.writeln('</tbody></table></main></body></html>');
  return b.toString();
}

String summaryMd(List<FileCoverage> files, {required String generated, int worst = 15}) {
  final found = files.fold<int>(0, (a, f) => a + f.found);
  final hit = files.fold<int>(0, (a, f) => a + f.hit);
  final total = found == 0 ? 0.0 : hit * 100 / found;
  final folders = <String, List<FileCoverage>>{};
  for (final f in files) {
    folders.putIfAbsent(f.folder, () => []).add(f);
  }
  final b = StringBuffer()
    ..writeln('# Coverage summary')
    ..writeln()
    ..writeln('Generated $generated. **${total.toStringAsFixed(1)}%** of lines ($hit / $found) in ${files.length} files.')
    ..writeln()
    ..writeln('| Folder | Lines | Hit | % |')
    ..writeln('|---|---:|---:|---:|');
  for (final folder in folders.keys.toList()..sort()) {
    final fs = folders[folder]!;
    final ff = fs.fold<int>(0, (a, f) => a + f.found);
    final fh = fs.fold<int>(0, (a, f) => a + f.hit);
    b.writeln('| $folder | $ff | $fh | ${(ff == 0 ? 0 : fh * 100 / ff).toStringAsFixed(1)} |');
  }
  final low = [...files.where((f) => f.found > 0 || !f.loaded)]..sort((a, b) => a.pct.compareTo(b.pct));
  b
    ..writeln()
    ..writeln('## Lowest files')
    ..writeln()
    ..writeln('| File | Lines | % |')
    ..writeln('|---|---:|---:|');
  for (final f in low.take(worst)) {
    b.writeln('| ${f.path}${f.loaded ? '' : ' (not loaded, estimated)'} | ${f.found} | ${f.pct.toStringAsFixed(1)} |');
  }
  return b.toString();
}

Future<int> run(List<String> args) async {
  String opt(String name, String def) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : def;
  }

  // Every `--lcov <file>` is merged (hits summed). Default: coverage/lcov.info plus
  // coverage/e2e.info when the e2e suite wrote one (no lcov/Perl needed to merge).
  final lcovPaths = <String>[
    for (var i = 0; i < args.length - 1; i++)
      if (args[i] == '--lcov') args[i + 1],
  ];
  if (lcovPaths.isEmpty) {
    lcovPaths.add('coverage/lcov.info');
    if (File('coverage/e2e.info').existsSync()) lcovPaths.add('coverage/e2e.info');
  }
  final out = Directory(opt('--out', 'coverage'));
  final min = double.tryParse(opt('--min', ''));
  final missing = lcovPaths.where((p) => !File(p).existsSync()).toList();
  if (missing.isNotEmpty) {
    stderr.writeln('No ${missing.join(', ')} — run `flutter test --coverage` first.');
    return 2;
  }
  final root = Directory.current.absolute.path.replaceAll('\\', '/');
  final map = parseLcov(lcovPaths.map((p) => File(p).readAsStringSync()).join('\n'), root: root);
  map.removeWhere((p, _) => !p.startsWith('lib/') || p.endsWith('.g.dart'));
  addUnloaded(map, Directory('lib'), root);
  final files = map.values.toList()..sort((a, b) => a.path.compareTo(b.path));
  final generated = DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

  final html = Directory('${out.path}/html')..createSync(recursive: true);
  File('${html.path}/index.html').writeAsStringSync(indexHtml(files, title: 'Reelsmith coverage', generated: generated));
  for (final f in files.where((f) => f.loaded)) {
    final src = File(f.path);
    final lines = src.existsSync() ? src.readAsLinesSync() : <String>[];
    File('${html.path}/${_pageName(f.path)}').writeAsStringSync(fileHtml(f, lines));
  }
  final summary = summaryMd(files, generated: generated);
  File('${out.path}/summary.md').writeAsStringSync(summary);

  final found = files.fold<int>(0, (a, f) => a + f.found);
  final hit = files.fold<int>(0, (a, f) => a + f.hit);
  final total = found == 0 ? 0.0 : hit * 100 / found;
  stdout.writeln('Line coverage: ${total.toStringAsFixed(1)}% ($hit / $found) in ${files.length} files');
  stdout.writeln('Report: ${html.path}/index.html · Summary: ${out.path}/summary.md');
  if (min != null && total < min) {
    stderr.writeln('Below the minimum of ${min.toStringAsFixed(1)}%.');
    return 1;
  }
  return 0;
}

Future<void> main(List<String> args) async => exitCode = await run(args);
