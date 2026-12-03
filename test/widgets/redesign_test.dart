import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/app.dart';
import 'package:reelsmith/app/app_controller.dart';
import 'package:reelsmith/app/theme.dart';
import 'package:reelsmith/core/jobs/job_queue.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/settings/app_settings.dart';
import 'package:reelsmith/ui/widgets.dart';

import '../support/fakes.dart';

/// Design-system behaviour of the 2026 redesign: hierarchy (one accent
/// primary per page), phone floating nav never covers content, dark theme,
/// reduce-motion, tool tabs that fit six tools, card hover, token contrast.
void main() {
  late Directory tmp;
  late FakeExecutor exec;
  late AppController controller;

  const desktop = Size(1440, 920);
  const phone = Size(412, 915);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('reelsmith_design_');
    exec = FakeExecutor()..hold = true;
    controller =
        AppController(
            queue: JobQueue(exec, notifyInterval: Duration.zero),
            store: SettingsStore('${tmp.path}\\settings.json'),
            prober: (path) async => MediaInfo.parse(path, Fixtures.mp4H264(duration: 60)),
          )
          ..toolStatus = ToolStatus.ready
          ..toolMessage = 'Fake engine';
  });

  tearDown(() {
    controller.queue.cancelAll();
    exec.releaseAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pump(WidgetTester tester, Size size, {double bottomInset = 0}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(bottom: bottomInset);
    tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ReelsmithApp(controller: controller, playerFactory: FakePreviewPlayer.new));
    await tester.pump();
  }

  Future<void> addFiles(WidgetTester tester, List<String> names) async {
    final paths = [
      for (final n in names) (File('${tmp.path}\\$n')..writeAsBytesSync([0])).path,
    ];
    await tester.runAsync(() => controller.addPaths(paths));
    await tester.pump();
  }

  Future<void> go(WidgetTester tester, AppPage page) async {
    controller.go(page);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  AppTokens tokens(WidgetTester tester) => AppTokens.of(tester.element(find.byType(HomeShell)));

  /// Filled buttons whose resolved fill is the accent (tonal ones are not).
  List<FilledButton> accentButtons(WidgetTester tester) {
    final accent = tokens(tester).accent;
    return tester.widgetList<FilledButton>(find.byWidgetPredicate((w) => w is FilledButton)).where((b) {
      final m = find.descendant(of: find.byWidget(b), matching: find.byType(Material));
      return m.evaluate().isNotEmpty && tester.widget<Material>(m.first).color == accent;
    }).toList();
  }

  group('hierarchy: exactly one accent primary action', () {
    for (final (name, size) in [('desktop', desktop), ('phone', phone)]) {
      testWidgets('$name pages', (tester) async {
        await pump(tester, size);
        // Empty media: "Add files" / "Add videos" is the primary; the sidebar's add is tonal.
        expect(accentButtons(tester), hasLength(1), reason: 'empty Media');

        await addFiles(tester, ['a.mp4', 'b.mp4']);
        final media = accentButtons(tester);
        expect(media, hasLength(1), reason: 'Media with items');
        expect(media.single.key, const ValueKey('convertSelected'));

        await go(tester, AppPage.queue);
        expect(accentButtons(tester), hasLength(1), reason: 'empty queue: one way back to Media');

        await go(tester, AppPage.settings);
        expect(accentButtons(tester), isEmpty);

        controller.openInEditor(controller.items.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // AI tab first: the composer (an accent icon button) is its primary, no filled button.
        expect(accentButtons(tester), isEmpty, reason: 'AI tab');
        expect(find.byKey(const ValueKey('aiSend')), findsOneWidget);
        await tester.tap(find.text('Adjust'));
        await tester.pumpAndSettle();
        final editor = accentButtons(tester);
        expect(editor, hasLength(1), reason: 'the active tool owns one pinned primary');
        expect(editor.single.key, const ValueKey('continueExport'));
        await tester.tap(find.byKey(const ValueKey('continueExport')));
        await tester.pumpAndSettle();
        expect(accentButtons(tester).single.key, const ValueKey('exportClip'));
      });
    }

    testWidgets('busy queue has only secondary actions', (tester) async {
      await pump(tester, desktop);
      await addFiles(tester, ['a.mp4']);
      await tester.tap(find.byKey(const ValueKey('convertSelected')));
      await tester.pump();
      await go(tester, AppPage.queue);
      expect(accentButtons(tester), isEmpty);
      expect(find.byKey(const ValueKey('overallPercent')), findsOneWidget);
    });

    testWidgets('empty player and queue offer one primary action', (tester) async {
      await pump(tester, desktop);
      await go(tester, AppPage.player);
      expect(accentButtons(tester).single.key, const ValueKey('playerAddVideos'));
      await go(tester, AppPage.queue);
      expect(accentButtons(tester), hasLength(1));
      expect(find.text('Go to Media'), findsOneWidget);
    });
  });

  testWidgets('desktop: page title uses the display role and the nav shows an accent indicator', (tester) async {
    await pump(tester, desktop);
    await addFiles(tester, ['a.mp4']);
    final title = tester.widget<Text>(find.text('Media').last);
    final theme = Theme.of(tester.element(find.text('Media').last));
    expect(title.style?.fontSize, theme.textTheme.headlineLarge?.fontSize);
    expect(theme.textTheme.headlineLarge!.fontSize, inInclusiveRange(28, 32));
    expect(theme.textTheme.headlineLarge!.letterSpacing, -0.5);
    expect(find.byKey(const ValueKey('navIndicator')), findsOneWidget);
    final pill = tester.widget<AnimatedContainer>(find.byKey(const ValueKey('navIndicator')));
    expect((pill.decoration as BoxDecoration).color, tokens(tester).accent);
  });

  testWidgets('phone: floating nav sits above the safe area and never covers page content', (tester) async {
    await pump(tester, phone, bottomInset: 24);
    await addFiles(tester, ['a.mp4', 'b.mp4', 'c.mp4']);
    final nav = tester.getRect(find.byType(NavigationBar));
    expect(nav.bottom, lessThanOrEqualTo(phone.height - 24), reason: 'clear of the gesture bar');
    expect(nav.left, greaterThan(0), reason: 'floating: inset from the edges');
    expect(nav.right, lessThan(phone.width));
    final bar = tester.getRect(find.byKey(const ValueKey('convertBar')));
    expect(bar.bottom, lessThanOrEqualTo(nav.top), reason: 'primary bar is above the nav, not under it');
    expect(tester.getRect(find.byType(Scrollable).first).bottom, lessThanOrEqualTo(nav.top));
    final theme = Theme.of(tester.element(find.text('Media').last));
    expect(theme.textTheme.headlineLarge!.fontSize, inInclusiveRange(24, 26));

    // The busy strip also stacks above the nav.
    await tester.tap(find.byKey(const ValueKey('convertSelected')));
    await tester.pump();
    final strip = tester.getRect(find.byKey(const ValueKey('miniProgress')));
    expect(strip.bottom, lessThanOrEqualTo(tester.getRect(find.byType(NavigationBar)).top));
  });

  for (final (name, size) in [('desktop', desktop), ('phone', phone)]) {
    testWidgets('dark theme renders every page ($name)', (tester) async {
      controller.updateSettings(controller.settings.copyWith(themeMode: ThemeMode.dark));
      await pump(tester, size);
      expect(tokens(tester).dark, isTrue);
      await addFiles(tester, ['a.mp4', 'b.mp4']);
      for (final p in [AppPage.library, AppPage.player, AppPage.queue, AppPage.settings]) {
        await go(tester, p);
        expect(tester.takeException(), isNull, reason: '$p');
      }
      controller.openInEditor(controller.items.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, isNot(Colors.black), reason: 'raised neutral, not pure black');
      await tester.pump(const Duration(seconds: 3));
    });
  }

  group('page entrance', () {
    Opacity? entranceOpacity(WidgetTester tester) {
      final f = find.descendant(of: find.byType(PageEntrance), matching: find.byType(Opacity));
      return f.evaluate().isEmpty ? null : tester.widget<Opacity>(f.first);
    }

    testWidgets('fades in once per page', (tester) async {
      await pump(tester, desktop);
      controller.go(AppPage.queue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(entranceOpacity(tester)!.opacity, lessThan(1));
      await tester.pumpAndSettle();
      expect(entranceOpacity(tester)!.opacity, 1);
    });

    testWidgets('reduce motion shows the page at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pump(tester, desktop);
      controller.go(AppPage.queue);
      await tester.pump();
      expect(entranceOpacity(tester), isNull);
      expect(find.text('Queue is empty'), findsOneWidget);
    });
  });

  group('ToolTabs fit six tools', () {
    const six = [
      ToolTab(icon: Icons.auto_awesome_rounded, label: 'AI'),
      ToolTab(icon: Icons.tune_rounded, label: 'Adjust'),
      ToolTab(icon: Icons.movie_creation_outlined, label: 'Export'),
      ToolTab(icon: Icons.gif_box_outlined, label: 'GIF'),
      ToolTab(icon: Icons.photo_camera_outlined, label: 'Snapshot'),
      ToolTab(icon: Icons.music_note_outlined, label: 'Audio'),
    ];
    for (final (width, touch) in [(330.0, false), (400.0, false), (388.0, true)]) {
      testWidgets('${width.toInt()} px${touch ? ' (touch)' : ''}', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light, touch: touch),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: const DefaultTabController(length: 6, child: ToolTabs(tabs: six)),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(Tab), findsNWidgets(6));
        // The last tab can be reached (scrolls into view) and selected.
        await tester.ensureVisible(find.text('Audio'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Audio'));
        await tester.pumpAndSettle();
        expect(DefaultTabController.of(tester.element(find.text('Audio'))).index, 5);
      });
    }
  });

  testWidgets('media card: hover lifts the card and zooms the poster; selection is an accent ring', (tester) async {
    await pump(tester, desktop);
    await addFiles(tester, ['a.mp4']);
    final zoom = find.ancestor(of: find.byIcon(Icons.movie_outlined), matching: find.byType(AnimatedScale)).first;
    expect(tester.widget<AnimatedScale>(zoom).scale, 1);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('a.mp4')));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(zoom).scale, Motion.posterZoom);
    final card = tester.widget<AnimatedContainer>(find.ancestor(of: find.text('a.mp4'), matching: find.byType(AnimatedContainer)).first);
    expect(card.transform!.getTranslation().y, -Motion.hoverLift);
    final border = (card.decoration as BoxDecoration).border as Border;
    expect(border.top.color, tokens(tester).accent, reason: 'new items are selected');
  });

  testWidgets('media card: Play is reachable without hover (touch, keyboard focus)', (tester) async {
    // Tests default to the Android platform, where the disc is always shown.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pump(tester, desktop);
    await addFiles(tester, ['a.mp4']);
    double opacity() => tester.widget<AnimatedOpacity>(find.byKey(const ValueKey('cardPlayDisc'))).opacity;
    expect(opacity(), 0, reason: 'mouse users see it on hover');
    // Keyboard: focusing the play button reveals it.
    final play = find.descendant(of: find.byKey(const ValueKey('cardPlayDisc')), matching: find.byType(IconButton));
    Focus.of(tester.element(find.descendant(of: play, matching: find.byIcon(Icons.play_arrow_rounded)))).requestFocus();
    await tester.pump();
    expect(opacity(), 1);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(opacity(), 0);
    // Touch: the first touch on a card keeps the disc visible from then on.
    await tester.tap(find.text('a.mp4'));
    await tester.pump();
    expect(opacity(), 1);
    await tester.tap(play);
    await tester.pump();
    expect(controller.page, AppPage.player);
    debugDefaultTargetPlatformOverride = null;
  });

  group('token contrast (WCAG)', () {
    double ratio(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (([la, lb]..sort()).last + 0.05) / (([la, lb]..sort()).first + 0.05);
    }

    for (final k in [AppTokens.light, AppTokens.darkTokens]) {
      test(k.dark ? 'dark' : 'light', () {
        for (final bg in [k.body, k.surface, k.card, k.raised, k.muted]) {
          expect(ratio(k.textPrimary, bg), greaterThanOrEqualTo(4.5));
          expect(ratio(k.textSecondary, bg), greaterThanOrEqualTo(4.5));
          expect(ratio(k.textAccent, bg), greaterThanOrEqualTo(4.5));
          expect(ratio(k.accent, bg), greaterThanOrEqualTo(3), reason: 'accent as UI (ring, handle, indicator)');
        }
        expect(ratio(k.onAccent, k.accent), greaterThanOrEqualTo(4.5), reason: 'primary button label');
        expect(ratio(k.textAccent, k.accentTint), greaterThanOrEqualTo(4.5), reason: 'selected nav / accent badge');
        expect(ratio(k.textPrimary, k.accentTint), greaterThanOrEqualTo(4.5));
      });
    }
  });
}
