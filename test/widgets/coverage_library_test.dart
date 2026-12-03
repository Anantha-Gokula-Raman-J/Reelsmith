import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/core/jobs/job.dart';
import 'package:reelsmith/core/models/options.dart';
import 'package:reelsmith/features/library/library_page.dart';

import '../support/fakes.dart';
import 'support/coverage_harness.dart';

/// Media page: narrow desktop layout, probing/unreadable states, the "More
/// actions" menu (audio, merge, GIFs, remove, clear), output location text,
/// and the phone list (add sheet, long press, per-item menu).
void main() {
  late Harness h;
  late FakeFilePicker picker;

  setUp(() {
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });
  tearDown(() => h.dispose());

  String probeFor(String p) => p.contains('voice') ? Fixtures.audioOnly : Fixtures.mp4H264(duration: 60);

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
  }

  group('desktop', () {
    setUp(() => h = Harness(probeJson: probeFor));

    testWidgets('narrow window stacks the grid above the convert panel', (tester) async {
      await h.pump(tester, size: const Size(1000, 920));
      await h.addFiles(tester, ['a.mp4']);
      final grid = tester.getRect(find.text('a.mp4'));
      final panel = tester.getRect(find.text('Quality').first);
      expect(panel.top, greaterThan(grid.bottom), reason: 'panel below the grid');
    });

    testWidgets('probing state, unreadable files and Remove unreadable', (tester) async {
      await h.pump(tester);
      h.probeGate = Completer<void>();
      unawaited(h.controller.addPaths([h.touch('slow.mp4'), h.touch('broken.mp4')]));
      await tester.pump();
      expect(find.text('Reading media info…'), findsNWidgets(2));
      h.probeGate!.complete();
      await settleProbes(tester, h.controller);
      expect(find.text('Reading media info…'), findsNothing);
      expect(find.textContaining('Invalid data'), findsOneWidget);
      await tester.tap(find.text('Remove unreadable'));
      await tester.pump();
      expect(h.controller.items.map((i) => i.name), ['slow.mp4']);
    });

    testWidgets('card actions: remove one, hover in and out, poster image', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4', 'b.mp4']);
      final poster = File('${h.tmp.path}\\poster.jpg')..writeAsBytesSync([0]);
      h.controller.items.first.poster = poster.path;
      h.controller.selectAll(true); // notify
      await tester.pump();
      expect(find.byType(Image), findsWidgets);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('b.mp4')));
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Remove from list').last);
      await tester.pump();
      expect(h.controller.items.map((i) => i.name), ['a.mp4']);
    });

    testWidgets('More actions: extract audio, merges, GIFs — each queues jobs and offers View', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4', 'b.mp4']);
      Future<void> run(String entry, String snack) async {
        messengerKey.currentState!.removeCurrentSnackBar();
        await openMenu(tester);
        await tester.tap(find.text(entry));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(snack), findsOneWidget, reason: entry);
      }

      await run('Extract audio (MP3)', '2 audio jobs added to the queue');
      await run('Merge selected — fast (no re-encode)', '1 fast merge job added to the queue');
      await run('Merge selected — re-encode (any sources)', '1 merge job added to the queue');
      await run('Make GIFs of whole videos', '2 GIF jobs added to the queue');
      final kinds = h.controller.queue.jobs.map((j) => j.kind).toList();
      expect(kinds.where((k) => k == JobKind.audio).length, 2);
      expect(kinds.where((k) => k == JobKind.merge).length, 2);
      expect(kinds.where((k) => k == JobKind.gif).length, 2);

      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(SnackBarAction, 'View'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.queue);
    });

    testWidgets('More actions: merge needs two; remove selected; clear list', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4', 'b.mp4', 'c.mp4']);
      h.controller.toggleSelected(h.controller.items[1], false);
      h.controller.toggleSelected(h.controller.items[2], false);
      await tester.pump();
      await openMenu(tester);
      final merge = tester.widget<MenuItemButton>(find.widgetWithText(MenuItemButton, 'Merge selected — fast (no re-encode)'));
      expect(merge.onPressed, isNull);
      await tester.tap(find.text('Remove selected from list'));
      await tester.pumpAndSettle();
      expect(h.controller.items.map((i) => i.name), ['b.mp4', 'c.mp4']);
      await openMenu(tester);
      await tester.tap(find.text('Clear list'));
      await tester.pumpAndSettle();
      expect(h.controller.items, isEmpty);
      expect(find.text('Drop videos here'), findsOneWidget);
    });

    testWidgets('Saves to: describes the output policy and links to Settings', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['a.mp4']);
      expect(find.textContaining('folder next to each video'), findsOneWidget);
      h.controller.updateSettings(h.controller.settings.copyWith(output: const OutputSettings(location: OutputLocation.sameFolder)));
      await tester.pump();
      expect(find.text('Saves to: Same folder as each video'), findsOneWidget);
      h.controller.updateSettings(h.controller.settings.copyWith(output: const OutputSettings(location: OutputLocation.custom)));
      await tester.pump();
      expect(find.text('Saves to: Custom folder (not set)'), findsOneWidget);
      h.controller.updateSettings(
        h.controller.settings.copyWith(
          output: const OutputSettings(location: OutputLocation.custom, customFolder: r'D:\Out'),
        ),
      );
      await tester.pump();
      expect(find.text(r'Saves to: D:\Out'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.settings);
    });

    testWidgets('audio-only files: card specs, editor disabled, summary in the player', (tester) async {
      await h.pump(tester);
      await h.addFiles(tester, ['voice.mp4']);
      expect(find.text('Audio only · PCM_S16LE'), findsOneWidget);
      final edit = tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.content_cut_rounded));
      expect(edit.onPressed, isNull);
      expect(mediaSummary(h.controller.items.single.info!), startsWith('Audio only'));
    });
  });

  group('phone', () {
    setUp(() => h = Harness(android: true, probeJson: probeFor));

    Future<void> addUris(WidgetTester tester, List<String> names) async {
      await tester.runAsync(() => h.controller.addPaths([for (final n in names) 'content://media/video/$n']));
      await tester.pump();
    }

    Future<void> itemMenu(WidgetTester tester, String name, String entry) async {
      await tester.tap(
        find.descendant(
          of: find.ancestor(of: find.text(name), matching: find.byType(InkWell)).first,
          matching: find.byTooltip('Actions'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    testWidgets('add sheet: Videos and Folder use the pickers', (tester) async {
      await h.pump(tester, size: phoneSize);
      await addUris(tester, ['clip1']);
      await tester.tap(find.byTooltip('Add videos'));
      await tester.pumpAndSettle();
      expect(find.text('Pick one or more videos'), findsOneWidget);
      picker.files = null;
      await tester.tap(find.text('Videos'));
      await tester.pumpAndSettle();
      expect(picker.pickCalls, 1);
      await tester.tap(find.byTooltip('Add videos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Folder'));
      await tester.pumpAndSettle();
      expect(picker.folderCalls, 1);
      expect(find.text('Pick one or more videos'), findsNothing);
    });

    testWidgets('unselected list shows the tap hint; long press opens the editor', (tester) async {
      await h.pump(tester, size: phoneSize);
      await addUris(tester, ['clip1', 'clip2']);
      h.controller.selectAll(false);
      await tester.pump();
      expect(find.text('2 videos · tap to select'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('convertSelected'))).onPressed, isNull);
      await tester.longPress(find.text('clip2'));
      await tester.pumpAndSettle();
      expect(h.controller.page, AppPage.editor);
      expect(h.controller.editorItem!.name, 'clip2');
    });

    testWidgets('probing and unreadable rows', (tester) async {
      await h.pump(tester, size: phoneSize);
      h.probeGate = Completer<void>();
      unawaited(h.controller.addPaths(['content://media/video/slow', 'content://media/video/broken']));
      await tester.pump();
      expect(find.text('Reading media info…'), findsNWidgets(2));
      h.probeGate!.complete();
      await settleProbes(tester, h.controller);
      expect(find.textContaining('Invalid data'), findsOneWidget);
    });

    testWidgets('per-item menu: play, edit, convert, remove', (tester) async {
      await h.pump(tester, size: phoneSize);
      await addUris(tester, ['clip1', 'clip2', 'clip3']);
      await itemMenu(tester, 'clip1', 'Play');
      expect(h.controller.page, AppPage.player);
      h.controller.go(AppPage.library);
      await tester.pumpAndSettle();
      await itemMenu(tester, 'clip2', 'Edit · trim · GIF');
      expect(h.controller.page, AppPage.editor);
      h.controller.go(AppPage.library);
      await tester.pumpAndSettle();
      await itemMenu(tester, 'clip3', 'Convert only this');
      expect(h.controller.queue.jobs.single.title, 'clip3');
      expect(find.text('1 queued'), findsOneWidget);
      await itemMenu(tester, 'clip3', 'Remove from list');
      expect(h.controller.items.map((i) => i.name), ['clip1', 'clip2']);
    });

    testWidgets('options sheet changes the convert options', (tester) async {
      await h.pump(tester, size: phoneSize);
      await addUris(tester, ['clip1']);
      await tester.tap(find.byKey(const ValueKey('convertOptions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(QualityMode.small.label));
      await tester.pump();
      expect(h.controller.settings.convert.quality, QualityMode.small);
      await tester.tap(find.byKey(const ValueKey('optionsDone')));
      await tester.pumpAndSettle();
      expect(find.textContaining(QualityMode.small.label), findsOneWidget);
    });

    testWidgets('engine failure explains itself on the empty list', (tester) async {
      h.controller
        ..toolStatus = ToolStatus.error
        ..toolMessage = 'Media3 is unavailable on this device';
      await h.pump(tester, size: phoneSize);
      expect(find.text('Media engine unavailable'), findsOneWidget);
      expect(find.text('Media3 is unavailable on this device'), findsOneWidget);
    });
  });
}
