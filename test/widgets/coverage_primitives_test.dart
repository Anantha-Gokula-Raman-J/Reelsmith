import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/app/theme.dart';
import 'package:reelsmith/features/editor/trim_timeline.dart';
import 'package:reelsmith/ui/widgets.dart';

/// Design-system primitives not reached through the pages, plus dragging the
/// timeline playhead.
void main() {
  Future<void> host(WidgetTester tester, Widget child, {Brightness b = Brightness.light}) => tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(b),
      home: Scaffold(
        body: Center(child: SizedBox(width: 400, child: child)),
      ),
    ),
  );

  testWidgets('SectionLabel with a trailing widget', (tester) async {
    await host(tester, const SectionLabel('Quality', trailing: Text('Reset')));
    expect(find.text('Quality'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    expect(find.ancestor(of: find.text('Quality'), matching: find.byType(Row)), findsOneWidget);
  });

  testWidgets('StatusChip colour override derives its fill from the colour', (tester) async {
    await host(tester, const StatusChip(label: 'Custom', color: Colors.teal, icon: Icons.star));
    final text = tester.widget<Text>(find.text('Custom'));
    expect(text.style!.color, Colors.teal);
    final box = tester.widget<Container>(find.ancestor(of: find.text('Custom'), matching: find.byType(Container)).first);
    expect((box.decoration! as BoxDecoration).color, Colors.teal.withValues(alpha: .14));
  });

  for (final b in Brightness.values) {
    testWidgets('StatusDot and StatusChip render every tone (${b.name})', (tester) async {
      await host(
        tester,
        Wrap(
          children: [
            for (final tone in Tone.values) ...[StatusDot(tone: tone), StatusChip(label: tone.name, tone: tone)],
          ],
        ),
        b: b,
      );
      final k = AppTokens.of(tester.element(find.byType(Wrap)));
      final dots = tester.widgetList<Container>(find.descendant(of: find.byType(StatusDot), matching: find.byType(Container))).toList();
      expect((dots.last.decoration! as BoxDecoration).color, k.error, reason: 'the last tone is error');
      expect(find.text('error'), findsOneWidget);
    });
  }

  testWidgets('PressScale scales on press and restores when the pointer is cancelled', (tester) async {
    await host(
      tester,
      PressScale(
        child: ElevatedButton(onPressed: () {}, child: const Text('Go')),
      ),
    );
    double scale() => tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    final g = await tester.startGesture(tester.getCenter(find.text('Go')));
    await tester.pump();
    expect(scale(), Motion.pressScale);
    await g.cancel();
    await tester.pump();
    expect(scale(), 1);
  });

  testWidgets('PressScale disabled renders the child only', (tester) async {
    await host(tester, const PressScale(enabled: false, child: Text('Plain')));
    expect(find.byType(AnimatedScale), findsNothing);
  });

  testWidgets('PercentBar with a trailing label instead of the percentage', (tester) async {
    await host(tester, const PercentBar(value: 0.5, trailing: '3 of 6'));
    expect(find.text('3 of 6'), findsOneWidget);
    expect(find.text('50.0%'), findsNothing);
  });

  testWidgets('dragging the timeline away from the handles scrubs the playhead', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 828,
            child: TrimTimeline(
              duration: const Duration(seconds: 100),
              start: const Duration(seconds: 10),
              end: const Duration(seconds: 90),
              position: Duration.zero,
              onStartChanged: (_) => fail('start must not move'),
              onEndChanged: (_) => fail('end must not move'),
              onSeek: seeks.add,
            ),
          ),
        ),
      ),
    );
    final r = tester.getRect(find.byKey(const ValueKey('timelineStrip')));
    await tester.dragFrom(Offset(r.left + 14 + (r.width - 28) * 0.5, r.center.dy), const Offset(80, 0));
    await tester.pump();
    expect(seeks.first.inSeconds, inInclusiveRange(49, 51));
    expect(seeks.last.inSeconds, inInclusiveRange(58, 61));
  });
}
