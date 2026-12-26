import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/gestures.dart';
import 'package:flutter_hbb/mobile/widgets/peer_thumbnail_store.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'DoubleFinerTapGestureRecognizer fires immediately on simultaneous two-finger tap with first finger position',
      (WidgetTester tester) async {
    final taps = <TapDownDetails>[];
    final singleTaps = <Offset>[];

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(), (instance) {
              instance.onTapUp = (d) => singleTaps.add(d.localPosition);
            }),
            DoubleFinerTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(),
              (instance) {
                instance.onDoubleFinerTap = taps.add;
              },
            ),
          },
          child: const SizedBox(width: 400, height: 400),
        ),
      ),
    );

    final g1 = await tester.startGesture(const Offset(120, 150), pointer: 1);
    await tester.pump(const Duration(milliseconds: 20));
    final g2 = await tester.startGesture(const Offset(260, 180), pointer: 2);
    await tester.pump(const Duration(milliseconds: 30));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 10));

    // Must fire immediately without waiting for 300ms timeout, using finger 1's position.
    expect(taps.length, 1);
    expect(taps.first.localPosition, const Offset(120, 150));

    await g1.up();
    await tester.pump(const Duration(milliseconds: 50));

    // Must NOT trigger an accidental single tap when finger 1 lifts.
    expect(singleTaps, isEmpty);
  });

  testWidgets(
      'DoubleFinerTapGestureRecognizer ignores single-finger double-tap and does not delay single tap',
      (WidgetTester tester) async {
    final twoFingerTaps = <TapDownDetails>[];
    int doubleTapCount = 0;
    int singleTapCount = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(), (instance) {
              instance.onTap = () => singleTapCount++;
            }),
            DoubleTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    DoubleTapGestureRecognizer>(
                    () => DoubleTapGestureRecognizer(), (instance) {
              instance.onDoubleTap = () => doubleTapCount++;
            }),
            DoubleFinerTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(),
              (instance) {
                instance.onDoubleFinerTap = twoFingerTaps.add;
              },
            ),
          },
          child: const SizedBox(width: 400, height: 400),
        ),
      ),
    );

    // Fast single-finger double-tap (sequential, never simultaneous).
    final g1 = await tester.startGesture(const Offset(100, 100), pointer: 10);
    await tester.pump(const Duration(milliseconds: 20));
    await g1.up();
    await tester.pump(const Duration(milliseconds: 50));
    final g2 = await tester.startGesture(const Offset(102, 101), pointer: 11);
    await tester.pump(const Duration(milliseconds: 20));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 350));

    expect(twoFingerTaps, isEmpty);
    expect(doubleTapCount, 1);
    expect(singleTapCount, 0);
  });

  testWidgets(
      'DoubleFinerTapGestureRecognizer cancels when fingers move (pinch/scroll) or 3rd finger touches',
      (WidgetTester tester) async {
    final twoFingerTaps = <TapDownDetails>[];

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            DoubleFinerTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(),
              (instance) {
                instance.onDoubleFinerTap = twoFingerTaps.add;
              },
            ),
          },
          child: const SizedBox(width: 400, height: 400),
        ),
      ),
    );

    // Case 1: two fingers move past slop (pinch/pan).
    final g1 = await tester.startGesture(const Offset(100, 100), pointer: 20);
    final g2 = await tester.startGesture(const Offset(200, 100), pointer: 21);
    await tester.pump(const Duration(milliseconds: 20));
    await g1.moveBy(const Offset(-40, 0));
    await g2.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 20));
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(twoFingerTaps, isEmpty);

    // Case 2: three fingers down.
    final g3 = await tester.startGesture(const Offset(100, 100), pointer: 30);
    final g4 = await tester.startGesture(const Offset(150, 100), pointer: 31);
    final g5 = await tester.startGesture(const Offset(200, 100), pointer: 32);
    await tester.pump(const Duration(milliseconds: 20));
    await g3.up();
    await g4.up();
    await g5.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(twoFingerTaps, isEmpty);
  });

  testWidgets(
      '300ms LongPress enters left-drag sequence without triggering right-click or single tap',
      (WidgetTester tester) async {
    final events = <String>[];

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(), (instance) {
              instance.onTap = () => events.add('tap');
            }),
            LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                  duration: const Duration(milliseconds: 300)),
              (instance) {
                instance
                  ..onLongPressStart = (_) {
                    events.add('left_down');
                  }
                  ..onLongPressMoveUpdate = (d) {
                    events.add(
                        'drag:${d.localPosition.dx.round()},${d.localPosition.dy.round()}');
                  }
                  ..onLongPressEnd = (_) {
                    events.add('left_up');
                  };
              },
            ),
            DoubleFinerTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(),
              (instance) {
                instance.onDoubleFinerTap = (_) => events.add('right_click');
              },
            ),
          },
          child: const SizedBox(width: 400, height: 400),
        ),
      ),
    );

    final g = await tester.startGesture(const Offset(100, 100), pointer: 40);
    await tester.pump(const Duration(milliseconds: 320));
    await g.moveTo(const Offset(180, 140));
    await tester.pump(const Duration(milliseconds: 20));
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));

    expect(events, contains('left_down'));
    expect(events, contains('drag:180,140'));
    expect(events, contains('left_up'));
    expect(events, isNot(contains('right_click')));
    expect(events, isNot(contains('tap')));
  });

  group('CursorModel.computeAxisEdgePanScreen (zoomed viewport edge-pan behavior)', () {
    test('does NOT pan canvas when moving mouse across center inside zoomed viewport', () {
      // Remote desktop 0..1920, zoomed 2x showing 300..1100 (center = 700, 8dp edge = 4 remote px).
      // Moving from 400 -> 950 crosses center (700) by a wide margin, must NOT pan!
      final panRight = CursorModel.computeAxisEdgePanScreen(
        cur: 400,
        target: 950,
        visMin: 300,
        visMax: 1100,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(panRight, 0.0);

      // Moving left from 950 -> 350 crosses center again, still inside [304, 1096], must NOT pan!
      final panLeft = CursorModel.computeAxisEdgePanScreen(
        cur: 950,
        target: 350,
        visMin: 300,
        visMax: 1100,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(panLeft, 0.0);
    });

    test('smoothly edge-pushes canvas ONLY when cursor pushes past 8dp screen edge', () {
      // visMax = 1100, scale = 2.0 -> pushMax = 1100 - 8/2 = 1096.
      // Moving from 1080 -> 1110 overflows pushMax by 14 remote px -> panScreen = -14 * 2 = -28.
      final pan = CursorModel.computeAxisEdgePanScreen(
        cur: 1080,
        target: 1110,
        visMin: 300,
        visMax: 1100,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(pan, closeTo(-28.0, 1e-6));

      // Moving left past pushMin = 304: 320 -> 294 overflows by 10 remote px -> panScreen = +20.
      final panLeft = CursorModel.computeAxisEdgePanScreen(
        cur: 320,
        target: 294,
        visMin: 300,
        visMax: 1100,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(panLeft, closeTo(20.0, 1e-6));
    });

    test('does NOT pan when reversing away from edge or when remote border is reached', () {
      // Already near right edge (1098 > pushMax 1096), user moves LEFT to 1080 -> must NOT pan.
      final panBack = CursorModel.computeAxisEdgePanScreen(
        cur: 1098,
        target: 1080,
        visMin: 300,
        visMax: 1100,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(panBack, 0.0);

      // Viewport already at remote right border (visMax == frameMax == 1920) -> must NOT pan.
      final panAtBorder = CursorModel.computeAxisEdgePanScreen(
        cur: 1900,
        target: 1920,
        visMin: 1120,
        visMax: 1920,
        frameMin: 0,
        frameMax: 1920,
        scale: 2.0,
      );
      expect(panAtBorder, 0.0);
    });
  });

  test('PeerThumbnailStore.deviceKeyForId matches Rust wallpaper_sync SHA-256 key', () {
    final k1 = PeerThumbnailStore.deviceKeyForId('123 456 789');
    final k2 = PeerThumbnailStore.deviceKeyForId('123456789');
    expect(k1, k2);
    expect(k1.length, 64);
    expect(PeerThumbnailStore.wallpaperUrlForId('123 456 789'), isEmpty);
  });
}
