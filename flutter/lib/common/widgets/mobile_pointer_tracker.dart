import 'dart:ui';

class _TrackedPointer {
  Offset position;
  int lastSeenMs;

  _TrackedPointer(this.position, this.lastSeenMs);
}

class MobileRawPointerMoveResult {
  final Offset delta;
  final bool justStartedMoving;

  const MobileRawPointerMoveResult({
    required this.delta,
    required this.justStartedMoving,
  });
}

/// Resilient single-finger pointer tracker for mobile pointer mode.
///
/// Prevents mid-control mouse dropouts caused by:
/// 1. Ghost/leaked pointers when Android/Flutter drops a `PointerUp`/`PointerCancel`
///    (auto-prunes stale pointers after [staleTimeoutMs]).
/// 2. Accidental palm/edge 2nd-finger brush during single-finger dragging
///    (resumes tracking cleanly after [multiTouchRecoverGraceMs] once back to 1 finger).
/// 3. Missed `PointerDown` events after overlay/orientation rebuild or edge-inward swipe
///    (auto-adopts a live `down == true` pointer on `PointerMove`).
class MobileRawPointerTracker {
  final double startSlop;
  final double longPressDriftTolerance;
  final int staleTimeoutMs;
  final int multiTouchRecoverGraceMs;
  final int prevMoveClickWindowMs;

  final Map<int, _TrackedPointer> _pointers = <int, _TrackedPointer>{};
  int? _primaryPointer;
  Offset? _primaryDownPos;
  bool _multiTouchActive = false;
  int _lastMultiTouchEndMs = 0;
  bool _movedInCurrentGesture = false;
  bool _prevGestureMoved = false;
  double _maxDistanceFromDown = 0.0;
  int _lastMoveEndMs = 0;

  MobileRawPointerTracker({
    this.startSlop = 4.0,
    this.longPressDriftTolerance = 18.0,
    this.staleTimeoutMs = 1200,
    this.multiTouchRecoverGraceMs = 90,
    this.prevMoveClickWindowMs = 350,
  });

  int get activeCount => _pointers.length;
  int? get primaryPointer => _primaryPointer;
  Offset? get primaryPosition =>
      _primaryPointer != null ? _pointers[_primaryPointer]?.position : null;
  bool get movedInCurrentGesture => _movedInCurrentGesture;
  bool get prevGestureMoved => _prevGestureMoved;
  bool get isMultiTouchActive => _multiTouchActive;
  double get maxDistanceFromDown => _maxDistanceFromDown;
  bool get canTriggerLongPress =>
      !_multiTouchActive && _maxDistanceFromDown <= longPressDriftTolerance;

  void consumePrevGestureMoved() {
    _prevGestureMoved = false;
  }

  void reset() {
    _pointers.clear();
    _primaryPointer = null;
    _primaryDownPos = null;
    _multiTouchActive = false;
    _lastMultiTouchEndMs = 0;
    _movedInCurrentGesture = false;
    _prevGestureMoved = false;
    _maxDistanceFromDown = 0.0;
  }

  void _pruneStalePointers(int nowMs, {int? keepPointer}) {
    final staleIds = <int>[];
    _pointers.forEach((id, info) {
      if (id != keepPointer && (nowMs - info.lastSeenMs) > staleTimeoutMs) {
        staleIds.add(id);
      }
    });
    for (final id in staleIds) {
      _pointers.remove(id);
      if (_primaryPointer == id) {
        _primaryPointer = null;
        _primaryDownPos = null;
      }
    }
    if (_pointers.length <= 1 && _multiTouchActive) {
      _multiTouchActive = false;
      _lastMultiTouchEndMs = nowMs;
    }
  }

  void onPointerDown(int pointer, Offset localPosition, int nowMs) {
    _pruneStalePointers(nowMs, keepPointer: pointer);
    _pointers[pointer] = _TrackedPointer(localPosition, nowMs);
    if (_pointers.length == 1) {
      _prevGestureMoved = _movedInCurrentGesture &&
          (nowMs - _lastMoveEndMs) < prevMoveClickWindowMs;
      _primaryPointer = pointer;
      _primaryDownPos = localPosition;
      _multiTouchActive = false;
      _movedInCurrentGesture = false;
      _maxDistanceFromDown = 0.0;
    } else {
      _multiTouchActive = true;
      _primaryPointer = null;
      _primaryDownPos = null;
      _maxDistanceFromDown = double.infinity;
    }
  }

  /// Processes a touch move event and returns the cursor delta if single-finger
  /// pointer movement should be applied, or `null` otherwise.
  MobileRawPointerMoveResult? onPointerMove({
    required int pointer,
    required Offset localPosition,
    required bool isDown,
    required int nowMs,
  }) {
    _pruneStalePointers(nowMs, keepPointer: pointer);

    var tracked = _pointers[pointer];
    if (tracked == null) {
      if (!isDown) return null;
      // Auto-adopt live moving finger if PointerDown was missed (e.g. widget
      // remount, overlay dismissal, or edge-inward swipe).
      if (_pointers.isEmpty) {
        _pointers[pointer] = _TrackedPointer(localPosition, nowMs);
        _primaryPointer = pointer;
        _primaryDownPos = localPosition;
        _multiTouchActive = false;
        _movedInCurrentGesture = false;
        _maxDistanceFromDown = 0.0;
        return null;
      }
      _pointers[pointer] = _TrackedPointer(localPosition, nowMs);
      _multiTouchActive = true;
      _primaryPointer = null;
      _primaryDownPos = null;
      _maxDistanceFromDown = double.infinity;
      return null;
    }

    final prevPos = tracked.position;
    tracked.position = localPosition;
    tracked.lastSeenMs = nowMs;

    if (_pointers.length != 1) {
      _multiTouchActive = true;
      _primaryPointer = null;
      return null;
    }

    if (_multiTouchActive) {
      _multiTouchActive = false;
      _lastMultiTouchEndMs = nowMs;
      return null;
    }

    // If a 2nd accidental finger/palm lifted while this finger remained on screen,
    // wait a short grace period (avoiding pinch-end tail jitter) then seamlessly
    // re-anchor this remaining finger with zero jump.
    if (_primaryPointer != pointer) {
      if ((nowMs - _lastMultiTouchEndMs) < multiTouchRecoverGraceMs) {
        return null;
      }
      _primaryPointer = pointer;
      _primaryDownPos = localPosition;
      _movedInCurrentGesture = true;
      return null;
    }

    final downPos = _primaryDownPos ?? prevPos;
    final distFromDown = (localPosition - downPos).distance;
    if (distFromDown > _maxDistanceFromDown) {
      _maxDistanceFromDown = distFromDown;
    }

    if (!_movedInCurrentGesture) {
      if (distFromDown < startSlop) {
        return null;
      }
      _movedInCurrentGesture = true;
      final delta = localPosition - downPos;
      if (delta == Offset.zero) return null;
      return MobileRawPointerMoveResult(delta: delta, justStartedMoving: true);
    }

    final delta = localPosition - prevPos;
    if (delta == Offset.zero) return null;
    return MobileRawPointerMoveResult(delta: delta, justStartedMoving: false);
  }

  /// Removes a lifted/cancelled pointer. Returns `true` when all pointers are up.
  bool onPointerEnd(int pointer, int nowMs) {
    _pointers.remove(pointer);
    _pruneStalePointers(nowMs);
    if (_primaryPointer == pointer) {
      _primaryPointer = null;
      _primaryDownPos = null;
    }
    if (_pointers.length == 1 && _multiTouchActive) {
      _multiTouchActive = false;
      _lastMultiTouchEndMs = nowMs;
    }
    if (_pointers.isEmpty) {
      if (_movedInCurrentGesture) {
        _lastMoveEndMs = nowMs;
      }
      _primaryPointer = null;
      _primaryDownPos = null;
      _multiTouchActive = false;
      return true;
    }
    return false;
  }
}
