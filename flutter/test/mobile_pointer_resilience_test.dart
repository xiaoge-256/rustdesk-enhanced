import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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

    test('allows 300ms long-press during natural thumb wobble (<= 18dp) and tracks primaryPosition',
        () {
      final tracker = MobileRawPointerTracker(
        startSlop: 4.0,
        longPressDriftTolerance: 18.0,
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
      expect(tracker.primaryPosition, const Offset(208, 200));

      // 16dp drift still inside Flutter kTouchSlop (18dp)
      tracker.onPointerMove(
        pointer: 1,
        localPosition: const Offset(216, 200),
        isDown: true,
        nowMs: 1160,
      );
      expect(tracker.canTriggerLongPress, isTrue);
      expect(tracker.primaryPosition, const Offset(216, 200));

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
      expect(tracker.primaryPosition, isNull);
      tracker.onPointerDown(3, const Offset(300, 300), 2000);
      tracker.onPointerDown(4, const Offset(350, 300), 2020);
      expect(tracker.canTriggerLongPress, isFalse);
    });
  });

  group('Mobile long-press left-drag state machine regressions', () {
    testWidgets(
        'long-press triggers left down, drags smoothly without wobble jump, releases once, and never freezes next move',
        (tester) async {
      final events = <String>[];
      final tracker = MobileRawPointerTracker(startSlop: 4.0);
      bool longPressLeftDragActive = false;
      int? longPressPointerId;
      int longPressGeneration = 0;

      void releaseStuckDragStates() {
        longPressGeneration++;
        longPressPointerId = null;
        if (longPressLeftDragActive) {
          longPressLeftDragActive = false;
          events.add('left_up');
        }
      }

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              final now = tester.binding.clock.now().millisecondsSinceEpoch;
              tracker.onPointerDown(e.pointer, e.localPosition, now);
            },
            onPointerMove: (e) {
              final now = tester.binding.clock.now().millisecondsSinceEpoch;
              final res = tracker.onPointerMove(
                pointer: e.pointer,
                localPosition: e.localPosition,
                isDown: e.down,
                nowMs: now,
              );
              if (res == null) return;
              if (longPressLeftDragActive &&
                  longPressPointerId != null &&
                  e.pointer != longPressPointerId) {
                releaseStuckDragStates();
              }
              events.add(
                  'move:${res.delta.dx.round()},${res.delta.dy.round()}:lp=$longPressLeftDragActive');
            },
            onPointerUp: (e) {
              final now = tester.binding.clock.now().millisecondsSinceEpoch;
              if (tracker.onPointerEnd(e.pointer, now)) {
                releaseStuckDragStates();
              }
            },
            onPointerCancel: (e) {
              final now = tester.binding.clock.now().millisecondsSinceEpoch;
              if (tracker.onPointerEnd(e.pointer, now)) {
                releaseStuckDragStates();
              }
            },
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                TapGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                        () => TapGestureRecognizer(), (instance) {
                  instance.onTap = () => events.add('tap');
                }),
                LongPressGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        LongPressGestureRecognizer>(
                  () => LongPressGestureRecognizer(
                      duration: const Duration(milliseconds: 300)),
                  (instance) {
                    instance.onLongPressStart = (_) {
                      if (!tracker.canTriggerLongPress) return;
                      final token = ++longPressGeneration;
                      if (token != longPressGeneration ||
                          tracker.primaryPointer == null ||
                          tracker.isMultiTouchActive) {
                        return;
                      }
                      longPressLeftDragActive = true;
                      longPressPointerId = tracker.primaryPointer;
                      events.add('left_down');
                    };
                    instance.onLongPressEnd = (_) => releaseStuckDragStates();
                    instance.onLongPressCancel = releaseStuckDragStates;
                  },
                ),
                DoubleFinerTapGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        DoubleFinerTapGestureRecognizer>(
                  () => DoubleFinerTapGestureRecognizer(),
                  (instance) {
                    instance.onDoubleFinerTap = (_) => events.add('right_tap');
                  },
                ),
                HoldTapMoveGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        HoldTapMoveGestureRecognizer>(
                  () => HoldTapMoveGestureRecognizer(),
                  (instance) {
                    instance.onHoldDragStart = (_) {};
                  },
                ),
                CustomTouchGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        CustomTouchGestureRecognizer>(
                  () => CustomTouchGestureRecognizer(),
                  (instance) {
                    instance.onOneFingerPanUpdate = (_) {};
                  },
                ),
              },
              child: const SizedBox(width: 400, height: 400),
            ),
          ),
        ),
      );

      // 8dp wobble before 300ms, then 40x20 drag, then lift.
      final g1 = await tester.startGesture(const Offset(100, 100), pointer: 1);
      await tester.pump(const Duration(milliseconds: 100));
      await g1.moveBy(const Offset(8, 2));
      await tester.pump(const Duration(milliseconds: 260));
      await g1.moveBy(const Offset(40, 20));
      await tester.pump(const Duration(milliseconds: 20));
      await g1.up();
      await tester.pump(const Duration(milliseconds: 50));

      expect(events, [
        'move:8,2:lp=false',
        'left_down',
        'move:40,20:lp=true',
        'left_up',
      ]);

      // Subsequent gesture moves cursor immediately with no stuck left-drag flag.
      events.clear();
      final g2 = await tester.startGesture(const Offset(100, 100), pointer: 2);
      await tester.pump(const Duration(milliseconds: 20));
      await g2.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await g2.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(events, ['move:20,0:lp=false']);

      // Simulate stale leaked flag from a different pointer -> self-heals on first move.
      events.clear();
      longPressLeftDragActive = true;
      longPressPointerId = 999;
      final g3 = await tester.startGesture(const Offset(100, 100), pointer: 3);
      await tester.pump(const Duration(milliseconds: 20));
      await g3.moveBy(const Offset(15, 5));
      await tester.pump(const Duration(milliseconds: 20));
      await g3.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(events, ['left_up', 'move:15,5:lp=false']);
    });

    test('invalidating generation token during async move prevents late left-down and stuck drag state',
        () async {
      bool longPressLeftDragActive = false;
      int longPressGeneration = 0;
      int downSent = 0;
      int upSent = 0;
      final tracker = MobileRawPointerTracker(startSlop: 4.0);

      bool isLongPressStillValid(int token) {
        return token == longPressGeneration &&
            tracker.primaryPointer != null &&
            !tracker.isMultiTouchActive;
      }

      void releaseStuckDragStates() {
        longPressGeneration++;
        if (longPressLeftDragActive) {
          longPressLeftDragActive = false;
          upSent++;
        }
      }

      tracker.onPointerDown(1, const Offset(100, 100), 1000);
      final token = ++longPressGeneration;
      // Simulate await cursorModel.move(...) yielding while finger lifts.
      await Future<void>.delayed(Duration.zero);
      if (tracker.onPointerEnd(1, 1020)) {
        releaseStuckDragStates();
      }
      // Async move completes after finger lifted.
      if (isLongPressStillValid(token)) {
        longPressLeftDragActive = true;
        downSent++;
      }

      expect(longPressLeftDragActive, isFalse);
      expect(downSent, 0);
      expect(upSent, 0);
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
