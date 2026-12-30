import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';

import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/input_model.dart';

import './gestures.dart';
import './mobile_pointer_tracker.dart';

class RawKeyFocusScope extends StatelessWidget {
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final InputModel inputModel;
  final Widget child;

  RawKeyFocusScope({
    this.focusNode,
    this.onFocusChange,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // https://github.com/flutter/flutter/issues/154053
    final useRawKeyEvents = isLinux && !isWeb;
    // FIXME: On Windows, `AltGr` will generate `Alt` and `Control` key events,
    // while `Alt` and `Control` are separated key events for en-US input method.
    return FocusScope(
        autofocus: true,
        child: Focus(
            autofocus: true,
            canRequestFocus: true,
            focusNode: focusNode,
            onFocusChange: onFocusChange,
            onKey: useRawKeyEvents
                ? (FocusNode data, RawKeyEvent event) =>
                    inputModel.handleRawKeyEvent(event)
                : null,
            onKeyEvent: useRawKeyEvents
                ? null
                : (FocusNode node, KeyEvent event) =>
                    inputModel.handleKeyEvent(event),
            child: child));
  }
}

// For virtual mouse when using the mouse mode on mobile.
// Special hold-drag mode: one finger holds a button (left/right button), another finger pans.
// This flag is to override the scale gesture to a pan gesture.
bool isSpecialHoldDragActive = false;
// Cache the last focal point to calculate deltas in special hold-drag mode.
Offset _lastSpecialHoldDragFocalPoint = Offset.zero;

class RawTouchGestureDetectorRegion extends StatefulWidget {
  final Widget child;
  final FFI ffi;
  final bool isCamera;
  final VoidCallback? onMobileRemoteTap;
  late final InputModel inputModel = ffi.inputModel;
  late final FfiModel ffiModel = ffi.ffiModel;

  RawTouchGestureDetectorRegion({
    required this.child,
    required this.ffi,
    this.isCamera = false,
    this.onMobileRemoteTap,
  });

  @override
  State<RawTouchGestureDetectorRegion> createState() =>
      _RawTouchGestureDetectorRegionState();
}

/// UU-aligned mobile/touch gesture model:
/// - LongPress (300ms) -> left-button hold & drag (both mouseMode & touchMode), NEVER right click.
/// - Two-finger tap -> right click (both mouseMode & touchMode).
/// - touchMode:
///     OneFingerTap -> move & left click
///     OneFingerPan -> move & left drag
///     LongPress (300ms) + Move -> move & left hold drag
///     TwoFingerTap -> move to first finger & right click
/// - mouseMode:
///     OneFingerTap -> left click at cursor
///     OneFingerPan -> move cursor
///     LongPress (300ms) + Move -> left hold drag at cursor
///     HoldDrag (double-tap hold) -> left hold drag at cursor
///     TwoFingerTap -> right click at cursor
class _RawTouchGestureDetectorRegionState
    extends State<RawTouchGestureDetectorRegion> with WidgetsBindingObserver {
  static const Duration _kUuLongPressDragDuration = Duration(milliseconds: 300);

  Offset _cacheLongPressPosition = Offset(0, 0);
  // Timestamp of the last long press event.
  int _cacheLongPressPositionTs = 0;
  double _mouseScrollIntegral = 0; // mouse scroll speed controller
  double _scale = 1;

  // Workaround tap down event when two fingers are used to scale(mobile)
  TapDownDetails? _lastTapDownDetails;

  PointerDeviceKind? lastDeviceKind;

  // For touch mode, onDoubleTap
  // `onDoubleTap()` does not provide the position of the tap event.
  Offset _lastPosOfDoubleTapDown = Offset.zero;
  bool _touchModePanStarted = false;
  bool _holdDragPressed = false;
  bool _longPressLeftDragActive = false;
  int? _longPressPointerId;
  int _longPressGeneration = 0;
  Offset? _lastLongPressMovePos;
  Offset _doubleFinerTapPosition = Offset.zero;

  // Resilient zero-slop raw single-finger pointer tracker for mobile pointer mode.
  // Eliminates ScaleGestureRecognizer's 18dp deadzone and arena lag while
  // self-healing stale pointers, accidental palm brushes, and missed PointerDown.
  final MobileRawPointerTracker _rawPointerTracker =
      MobileRawPointerTracker(startSlop: 4.0);

  // For mouse mode, we need to block the events when the cursor is in a blocked area.
  // So we need to cache the last tap down position.
  Offset? _lastTapDownPositionForMouseMode;
  // Cache global position for onTap (which lacks position info).
  Offset? _lastTapDownGlobalPosition;

  FFI get ffi => widget.ffi;
  FfiModel get ffiModel => widget.ffiModel;
  InputModel get inputModel => widget.inputModel;
  bool get handleTouch => (isDesktop || isWebDesktop) || ffiModel.touchMode;
  SessionID get sessionId => ffi.sessionId;
  bool get canvasLocked => isMobile && ffi.canvasModel.locked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _releaseStuckDragStates() {
    // Always invalidate any in-flight async onLongPressStart so a late `move`
    // completion cannot press left-down or trap `_longPressLeftDragActive`
    // after the finger has already lifted or cancelled.
    _longPressGeneration++;
    _longPressPointerId = null;
    _lastLongPressMovePos = null;
    if (_longPressLeftDragActive) {
      _longPressLeftDragActive = false;
      if (!inputModel.relativeMouseMode.value) {
        inputModel.sendMouse('up', MouseButtons.left);
      }
    }
    if (_holdDragPressed) {
      _holdDragPressed = false;
      if (!inputModel.relativeMouseMode.value) {
        inputModel.sendMouse('up', MouseButtons.left);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      _rawPointerTracker.reset();
      _releaseStuckDragStates();
      ffi.cursorModel.blockEvents = false;
      isSpecialHoldDragActive = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rawPointerTracker.reset();
    _releaseStuckDragStates();
    super.dispose();
  }

  void _onRawPointerDown(PointerDownEvent e) {
    if (!kTouchBasedDeviceKinds.contains(e.kind)) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _rawPointerTracker.onPointerDown(e.pointer, e.localPosition, nowMs);
  }

  void _onRawPointerMove(BuildContext context, PointerMoveEvent e) {
    if (!kTouchBasedDeviceKinds.contains(e.kind)) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final result = _rawPointerTracker.onPointerMove(
      pointer: e.pointer,
      localPosition: e.localPosition,
      isDown: e.down,
      nowMs: nowMs,
    );
    if (!isMobile || handleTouch || inputModel.isViewOnly) return;
    if (result == null) return;
    if (_holdDragPressed || isSpecialHoldDragActive) {
      return;
    }
    // In mobile pointer mode, drive BOTH normal movement and long-press
    // left-drag movement from the raw pointer listener so dragging after a
    // long press never freezes and has zero jump from pre-300ms thumb wobble.
    // Self-heal if a stale long-press flag belonged to a different pointer.
    if (_longPressLeftDragActive &&
        _longPressPointerId != null &&
        e.pointer != _longPressPointerId) {
      _releaseStuckDragStates();
    }
    if (ffi.cursorModel.shouldBlock(e.localPosition.dx, e.localPosition.dy)) {
      return;
    }
    if (result.justStartedMoving) {
      final offset = ffi.cursorModel.offset;
      final visible = ffi.cursorModel.getVisibleRect().inflate(1);
      final size = MediaQueryData.fromView(View.of(context)).size;
      if (!visible.contains(Offset(offset.dx, offset.dy))) {
        ffi.cursorModel.move(size.width / 2, size.height / 2);
      }
    }
    if (inputModel.relativeMouseMode.value) {
      inputModel.sendMobileRelativeMouseMove(result.delta.dx, result.delta.dy);
    } else {
      ffi.cursorModel.updatePan(result.delta, e.localPosition, false);
    }
  }

  void _onRawPointerEnd(PointerEvent e) {
    if (!kTouchBasedDeviceKinds.contains(e.kind)) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final allUp = _rawPointerTracker.onPointerEnd(e.pointer, nowMs);
    if (allUp) {
      // Self-heal invariant: once all fingers have left the screen, neither
      // long-press drag nor hold-drag can remain active.
      _releaseStuckDragStates();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onRawPointerDown,
      onPointerMove: (e) => _onRawPointerMove(context, e),
      onPointerUp: _onRawPointerEnd,
      onPointerCancel: _onRawPointerEnd,
      child: RawGestureDetector(
        child: widget.child,
        gestures: makeGestures(context),
      ),
    );
  }

  bool isNotTouchBasedDevice() {
    return !kTouchBasedDeviceKinds.contains(lastDeviceKind);
  }

  // Mobile, mouse mode.
  // Check if should block the mouse tap event (`_lastTapDownPositionForMouseMode`).
  bool shouldBlockMouseModeEvent() {
    return _lastTapDownPositionForMouseMode != null &&
        ffi.cursorModel.shouldBlock(_lastTapDownPositionForMouseMode!.dx,
            _lastTapDownPositionForMouseMode!.dy);
  }

  onTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    _lastTapDownGlobalPosition = d.globalPosition;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      // Desktop or mobile "Touch mode"
      _lastTapDownDetails = d;
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onTapUp(TapUpDetails d) async {
    final TapDownDetails? lastTapDownDetails = _lastTapDownDetails;
    _lastTapDownDetails = null;
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    // Filter duplicate touch tap events on iOS (Magic Mouse issue).
    if (inputModel.shouldIgnoreTouchTap(d.globalPosition)) {
      return;
    }
    if (handleTouch) {
      final isMoved =
          await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
      if (isMoved) {
        // If pan already handled 'down', don't send it again.
        if (lastTapDownDetails != null && !_touchModePanStarted) {
          await inputModel.tapDown(MouseButtons.left);
        }
        await inputModel.tapUp(MouseButtons.left);
        if (isMobile) {
          widget.onMobileRemoteTap?.call();
        }
      }
    }
  }

  onTap() async {
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    // Filter duplicate touch tap events on iOS (Magic Mouse issue).
    final lastPos = _lastTapDownGlobalPosition;
    if (lastPos != null && inputModel.shouldIgnoreTouchTap(lastPos)) {
      return;
    }
    if (!handleTouch) {
      // If the user moved the pointer (even a small 5-17dp fine-aiming slide),
      // suppress accidental click on finger lift.
      if (isMobile && _rawPointerTracker.movedInCurrentGesture) {
        return;
      }
      // Cannot use `_lastTapDownDetails` because Flutter calls `onTapUp` before `onTap`, clearing the cached details.
      // Using `_lastTapDownPositionForMouseMode` instead.
      if (shouldBlockMouseModeEvent()) {
        return;
      }
      // Mobile, "Mouse mode"
      await inputModel.tap(MouseButtons.left);
      if (isMobile) {
        widget.onMobileRemoteTap?.call();
      }
    }
  }

  onDoubleTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onDoubleTap() async {
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (ffiModel.touchMode && ffi.cursorModel.lastIsBlocked) {
      return;
    }
    if (handleTouch &&
        !ffi.cursorModel.isInRemoteRect(_lastPosOfDoubleTapDown)) {
      return;
    }
    // Check if the position is in a blocked area when using the mouse mode.
    if (!handleTouch) {
      if (isMobile && _rawPointerTracker.movedInCurrentGesture) {
        return;
      }
      if (shouldBlockMouseModeEvent()) {
        return;
      }
      if (isMobile && _rawPointerTracker.prevGestureMoved) {
        // Previous gesture was a small fine-aiming pointer slide (< 18dp), so this
        // tap is actually a single click after aiming, not a double click.
        _rawPointerTracker.consumePrevGestureMoved();
        await inputModel.tap(MouseButtons.left);
        widget.onMobileRemoteTap?.call();
        return;
      }
    }
    await inputModel.tap(MouseButtons.left);
    await inputModel.tap(MouseButtons.left);
  }

  onLongPressDown(LongPressDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      _cacheLongPressPosition = d.localPosition;
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }
      _cacheLongPressPositionTs = DateTime.now().millisecondsSinceEpoch;
      if (ffiModel.isPeerMobile) {
        await ffi.cursorModel
            .move(_cacheLongPressPosition.dx, _cacheLongPressPosition.dy);
        await inputModel.tapDown(MouseButtons.left);
      }
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onLongPressUp() async {
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (ffiModel.isPeerMobile && handleTouch) {
      await inputModel.tapUp(MouseButtons.left);
    } else {
      await _endLongPressLeftDrag();
    }
  }

  Future<void> _endLongPressLeftDrag() async {
    _longPressGeneration++;
    _longPressPointerId = null;
    _lastLongPressMovePos = null;
    if (!_longPressLeftDragActive) {
      return;
    }
    _longPressLeftDragActive = false;
    if (!inputModel.relativeMouseMode.value) {
      await inputModel.sendMouse('up', MouseButtons.left);
    }
  }

  bool _isLongPressStillValid(int token) {
    if (!mounted || token != _longPressGeneration) {
      return false;
    }
    if (isMobile &&
        (_rawPointerTracker.primaryPointer == null ||
            _rawPointerTracker.isMultiTouchActive)) {
      return false;
    }
    return true;
  }

  // UU operation logic: 300ms long press enters left-button hold & drag (never right click).
  onLongPressStart(BuildContext context, LongPressStartDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (ffiModel.isPeerMobile) {
      // Peer mobile already handled left-down in onLongPressDown.
      return;
    }
    if (isSpecialHoldDragActive || _holdDragPressed) {
      return;
    }
    if (isMobile && !handleTouch && !_rawPointerTracker.canTriggerLongPress) {
      // Finger drifted beyond touch slop (18dp) or multi-touch became active.
      return;
    }
    if (!inputModel.keyboardPerm ||
        inputModel.isViewCamera ||
        inputModel.isViewOnly) {
      return;
    }
    final token = ++_longPressGeneration;
    if (!_isLongPressStillValid(token)) {
      return;
    }
    if (handleTouch) {
      if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
        return;
      }
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }
      final isMoved =
          await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
      if (!isMoved || !_isLongPressStillValid(token)) {
        return;
      }
      _longPressLeftDragActive = true;
      _longPressPointerId = _rawPointerTracker.primaryPointer;
      _lastLongPressMovePos =
          _rawPointerTracker.primaryPosition ?? d.localPosition;
      if (isMobile) {
        HapticFeedback.selectionClick();
      }
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('down', MouseButtons.left);
      }
    } else {
      if (shouldBlockMouseModeEvent()) {
        return;
      }
      final offset = ffi.cursorModel.offset;
      final visible = ffi.cursorModel.getVisibleRect().inflate(1);
      final size = MediaQueryData.fromView(View.of(context)).size;
      if (!visible.contains(Offset(offset.dx, offset.dy))) {
        await ffi.cursorModel.move(size.width / 2, size.height / 2);
        if (!_isLongPressStillValid(token)) {
          return;
        }
      }
      _longPressLeftDragActive = true;
      _longPressPointerId = _rawPointerTracker.primaryPointer;
      _lastLongPressMovePos =
          _rawPointerTracker.primaryPosition ?? d.localPosition;
      if (isMobile) {
        HapticFeedback.selectionClick();
      }
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('down', MouseButtons.left);
      }
    }
  }

  onLongPressMoveUpdate(LongPressMoveUpdateDetails d) async {
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (ffiModel.isPeerMobile) {
      if (handleTouch) {
        if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
          return;
        }
        await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
      }
      return;
    }
    if (!_longPressLeftDragActive) {
      return;
    }
    // Mobile pointer mode drags are driven directly by `_onRawPointerMove`
    // to prevent double deltas, stale-anchor jumps, and frozen cursors.
    if (isMobile && !handleTouch) {
      return;
    }
    final prev = _lastLongPressMovePos ?? d.localPosition;
    final delta = d.localPosition - prev;
    _lastLongPressMovePos = d.localPosition;
    if (delta == Offset.zero) {
      return;
    }
    if (handleTouch) {
      if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
        return;
      }
      if (inputModel.relativeMouseMode.value) {
        await inputModel.sendMobileRelativeMouseMove(delta.dx, delta.dy);
      } else {
        await ffi.cursorModel.updatePan(delta, d.localPosition, true);
      }
    } else {
      if (inputModel.relativeMouseMode.value) {
        await inputModel.sendMobileRelativeMouseMove(delta.dx, delta.dy);
      } else {
        await ffi.cursorModel.updatePan(delta, d.localPosition, false);
      }
    }
  }

  onLongPressEnd(LongPressEndDetails d) async {
    await _endLongPressLeftDrag();
  }

  onLongPressCancel() async {
    await _endLongPressLeftDrag();
  }

  onDoubleFinerTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    _doubleFinerTapPosition = d.localPosition;
  }

  onDoubleFinerTap(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (!inputModel.keyboardPerm ||
        inputModel.isViewCamera ||
        inputModel.isViewOnly) {
      return;
    }
    await _endLongPressLeftDrag();

    final tapPos = d.localPosition != Offset.zero
        ? d.localPosition
        : _doubleFinerTapPosition;

    if (handleTouch) {
      // UU touch_mode right click (TOUCH_TAP): move cursor to first finger tap position & right click.
      if (!ffi.cursorModel.isInRemoteRect(tapPos)) {
        return;
      }
      if (ffi.cursorModel.shouldBlock(tapPos.dx, tapPos.dy)) {
        return;
      }
      final isMoved = await ffi.cursorModel.move(tapPos.dx, tapPos.dy);
      if (!isMoved) {
        return;
      }
      await inputModel.tap(MouseButtons.right);
    } else {
      // UU pointer_mode right click (SIMPLE_TAP): right click at current pointer position.
      if (ffi.cursorModel.shouldBlock(tapPos.dx, tapPos.dy)) {
        return;
      }
      await inputModel.tap(MouseButtons.right);
    }
  }

  onHoldDragStart(DragStartDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    final mobile = isWeb ? !isWebDesktop : isMobile;
    if (mobile && !ffiModel.touchMode) {
      // Mobile pointer mode already provides 300ms long-press drag and floating
      // left-button hold; prevent tap-then-slide from hijacking cursor movement.
      if (isMobile) return;
      if (isSpecialHoldDragActive || _longPressLeftDragActive) return;
      if (!inputModel.keyboardPerm ||
          inputModel.isViewCamera ||
          inputModel.isViewOnly) return;
      _holdDragPressed = true;
      await inputModel.sendMouse('down', MouseButtons.left);
    }
  }

  onHoldDragUpdate(DragUpdateDetails d) async {
    if (isNotTouchBasedDevice() || inputModel.isViewOnly) {
      return;
    }
    if (!handleTouch) {
      if (isSpecialHoldDragActive) return;
      await ffi.cursorModel.updatePan(d.delta, d.localPosition, handleTouch);
    }
  }

  Future<void> onHoldDragEnd([DragEndDetails? details]) async {
    // The recognizer also cancels rejected gestures that never started a drag.
    if (!_holdDragPressed) return;
    _holdDragPressed = false;
    await inputModel.sendMouse('up', MouseButtons.left);
  }

  onOneFingerPanStart(BuildContext context, DragStartDetails d) async {
    final TapDownDetails? lastTapDownDetails = _lastTapDownDetails;
    _lastTapDownDetails = null;
    lastDeviceKind = d.kind ?? lastDeviceKind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (inputModel.isViewOnly) {
      if (isMobile) {
        ffi.canvasModel.cancelSnapBack();
      }
      return;
    }
    if (handleTouch) {
      if (lastTapDownDetails != null) {
        await ffi.cursorModel.move(lastTapDownDetails.localPosition.dx,
            lastTapDownDetails.localPosition.dy);
      }
      if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
        return;
      }
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }

      _touchModePanStarted = true;
      if (isDesktop || isWebDesktop) {
        ffi.cursorModel.trySetRemoteWindowCoords();
      }

      // Workaround for the issue that the first pan event is sent a long time after the start event.
      // If the time interval between the start event and the first pan event is less than 500ms,
      // we consider to use the long press position as the start position.
      //
      // TODO: We should find a better way to send the first pan event as soon as possible.
      if (DateTime.now().millisecondsSinceEpoch - _cacheLongPressPositionTs <
          500) {
        await ffi.cursorModel
            .move(_cacheLongPressPosition.dx, _cacheLongPressPosition.dy);
      }
      // In relative mouse mode, skip mouse down - only send movement via sendMobileRelativeMouseMove
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('down', MouseButtons.left);
      }
      await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
    } else {
      // Mobile pointer mode 1-finger movement is driven directly by the zero-slop
      // raw Listener so cursor tracking has 0ms latency and no 18dp deadzone.
      if (isMobile) {
        return;
      }
      final offset = ffi.cursorModel.offset;
      final cursorX = offset.dx;
      final cursorY = offset.dy;
      final visible =
          ffi.cursorModel.getVisibleRect().inflate(1); // extend edges
      final size = MediaQueryData.fromView(View.of(context)).size;
      if (!visible.contains(Offset(cursorX, cursorY))) {
        await ffi.cursorModel.move(size.width / 2, size.height / 2);
      }
    }
  }

  onOneFingerPanUpdate(DragUpdateDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (inputModel.isViewOnly) {
      if (isMobile && !canvasLocked) {
        ffi.canvasModel.panX(d.delta.dx);
        ffi.canvasModel.panY(d.delta.dy);
      }
      return;
    }
    if (isMobile && !handleTouch) {
      return;
    }
    if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
      return;
    }
    if (handleTouch && !_touchModePanStarted) {
      return;
    }
    // In relative mouse mode, send delta directly without position tracking.
    if (inputModel.relativeMouseMode.value) {
      await inputModel.sendMobileRelativeMouseMove(d.delta.dx, d.delta.dy);
    } else {
      await ffi.cursorModel.updatePan(d.delta, d.localPosition, handleTouch);
    }
  }

  onOneFingerPanEnd(DragEndDetails d) async {
    _touchModePanStarted = false;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (inputModel.isViewOnly) {
      if (isMobile && !canvasLocked) {
        ffi.canvasModel.snapBackIfNeeded();
      }
      return;
    }
    if (isDesktop || isWebDesktop) {
      ffi.cursorModel.clearRemoteWindowCoords();
    }
    if (handleTouch) {
      // In relative mouse mode, skip mouse up - matches the skipped mouse down in onOneFingerPanStart
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('up', MouseButtons.left);
      }
    }
  }

  // Reset `_touchModePanStarted` if the one-finger pan gesture is cancelled
  // or rejected by the gesture arena. Without this, the flag can remain
  // stuck in the "started" state and cause issues such as the Magic Mouse
  // double-click problem on iPad with magic mouse.
  onOneFingerPanCancel() {
    _touchModePanStarted = false;
  }

  // scale + pan event
  onTwoFingerScaleStart(ScaleStartDetails d) {
    _lastTapDownDetails = null;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (isMobile) {
      ffi.canvasModel.cancelSnapBack();
    }
    if (isSpecialHoldDragActive) {
      // Initialize the last focal point to calculate deltas manually.
      _lastSpecialHoldDragFocalPoint = d.focalPoint;
    }
  }

  onTwoFingerScaleUpdate(ScaleUpdateDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }

    // If in special drag mode, perform a pan instead of a scale.
    if (isSpecialHoldDragActive) {
      // Calculate delta manually to avoid the jumpy behavior.
      final delta = d.focalPoint - _lastSpecialHoldDragFocalPoint;
      _lastSpecialHoldDragFocalPoint = d.focalPoint;
      await ffi.cursorModel.updatePan(delta * 2.0, d.focalPoint, handleTouch);
      return;
    }

    if (canvasLocked) return;

    if ((isDesktop || isWebDesktop)) {
      final scale = ((d.scale - _scale) * 1000).toInt();
      _scale = d.scale;

      if (scale != 0) {
        if (widget.isCamera) return;
        await bind.sessionSendPointer(
            sessionId: sessionId,
            msg: json.encode(
                PointerEventToRust(kPointerEventKindTouch, 'scale', scale)
                    .toJson()));
      }
    } else {
      // mobile
      ffi.canvasModel.updateScale(d.scale / _scale, d.focalPoint);
      _scale = d.scale;
      ffi.canvasModel.panX(d.focalPointDelta.dx);
      ffi.canvasModel.panY(d.focalPointDelta.dy);
    }
  }

  onTwoFingerScaleEnd(ScaleEndDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if ((isDesktop || isWebDesktop)) {
      if (widget.isCamera) return;
      await bind.sessionSendPointer(
          sessionId: sessionId,
          msg: json.encode(
              PointerEventToRust(kPointerEventKindTouch, 'scale', 0).toJson()));
    } else {
      // mobile
      _scale = 1;
      if (!isSpecialHoldDragActive && !canvasLocked) {
        ffi.canvasModel.snapBackIfNeeded();
      }
      // No idea why we need to set the view style to "" here.
      // bind.sessionSetViewStyle(sessionId: sessionId, value: "");
    }
    if (!isSpecialHoldDragActive && !inputModel.isViewOnly) {
      await inputModel.sendMouse('up', MouseButtons.left);
    }
  }

  get onThreeFingerVerticalDragUpdate => ffi.ffiModel.isPeerAndroid
      ? null
      : (d) {
          if (inputModel.isViewOnly) return;
          _mouseScrollIntegral += d.delta.dy / 4;
          if (_mouseScrollIntegral > 1) {
            inputModel.scroll(1);
            _mouseScrollIntegral = 0;
          } else if (_mouseScrollIntegral < -1) {
            inputModel.scroll(-1);
            _mouseScrollIntegral = 0;
          }
        };

  makeGestures(BuildContext context) {
    return <Type, GestureRecognizerFactory>{
      // Official
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(), (instance) {
        instance
          ..onTapDown = onTapDown
          ..onTapUp = onTapUp
          ..onTap = onTap;
      }),
      DoubleTapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
              () => DoubleTapGestureRecognizer(), (instance) {
        instance
          ..onDoubleTapDown = onDoubleTapDown
          ..onDoubleTap = onDoubleTap;
      }),
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                  duration: _kUuLongPressDragDuration), (instance) {
        instance
          ..onLongPressDown = onLongPressDown
          ..onLongPressStart =
              (LongPressStartDetails d) => onLongPressStart(context, d)
          ..onLongPressUp = onLongPressUp
          ..onLongPressEnd = onLongPressEnd
          ..onLongPressCancel = onLongPressCancel
          ..onLongPressMoveUpdate = onLongPressMoveUpdate;
      }),
      // Customized
      HoldTapMoveGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<HoldTapMoveGestureRecognizer>(
              () => HoldTapMoveGestureRecognizer(),
              (instance) => instance
                ..onHoldDragStart = onHoldDragStart
                ..onHoldDragUpdate = onHoldDragUpdate
                ..onHoldDragCancel = onHoldDragEnd
                ..onHoldDragEnd = onHoldDragEnd),
      DoubleFinerTapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(), (instance) {
        instance
          ..onDoubleFinerTap = onDoubleFinerTap
          ..onDoubleFinerTapDown = onDoubleFinerTapDown;
      }),
      CustomTouchGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<CustomTouchGestureRecognizer>(
              () => CustomTouchGestureRecognizer(), (instance) {
        instance.onOneFingerPanStart =
            (DragStartDetails d) => onOneFingerPanStart(context, d);
        instance
          ..onOneFingerPanUpdate = onOneFingerPanUpdate
          ..onOneFingerPanEnd = onOneFingerPanEnd
          ..onOneFingerPanCancel = onOneFingerPanCancel
          ..onTwoFingerScaleStart = onTwoFingerScaleStart
          ..onTwoFingerScaleUpdate = onTwoFingerScaleUpdate
          ..onTwoFingerScaleEnd = onTwoFingerScaleEnd
          ..onThreeFingerVerticalDragUpdate = onThreeFingerVerticalDragUpdate;
      }),
    };
  }
}

class RawPointerMouseRegion extends StatelessWidget {
  final InputModel inputModel;
  final Widget child;
  final MouseCursor? cursor;
  final PointerEnterEventListener? onEnter;
  final PointerExitEventListener? onExit;
  final PointerDownEventListener? onPointerDown;
  final PointerUpEventListener? onPointerUp;

  RawPointerMouseRegion({
    this.onEnter,
    this.onExit,
    this.cursor,
    this.onPointerDown,
    this.onPointerUp,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerHover: inputModel.onPointHoverImage,
      onPointerDown: (evt) {
        onPointerDown?.call(evt);
        inputModel.onPointDownImage(evt);
      },
      onPointerUp: (evt) {
        onPointerUp?.call(evt);
        inputModel.onPointUpImage(evt);
      },
      onPointerMove: inputModel.onPointMoveImage,
      onPointerSignal: inputModel.onPointerSignalImage,
      onPointerPanZoomStart: inputModel.onPointerPanZoomStart,
      onPointerPanZoomUpdate: inputModel.onPointerPanZoomUpdate,
      onPointerPanZoomEnd: inputModel.onPointerPanZoomEnd,
      child: MouseRegion(
        cursor: inputModel.isViewOnly
            ? MouseCursor.defer
            : (cursor ?? MouseCursor.defer),
        onEnter: onEnter,
        onExit: onExit,
        child: child,
      ),
    );
  }
}

class CameraRawPointerMouseRegion extends StatelessWidget {
  final InputModel inputModel;
  final Widget child;
  final PointerEnterEventListener? onEnter;
  final PointerExitEventListener? onExit;
  final PointerDownEventListener? onPointerDown;
  final PointerUpEventListener? onPointerUp;

  CameraRawPointerMouseRegion({
    this.onEnter,
    this.onExit,
    this.onPointerDown,
    this.onPointerUp,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerHover: (evt) {
        final offset = evt.position;
        double x = offset.dx;
        double y = max(0.0, offset.dy);
        inputModel.handlePointerDevicePos(
            kPointerEventKindMouse, x, y, true, kMouseEventTypeDefault);
      },
      onPointerDown: (evt) {
        onPointerDown?.call(evt);
      },
      onPointerUp: (evt) {
        onPointerUp?.call(evt);
      },
      child: MouseRegion(
        cursor: MouseCursor.defer,
        onEnter: onEnter,
        onExit: onExit,
        child: child,
      ),
    );
  }
}
