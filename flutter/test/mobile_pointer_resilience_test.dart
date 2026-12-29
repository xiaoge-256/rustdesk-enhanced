import 'package:flutter/gestures.dart';
import 'package:flutter_hbb/common/widgets/gestures.dart';
import 'package:flutter_hbb/common/widgets/mobile_pointer_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MobileRawPointerTracker resilience against mouse dropouts', () {
    test('prunes leaked ghost pointer (missed PointerUp) so next touch moves normally',
        () {
      final tracker = MobileRawPointerTracker(
        startSlop: 4.0,
        staleTimeoutMs: 1200,
      );

      // Pointer 1 goes down, moves, then Android drops PointerUp (e.g. edge swipe / drawer)
      tracker.onPointerDown(1, const Offset(100, 100), 1000);
      final m1 = tracker.onPointerMove(
        pointer: 1,
        localPosition: const Offset(120, 100),
        isDown: true,
        nowMs: 1020,
      );
      expect(m1, isNotNull);
      expect(m1!.delta, const Offset(20, 0));

      // 1.5 seconds later user touches screen with Pointer 2
      tracker.onPointerDown(2, const Offset(200, 200), 2600);
      expect(tracker.activeCount, 1);
      expect(tracker.primaryPointer, 2);

      final m2 = tracker.onPointerMove(
        pointer: 2,
        localPosition: const Offset(215, 205),
        isDown: true,
        nowMs: 2620,
      );
      expect(m2, isNotNull);
      expect(m2!.delta, const Offset(15, 5));
    });

    test('recovers seamlessly after accidental 2nd-finger/palm brush without lifting primary finger',
        () {
      final tracker = MobileRawPointerTracker(
        startSlop: 4.0,
        multiTouchRecoverGraceMs: 90,
      );

      // Primary thumb slides smoothly
      tracker.onPointerDown(1, const Offset(100, 100), 1000);
      expect(
        tracker
            .onPointerMove(
              pointer: 1,
              localPosition: const Offset(112, 100),
              isDown: true,
              nowMs: 1016,
            )
            ?.delta,
        const Offset(12, 0),
      );

      // Palm/2nd finger briefly brushes edge -> pauses single-finger move
      tracker.onPointerDown(2, const Offset(10, 400), 1030);
      expect(
        tracker.onPointerMove(
          pointer: 1,
          localPosition: const Offset(125, 100),
          isDown: true,
          nowMs: 1045,
        ),
        isNull,
      );

      // Palm lifts while thumb #1 stays on glass
      expect(tracker.onPointerEnd(2, 1060), isFalse);

      // Within 90ms anti-pinch-tail grace window -> ignored
      expect(
        tracker.onPointerMove(
          pointer: 1,
          localPosition: const Offset(130, 100),
          isDown: true,
          nowMs: 1100,
        ),
        isNull,
      );

      // After 90ms grace -> seamlessly re-anchors with zero jump, then tracks delta
      expect(
        tracker.onPointerMove(
          pointer: 1,
          localPosition: const Offset(140, 100),
          isDown: true,
          nowMs: 1160,
        ),
        isNull, // re-anchor frame
      );
      final resumed = tracker.onPointerMove(
        pointer: 1,
        localPosition: const Offset(155, 110),
        isDown: true,
        nowMs: 1176,
      );
      expect(resumed, isNotNull);
      expect(resumed!.delta, const Offset(15, 10));
    });

    test('auto-adopts live PointerMove when PointerDown was missed (remount / edge swipe)',
        () {
      final tracker = MobileRawPointerTracker(startSlop: 4.0);

      // PointerMove arrives with no prior PointerDown
      final anchor = tracker.onPointerMove(
        pointer: 7,
        localPosition: const Offset(300, 300),
        isDown: true,
        nowMs: 5000,
      );
      expect(anchor, isNull);
      expect(tracker.primaryPointer, 7);

      // Next move frame tracks immediately
      final next = tracker.onPointerMove(
        pointer: 7,
        localPosition: const Offset(312, 304),
        isDown: true,
        nowMs: 5016,
      );
      expect(next, isNotNull);
      expect(next!.delta, const Offset(12, 4));
    });

    test('ignores stray non-down PointerMove when empty', () {
      final tracker = MobileRawPointerTracker(startSlop: 4.0);
      expect(
        tracker.onPointerMove(
          pointer: 9,
          localPosition: const Offset(50, 50),
          isDown: false,
          nowMs: 100,
        ),
        isNull,
      );
      expect(tracker.activeCount, 0);
    });

    test('allows 300ms long-press during natural thumb wobble but blocks during cursor sweep',
        () {
      final tracker = MobileRawPointerTracker(
        startSlop: 4.0,
        longPressDriftTolerance: 14.0,
      );

      // 8dp wobble while holding thumb still: suppresses accidental tap, keeps long-press allowed
      tracker.onPointerDown(1, const Offset(200, 200), 1000);
      tracker.onPointerMove(
        pointer: 1,
        localPosition: const Offset(208, 200),
        isDown: true,
        nowMs: 1120,
      );
      expect(tracker.movedInCurrentGesture, isTrue);
      expect(tracker.canTriggerLongPress, isTrue);

      // Continuing to sweep 25dp from down position: blocks long-press
      tracker.onPointerMove(
        pointer: 1,
        localPosition: const Offset(225, 200),
        isDown: true,
        nowMs: 1200,
      );
      expect(tracker.canTriggerLongPress, isFalse);

      // Multi-touch cancels long-press eligibility
      expect(tracker.onPointerEnd(1, 1300), isTrue);
      tracker.onPointerDown(3, const Offset(300, 300), 2000);
      tracker.onPointerDown(4, const Offset(350, 300), 2020);
      expect(tracker.canTriggerLongPress, isFalse);
    });
  });

  group('HoldTapMoveGestureRecognizer regression fixes', () {
    testWidgets(
        'cancelling active second-tap hold drag always invokes onHoldDragCancel',
        (tester) async {
      int starts = 0;
      int updates = 0;
      int cancels = 0;
      final recognizer = HoldTapMoveGestureRecognizer();
      recognizer.onHoldDragStart = (_) {
        starts++;
      };
      recognizer.onHoldDragUpdate = (_) {
        updates++;
      };
      recognizer.onHoldDragCancel = () {
        cancels++;
      };

      // First tap down + up
      const down1 = PointerDownEvent(
        pointer: 1,
        timeStamp: Duration(milliseconds: 10),
        position: Offset(100, 100),
        kind: PointerDeviceKind.touch,
      );
      recognizer.addPointer(down1);
      GestureBinding.instance.gestureArena.close(1);
      GestureBinding.instance.pointerRouter.route(down1);
      GestureBinding.instance.pointerRouter.route(const PointerUpEvent(
        pointer: 1,
        timeStamp: Duration(milliseconds: 30),
        position: Offset(100, 100),
        kind: PointerDeviceKind.touch,
      ));

      await tester.pump(const Duration(milliseconds: 80));

      // Second tap down + move past slop -> starts hold drag
      const down2 = PointerDownEvent(
        pointer: 2,
        timeStamp: Duration(milliseconds: 110),
        position: Offset(100, 100),
        kind: PointerDeviceKind.touch,
      );
      recognizer.addPointer(down2);
      GestureBinding.instance.gestureArena.close(2);
      GestureBinding.instance.pointerRouter.route(down2);
      GestureBinding.instance.pointerRouter.route(const PointerMoveEvent(
        pointer: 2,
        timeStamp: Duration(milliseconds: 130),
        position: Offset(130, 100),
        delta: Offset(30, 0),
        kind: PointerDeviceKind.touch,
      ));
      expect(starts, 1);
      expect(updates, 1);

      // Moving BACK inside original 18dp slop must STILL deliver updates (no 36dp deadzone!)
      GestureBinding.instance.pointerRouter.route(const PointerMoveEvent(
        pointer: 2,
        position: Offset(105, 100),
        delta: Offset(-25, 0),
        kind: PointerDeviceKind.touch,
      ));
      expect(updates, 2);

      // PointerCancel must ALWAYS fire onHoldDragCancel so _holdDragPressed cannot leak
      GestureBinding.instance.pointerRouter.route(const PointerCancelEvent(
        pointer: 2,
        position: Offset(105, 100),
        kind: PointerDeviceKind.touch,
      ));
      expect(cancels, greaterThanOrEqualTo(1));
      recognizer.dispose();
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
