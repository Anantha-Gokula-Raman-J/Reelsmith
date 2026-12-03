import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/features/editor/crop_overlay.dart';

/// CropOverlay: move, the four corner grips, clamping to the frame and the
/// locked aspect ratio. The overlay box is 960×540 for a 1920×1080 source
/// (scale 0.5), placed at the top-left of the screen.
void main() {
  late CropRect rect;
  final changes = <CropRect>[];

  Future<void> pumpOverlay(WidgetTester tester, CropRect start, {double? aspect}) async {
    rect = start;
    changes.clear();
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 960,
            height: 540,
            child: StatefulBuilder(
              builder: (context, set) => CropOverlay(
                srcWidth: 1920,
                srcHeight: 1080,
                rect: rect,
                aspect: aspect,
                onChanged: (r) => set(() {
                  rect = r;
                  changes.add(r);
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Screen position of a source-pixel point.
  Offset at(num x, num y) => Offset(x / 2, y / 2);

  Future<void> drag(WidgetTester tester, Offset from, Offset by) async {
    await tester.dragFrom(from, by, kind: PointerDeviceKind.mouse);
    await tester.pump();
  }

  bool even(CropRect r) => r.x.isEven && r.y.isEven && r.width.isEven && r.height.isEven;

  testWidgets('shows the output size label and shades outside the box', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    expect(find.text('960×540'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('dragging the box moves it without resizing', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(960, 540), const Offset(100, 50));
    expect(changes, isNotEmpty);
    expect(rect.width, 960);
    expect(rect.height, 540);
    expect(rect.x, inInclusiveRange(600, 680));
    expect(rect.y, inInclusiveRange(320, 370));
    expect(even(rect), isTrue);
  });

  testWidgets('moving clamps the box inside the frame', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(960, 540), const Offset(900, 600));
    expect(rect, const CropRect(x: 960, y: 540, width: 960, height: 540));
    await drag(tester, at(1400, 800), const Offset(-1200, -700));
    expect(rect, const CropRect(x: 0, y: 0, width: 960, height: 540));
  });

  testWidgets('top-left grip resizes from the top-left; bottom-right stays put', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(480, 270), const Offset(60, 40));
    expect(rect.x + rect.width, 1440);
    expect(rect.y + rect.height, 810);
    expect(rect.x, greaterThan(480));
    expect(rect.y, greaterThan(270));
    expect(rect.fitsIn(1920, 1080), isTrue);
  });

  testWidgets('top-right grip moves the right and top edges', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(1440, 270), const Offset(1000, -1000));
    expect(rect.x, 480);
    expect(rect.x + rect.width, 1920, reason: 'clamped to the frame width');
    expect(rect.y, 0, reason: 'clamped to the top');
    expect(rect.y + rect.height, 810);
  });

  testWidgets('bottom-left grip moves the left and bottom edges', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(480, 810), const Offset(-1000, 1000));
    expect(rect.x, 0);
    expect(rect.y, 270);
    expect(rect.x + rect.width, 1440);
    expect(rect.y + rect.height, 1080);
  });

  testWidgets('bottom-right grip resizes; the box never collapses below the minimum', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540));
    await drag(tester, at(1440, 810), const Offset(-2000, -2000));
    expect(rect.x, 480);
    expect(rect.y, 270);
    expect(rect.width, inInclusiveRange(14, 18));
    expect(rect.height, inInclusiveRange(14, 18));
  });

  testWidgets('locked aspect: bottom-right keeps the ratio and fits the room below', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 0, y: 540, width: 640, height: 360), aspect: 16 / 9);
    await drag(tester, at(640, 900), const Offset(2000, 0));
    // Wanted 1920 wide → 1080 high, but only 540 px are left below the top.
    expect(rect.y, 540);
    expect(rect.height, 540);
    expect(rect.width, 960);
    expect(rect.x, 0);
  });

  testWidgets('locked aspect: top-left anchors the bottom-right corner', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 960, y: 100, width: 640, height: 360), aspect: 16 / 9);
    await drag(tester, at(960, 100), const Offset(-2000, 0));
    // 1600 wide would need 900 px of height; only 460 are above the bottom edge.
    expect(rect.x + rect.width, inInclusiveRange(1598, 1600));
    expect(rect.y, 0);
    expect(rect.height, 460);
    expect(rect.width / rect.height, closeTo(16 / 9, 0.02));
  });

  testWidgets('locked aspect: small resize keeps the ratio without hitting the frame', (tester) async {
    await pumpOverlay(tester, const CropRect(x: 480, y: 270, width: 960, height: 540), aspect: 16 / 9);
    await drag(tester, at(480, 810), const Offset(80, 0));
    expect(rect.width / rect.height, closeTo(16 / 9, 0.02));
    expect(rect.y, 270, reason: 'bottom-left resizes from the top edge');
    final bottom = rect.y + rect.height;
    await drag(tester, at(rect.x + rect.width, rect.y), const Offset(-40, 0));
    expect(rect.y + rect.height, closeTo(bottom, 2), reason: 'top-right resizes from the bottom edge (even-aligned)');
    expect(rect.width / rect.height, closeTo(16 / 9, 0.02));
  });
}
