// Tests for the app's M3 transition rules: the handover, the geometry, and
// the direction a swap travels.
//
// `m3.material.io/styles/motion/transitions` fixes both halves of a
// transition in place — the outgoing view is gone by 35 % of it and the
// incoming one begins there, so the two are never both half-visible — and
// picks the axis by the relationship between the two views. These tests pin
// those numbers, because a change to them is a change to how every screen in
// the app moves.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/motion.dart';
import 'package:nixietube/ui/widgets/page_swap.dart';

/// One swap of a keyed view, in a plain app: no `AppState` above it, so the
/// reduced-motion check falls back to full motion.
Widget _slot(String view) => MaterialApp(
  home: Scaffold(
    body: PageSwap(
      forward: true,
      child: SizedBox(key: ValueKey<String>(view), child: Text(view)),
    ),
  ),
);

void main() {
  group('the handover', () {
    test('the outgoing view is gone by the handover, not before', () {
      expect(motionOutgoingOpacity(0), 1);
      expect(motionOutgoingOpacity(motionHandover), 0);
      expect(motionOutgoingOpacity(1), 0);
    });

    test('the incoming view starts at the handover', () {
      expect(motionIncomingOpacity(0), 0);
      expect(motionIncomingOpacity(motionHandover), 0);
      expect(motionIncomingOpacity(1), 1);
    });

    test('the two halves never overlap, at any point of the transition', () {
      // M3 asks for clean fades: a frame with two half-visible views is the
      // cross fade the guidelines warn against.
      for (var i = 0; i <= 100; i++) {
        final t = i / 100;
        expect(
          motionOutgoingOpacity(t) * motionIncomingOpacity(t),
          0,
          reason: 'both halves visible at $t',
        );
      }
    });
  });

  group('the geometry', () {
    test('top level moves on no axis', () {
      expect(
        motionTravelFor(MotionPattern.fadeThrough, forward: true),
        Offset.zero,
      );
      expect(
        motionTravelFor(MotionPattern.fadeThrough, forward: false),
        Offset.zero,
      );
    });

    test('a drill-in comes from the end, a step back from the start', () {
      final forward = motionTravelFor(
        MotionPattern.forwardBackward,
        forward: true,
      );
      expect(forward.dy, 0);
      expect(forward.dx, greaterThan(0), reason: 'in from the right');
      final back = motionTravelFor(
        MotionPattern.forwardBackward,
        forward: false,
      );
      expect(back.dx, lessThan(0), reason: 'back out to the left');
    });

    test('a lateral move is a whole slot, a hierarchy move is a fraction', () {
      final lateral = motionTravelFor(MotionPattern.lateral, forward: true);
      expect(lateral.dx, 1.0);
      final hierarchical = motionTravelFor(
        MotionPattern.forwardBackward,
        forward: true,
      );
      expect(hierarchical.dx, motionSlideFraction);
      expect(lateral.dx, greaterThan(hierarchical.dx));
    });
  });

  testWidgets('a swap brings the new view in from the right', (tester) async {
    await tester.pumpWidget(_slot('index'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_slot('category'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Mid-move the incoming view is still to the right of where it lands, and
    // the outgoing one is still mounted — it is part of the move, not a hole
    // behind it.
    final moving = tester.getTopLeft(find.text('category')).dx;
    expect(find.text('index'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('index'), findsNothing);
    expect(tester.getTopLeft(find.text('category')).dx, lessThan(moving));
  });

  testWidgets('a moving pane is clipped to its slot', (tester) async {
    // A translation takes no part in layout, so nothing else would stop a
    // sliding pane from painting over what sits beside the slot — the cover
    // column and the transport row on the desktop Now Playing stage.
    await tester.pumpWidget(_slot('index'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PageSwap),
        matching: find.byType(ClipRect),
      ),
      findsNothing,
    );

    await tester.pumpWidget(_slot('category'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      find.descendant(
        of: find.byType(PageSwap),
        matching: find.byType(ClipRect),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a swap leaves the slot at rest wrapped in nothing', (
    tester,
  ) async {
    await tester.pumpWidget(_slot('index'));
    await tester.pumpAndSettle();
    // Settled: no opacity layer and no transform around a page that is not
    // moving. (The route itself may use both; only the slot's own wrapping
    // matters.)
    expect(
      find.descendant(
        of: find.byType(PageSwap),
        matching: find.byType(FractionalTranslation),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(PageSwap),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
  });
}
