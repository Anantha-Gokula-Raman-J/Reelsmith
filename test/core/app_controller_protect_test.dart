import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/core/util/path_utils.dart';

import '../support/fakes.dart';

/// Audit 02 #1 (rule 3): "Same folder" + "Overwrite existing" must never plan
/// an output on top of another source file.
void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController c;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_protect_');
    exec = FakeExecutor()..hold = true; // keep jobs unfinished while planning
    c = AppController(
      queue: JobQueue(exec, notifyInterval: Duration.zero),
      store: SettingsStore(joinPath(tmp.path, 'settings.json')),
      prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 20)),
    );
    c.updateSettings(
      c.settings.copyWith(
        output: const OutputSettings(location: OutputLocation.sameFolder, overwrite: OverwritePolicy.overwrite),
        convert: const ConvertOptions(container: OutputContainer.mp4),
        concurrency: 1,
      ),
    );
  });

  tearDown(() {
    exec
      ..hold = false
      ..releaseAll();
    c.queue.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String src(String name) {
    final f = File(joinPath(tmp.path, name))..writeAsBytesSync([1, 2, 3, 4]);
    return f.path;
  }

  test('batch convert of a.mkv + a.mp4 never targets either source', () async {
    final mkv = src('a.mkv'), mp4 = src('a.mp4');
    await c.addPaths([mkv, mp4]);
    expect(c.items.every((i) => i.usable), isTrue);

    final jobs = c.convert(c.items);
    expect(jobs, hasLength(2));
    final sources = [mkv, mp4];
    for (final j in jobs) {
      for (final s in sources) {
        expect(samePath(j.outputPath, s), isFalse, reason: '${j.title} → ${j.outputPath} would overwrite $s');
      }
    }
    // Outputs are distinct too.
    expect(samePath(jobs[0].outputPath, jobs[1].outputPath), isFalse);
    // Sources untouched.
    expect(File(mp4).lengthSync(), 4);
  });

  test('converting one item alone still protects the other library source', () async {
    final mkv = src('a.mkv'), mp4 = src('a.mp4');
    await c.addPaths([mkv, mp4]);
    final onlyMkv = c.items.where((i) => i.path == mkv).toList();
    final j = c.convert(onlyMkv).single;
    expect(samePath(j.outputPath, mp4), isFalse);
    expect(fileName(j.outputPath), 'a (compressed).mp4');
  });

  test('an unfinished job input stays protected after it leaves the library', () async {
    final mkv = src('a.mkv'), mp4 = src('a.mp4');
    await c.addPaths([mp4]);
    final first = c.convert(c.items).single; // reads a.mp4, held running
    expect(first.inputPaths.single, mp4);
    c.removeItems(c.items.toList());
    expect(c.items, isEmpty);
    await c.addPaths([mkv]);
    final j = c.convert(c.items).single;
    expect(samePath(j.outputPath, mp4), isFalse, reason: 'a.mp4 is still being read by an unfinished job');
  });

  test('GIF/snapshot/audio outputs respect the same protection', () async {
    final mkv = src('clip.mkv');
    src('clip.gif'); // a GIF in the library is a source as well
    final gifSrc = joinPath(tmp.path, 'clip.gif');
    await c.addPaths([mkv]);
    // Library items are probed as videos; add the gif path directly as an item.
    c.items.add(LibraryItem(gifSrc)..info = MediaInfo.parse(gifSrc, Fixtures.mp4H264()));
    final mkvItem = c.items.firstWhere((i) => i.path == mkv);
    final gif = c.animated(mkvItem);
    expect(samePath(gif.outputPath, gifSrc), isFalse);
  });
}
