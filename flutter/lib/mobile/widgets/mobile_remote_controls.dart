import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/shared_state.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/toolbar.dart';
import '../../consts.dart';
import '../../models/input_model.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../../models/remote_shortcuts.dart';

enum MobileKeyboardTab { ime, shortcuts, pcKeyboard }

enum _DrawerSubPage { root, display, security, peripherals, more, systemActions }

const Color _kAccentBlue = Color(0xFF2B6EF6);
const Color _kDrawerBg = Color(0xEB1A1D24);
const Color _kRailBg = Color(0xF512151B);
const Color _kCardBg = Color(0xFF2C303A);
const Color _kCardAltBg = Color(0xFF393E4B);
const Color _kKeyboardBg = Color(0xF21B1E26);
const Color _kKeyCapBg = Color(0xFF333742);
const Color _kKeyCapDimBg = Color(0xFF292D37);

const String _kOptionCustomShortcuts = 'mobile-custom-shortcuts-v1';

/// Optional top-left translucent live latency & FPS capsule (hidden by default to match
/// clean immersive remote view; toggled from More -> Network Status).
class MobileLatencyPill extends StatelessWidget {
  final FFI ffi;
  final VoidCallback onTap;

  const MobileLatencyPill({
    Key? key,
    required this.ffi,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
    return ChangeNotifierProvider.value(
      value: ffi.qualityMonitorModel,
      child: Consumer<QualityMonitorModel>(
        builder: (context, qModel, _) {
          final delay = qModel.data.delay;
          final fps = qModel.data.fps;
          final parts = <String>[
            lowLatency ? '低延迟' : '标准',
            if (fps != null && fps.isNotEmpty) '${fps}fps',
            if (delay != null && delay.isNotEmpty) '${delay}ms',
          ];
          return GestureDetector(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xC814171F),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: lowLatency
                      ? const Color(0xFF22C55E).withOpacity(0.7)
                      : Colors.white24,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6.5,
                    height: 6.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color:
                          lowLatency ? const Color(0xFF22C55E) : Colors.amber,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    parts.join(' · '),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Top-right unobtrusive dark translucent circular settings orb (dual-slider icon),
/// draggable and edge-snapping, matching the real Android 4.52.0 live remote overlay.
class MobileFloatingBall extends StatefulWidget {
  final FFI ffi;
  final bool keyboardOpen;
  final bool gameOverlayOpen;
  final VoidCallback onOpenControlCenter;

  const MobileFloatingBall({
    Key? key,
    required this.ffi,
    required this.keyboardOpen,
    required this.gameOverlayOpen,
    required this.onOpenControlCenter,
  }) : super(key: key);

  @override
  State<MobileFloatingBall> createState() => _MobileFloatingBallState();
}

class _MobileFloatingBallState extends State<MobileFloatingBall> {
  static const double _ballSize = 42.0;
  static const double _edgeMargin = 12.0;

  double? _left;
  double? _top;
  Size? _lastArea;
  bool _snappedRight = true;
  bool _dragging = false;

  void _syncPositionForArea(Size area) {
    final maxLeft =
        (area.width - _ballSize - _edgeMargin).clamp(_edgeMargin, 9999.0);
    final maxTop = (area.height - _ballSize - 18.0).clamp(10.0, 9999.0);
    if (_left == null || _top == null || _lastArea != area) {
      final prevArea = _lastArea;
      _lastArea = area;
      _left = _snappedRight ? maxLeft : _edgeMargin;
      if (_top == null || prevArea == null || prevArea.height <= 0) {
        _top = 10.0;
      } else {
        final ratio = (_top! / prevArea.height).clamp(0.0, 0.72);
        _top = (area.height * ratio).clamp(10.0, maxTop);
      }
    }
  }

  void _snapToNearestEdge(Size area) {
    final curLeft = _left ?? _edgeMargin;
    final centerX = curLeft + _ballSize / 2;
    _snappedRight = centerX >= area.width / 2;
    final targetLeft = _snappedRight
        ? (area.width - _ballSize - _edgeMargin).clamp(_edgeMargin, 9999.0)
        : _edgeMargin;
    final maxTop = (area.height - _ballSize - 18.0).clamp(10.0, 9999.0);
    setState(() {
      _dragging = false;
      _left = targetLeft;
      _top = (_top ?? 10.0).clamp(10.0, maxTop);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = Size(constraints.maxWidth, constraints.maxHeight);
        if (area.width <= 0 || area.height <= 0) {
          return const SizedBox.shrink();
        }
        _syncPositionForArea(area);
        final maxLeft =
            (area.width - _ballSize - _edgeMargin).clamp(_edgeMargin, 9999.0);
        final maxTop = widget.keyboardOpen
            ? (area.height * 0.28)
                .clamp(10.0, (area.height - _ballSize - 18.0).clamp(10.0, 9999.0))
            : (area.height - _ballSize - 18.0).clamp(10.0, 9999.0);
        final clampedLeft = (_left ?? maxLeft).clamp(_edgeMargin, maxLeft);
        final clampedTop = (_top ?? 10.0).clamp(10.0, maxTop);
        final active = widget.keyboardOpen || widget.gameOverlayOpen;

        return Stack(
          children: [
            AnimatedPositioned(
              duration:
                  _dragging ? Duration.zero : const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              left: clampedLeft,
              top: clampedTop,
              child: GestureDetector(
                onTap: widget.onOpenControlCenter,
                onPanStart: (_) => setState(() => _dragging = true),
                onPanUpdate: (details) {
                  setState(() {
                    _left = (clampedLeft + details.delta.dx)
                        .clamp(_edgeMargin, maxLeft);
                    _top =
                        (clampedTop + details.delta.dy).clamp(10.0, maxTop);
                  });
                },
                onPanEnd: (_) => _snapToNearestEdge(area),
                onPanCancel: () => _snapToNearestEdge(area),
                child: Container(
                  width: _ballSize,
                  height: _ballSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _dragging
                        ? const Color(0xE6252A36)
                        : const Color(0xB8181B22),
                    border: Border.all(
                      color: active
                          ? _kAccentBlue
                          : Colors.white.withOpacity(0.22),
                      width: active ? 1.6 : 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    color: active
                        ? const Color(0xFF93C5FD)
                        : Colors.white.withOpacity(0.88),
                    size: 20,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Floating Mouse Quick Controls:
/// - Touch mode: compact white right-click mouse orb on the right edge (hold/tap for right click).
/// - Mouse pointer mode (when showMouseButtons is enabled): bottom-center Left + Right circular
///   mouse buttons; when keyboard is open, docks right with a vertical smooth scroll-wheel bar.
class MobileMouseOverlays extends StatefulWidget {
  final FFI ffi;
  final InputModel inputModel;
  final bool showMouseButtons;
  final bool keyboardOpen;
  final bool drawerOpen;

  const MobileMouseOverlays({
    Key? key,
    required this.ffi,
    required this.inputModel,
    required this.showMouseButtons,
    required this.keyboardOpen,
    required this.drawerOpen,
  }) : super(key: key);

  @override
  State<MobileMouseOverlays> createState() => _MobileMouseOverlaysState();
}

class _MobileMouseOverlaysState extends State<MobileMouseOverlays> {
  double _scrollAccum = 0.0;
  double _wheelThumbOffset = 0.0;
  bool _wheelDragging = false;
  Timer? _wheelRepeatTimer;
  bool _leftDown = false;
  bool _rightDown = false;

  void _setLeft(bool down) {
    if (_leftDown == down) return;
    setState(() => _leftDown = down);
    if (down) {
      widget.inputModel.tapDown(MouseButtons.left);
    } else {
      widget.inputModel.tapUp(MouseButtons.left);
    }
  }

  void _setRight(bool down) {
    if (_rightDown == down) return;
    setState(() => _rightDown = down);
    if (down) {
      widget.inputModel.tapDown(MouseButtons.right);
    } else {
      widget.inputModel.tapUp(MouseButtons.right);
    }
  }

  void _startWheelHold(int direction) {
    _stopWheelHold();
    setState(() {
      _wheelDragging = true;
      _wheelThumbOffset = direction > 0 ? -12.0 : 12.0;
    });
    widget.inputModel.scroll(direction);
    _wheelRepeatTimer = Timer.periodic(const Duration(milliseconds: 85), (_) {
      widget.inputModel.scroll(direction);
    });
  }

  void _stopWheelHold() {
    _wheelRepeatTimer?.cancel();
    _wheelRepeatTimer = null;
    if (_wheelDragging || _wheelThumbOffset != 0.0) {
      if (mounted) {
        setState(() {
          _wheelDragging = false;
          _wheelThumbOffset = 0.0;
        });
      }
    }
  }

  @override
  void dispose() {
    _wheelRepeatTimer?.cancel();
    if (_leftDown) widget.inputModel.tapUp(MouseButtons.left);
    if (_rightDown) widget.inputModel.tapUp(MouseButtons.right);
    super.dispose();
  }

  Widget _mouseHalfButton({required bool isLeft, double size = 44}) {
    final active = isLeft ? _leftDown : _rightDown;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => isLeft ? _setLeft(true) : _setRight(true),
      onPointerUp: (_) => isLeft ? _setLeft(false) : _setRight(false),
      onPointerCancel: (_) => isLeft ? _setLeft(false) : _setRight(false),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active
              ? _kAccentBlue.withOpacity(0.92)
              : const Color(0xB82B303A),
          border: Border.all(
            color: active ? Colors.white : Colors.white.withOpacity(0.28),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.35),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Center(
          child: CustomPaint(
            size: const Size(18, 22),
            painter: _MiniMouseIconPainter(
              highlightLeft: isLeft,
              highlightRight: !isLeft,
              active: active,
            ),
          ),
        ),
      ),
    );
  }

  Widget _scrollWheelBar() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {
        _wheelRepeatTimer?.cancel();
        _scrollAccum = 0.0;
        setState(() => _wheelDragging = true);
      },
      onVerticalDragUpdate: (details) {
        _scrollAccum += details.delta.dy;
        final nextOffset =
            (_wheelThumbOffset + details.delta.dy * 0.45).clamp(-14.0, 14.0);
        if (nextOffset != _wheelThumbOffset) {
          setState(() => _wheelThumbOffset = nextOffset);
        }
        const step = 16.0;
        while (_scrollAccum >= step) {
          widget.inputModel.scroll(-1);
          _scrollAccum -= step;
        }
        while (_scrollAccum <= -step) {
          widget.inputModel.scroll(1);
          _scrollAccum += step;
        }
      },
      onVerticalDragEnd: (_) => _stopWheelHold(),
      onVerticalDragCancel: _stopWheelHold,
      child: Container(
        width: 38,
        height: 108,
        decoration: BoxDecoration(
          color: _wheelDragging
              ? const Color(0xDC222838)
              : const Color(0xC2262B35),
          borderRadius: BorderRadius.circular(19),
          border: Border.all(
            color: _wheelDragging
                ? _kAccentBlue.withOpacity(0.95)
                : Colors.white.withOpacity(0.26),
            width: _wheelDragging ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.38),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _startWheelHold(1),
              onPointerUp: (_) => _stopWheelHold(),
              onPointerCancel: (_) => _stopWheelHold(),
              child: const SizedBox(
                width: 36,
                height: 26,
                child: Icon(Icons.keyboard_arrow_up_rounded,
                    color: Colors.white70, size: 19),
              ),
            ),
            Transform.translate(
              offset: Offset(0, _wheelThumbOffset),
              child: GestureDetector(
                onTap: () {
                  widget.inputModel.tapDown(MouseButtons.wheel);
                  widget.inputModel.tapUp(MouseButtons.wheel);
                },
                child: Container(
                  width: 20,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _wheelDragging
                        ? const Color(0xFFDBEAFE)
                        : Colors.white.withOpacity(0.94),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.25),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.arrow_drop_up_rounded,
                          color: _kAccentBlue, size: 15),
                      Icon(Icons.arrow_drop_down_rounded,
                          color: _kAccentBlue, size: 15),
                    ],
                  ),
                ),
              ),
            ),
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _startWheelHold(-1),
              onPointerUp: (_) => _stopWheelHold(),
              onPointerCancel: (_) => _stopWheelHold(),
              child: const SizedBox(
                width: 36,
                height: 26,
                child: Icon(Icons.keyboard_arrow_down_rounded,
                    color: Colors.white70, size: 19),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.ffi.ffiModel,
      builder: (context, _) => _buildOverlays(context),
    );
  }

  Widget _buildOverlays(BuildContext context) {
    if (widget.drawerOpen ||
        widget.inputModel.isViewOnly ||
        widget.inputModel.isViewCamera ||
        !widget.inputModel.keyboardPerm) {
      return const SizedBox.shrink();
    }

    final touchMode = widget.ffi.ffiModel.touchMode;
    final screenH = MediaQuery.of(context).size.height;

    // Touch mode: right-edge simulated scroll wheel + white right-click mouse orb
    if (touchMode) {
      if (widget.keyboardOpen) {
        if (!widget.showMouseButtons) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned(
              right: 14,
              top: screenH * 0.24,
              child: _scrollWheelBar(),
            ),
          ],
        );
      }
      return Stack(
        children: [
          Positioned(
            right: 16,
            bottom: 96,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.showMouseButtons) ...[
                  _scrollWheelBar(),
                  const SizedBox(height: 12),
                ],
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => _setRight(true),
                  onPointerUp: (_) => _setRight(false),
                  onPointerCancel: (_) => _setRight(false),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _rightDown ? _kAccentBlue : const Color(0xD82A2F3A),
                      border: Border.all(
                        color: _rightDown
                            ? Colors.white
                            : Colors.white.withOpacity(0.28),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.35),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Center(
                      child: CustomPaint(
                        size: const Size(16, 20),
                        painter: _MiniMouseIconPainter(
                          highlightLeft: false,
                          highlightRight: true,
                          active: _rightDown,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // Mouse pointer mode
    if (!widget.showMouseButtons) return const SizedBox.shrink();

    if (widget.keyboardOpen) {
      // Dock right-mid above keyboard with Left/Right + vertical scroll wheel bar
      return Stack(
        children: [
          Positioned(
            right: 14,
            top: screenH * 0.24,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _mouseHalfButton(isLeft: true, size: 42),
                    const SizedBox(height: 8),
                    _mouseHalfButton(isLeft: false, size: 42),
                  ],
                ),
                const SizedBox(width: 8),
                _scrollWheelBar(),
              ],
            ),
          ),
        ],
      );
    }

    // Default mouse pointer mode: bottom-center Left + Right buttons + right-edge scroll wheel bar
    return Stack(
      children: [
        Positioned(
          right: 16,
          top: (screenH * 0.42).clamp(64.0, screenH - 150.0),
          child: _scrollWheelBar(),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _mouseHalfButton(isLeft: true, size: 46),
                const SizedBox(width: 22),
                _mouseHalfButton(isLeft: false, size: 46),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniMouseIconPainter extends CustomPainter {
  final bool highlightLeft;
  final bool highlightRight;
  final bool active;

  _MiniMouseIconPainter({
    required this.highlightLeft,
    required this.highlightRight,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(1, 1, size.width - 2, size.height - 2);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(size.width / 2));
    final bodyPaint = Paint()
      ..color = Colors.white.withOpacity(0.92)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, bodyPaint);

    final hlPaint = Paint()
      ..color = active ? const Color(0xFF93C5FD) : _kAccentBlue
      ..style = PaintingStyle.fill;
    final topH = size.height * 0.44;
    canvas.save();
    canvas.clipRRect(rrect);
    if (highlightLeft) {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width / 2 - 0.6, topH), hlPaint);
    }
    if (highlightRight) {
      canvas.drawRect(
          Rect.fromLTWH(size.width / 2 + 0.6, 0, size.width / 2, topH), hlPaint);
    }
    final dividerPaint = Paint()
      ..color = const Color(0xFF222630)
      ..strokeWidth = 1.2;
    canvas.drawLine(
        Offset(0, topH), Offset(size.width, topH), dividerPaint);
    canvas.drawLine(
        Offset(size.width / 2, 0), Offset(size.width / 2, topH), dividerPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MiniMouseIconPainter oldDelegate) =>
      oldDelegate.active != active ||
      oldDelegate.highlightLeft != highlightLeft ||
      oldDelegate.highlightRight != highlightRight;
}

/// 1:1 Right-Side Full-Height Frosted Control Drawer + Fixed 4-Slot Right Vertical Rail
/// (`操作` / `键盘` / `显示桌面` / `展示所有窗口`), strictly modeled after real Android 4.52.0 captures
/// while keeping pure RustDesk branding and full RustDesk native backend bindings.
class MobileRightControlDrawer extends StatefulWidget {
  final FFI ffi;
  final InputModel inputModel;
  final bool showBottomBar;
  final bool showLatencyPill;
  final bool showMouseButtons;
  final bool gameOverlayOpen;
  final bool isLandscapeLocked;
  final bool avoidCutout;
  final VoidCallback onCloseDrawer;
  final VoidCallback onOpenKeyboard;
  final ValueChanged<bool> onToggleGameOverlay;
  final ValueChanged<bool> onToggleMouseButtons;
  final ValueChanged<bool> onToggleLatencyPill;
  final ValueChanged<bool> onToggleBottomBar;
  final ValueChanged<bool> onToggleAvoidCutout;
  final VoidCallback onToggleOrientation;
  final VoidCallback onToggleGestureHelp;
  final VoidCallback onOpenNativeDisplay;
  final VoidCallback onOpenResolutionDialog;
  final VoidCallback onOpenVirtualDisplayDialog;
  final VoidCallback onOpenChat;
  final VoidCallback onOpenMoreActions;
  final VoidCallback onCloseSession;

  const MobileRightControlDrawer({
    Key? key,
    required this.ffi,
    required this.inputModel,
    required this.showBottomBar,
    required this.showLatencyPill,
    required this.showMouseButtons,
    required this.gameOverlayOpen,
    required this.isLandscapeLocked,
    required this.avoidCutout,
    required this.onCloseDrawer,
    required this.onOpenKeyboard,
    required this.onToggleGameOverlay,
    required this.onToggleMouseButtons,
    required this.onToggleLatencyPill,
    required this.onToggleBottomBar,
    required this.onToggleAvoidCutout,
    required this.onToggleOrientation,
    required this.onToggleGestureHelp,
    required this.onOpenNativeDisplay,
    required this.onOpenResolutionDialog,
    required this.onOpenVirtualDisplayDialog,
    required this.onOpenChat,
    required this.onOpenMoreActions,
    required this.onCloseSession,
  }) : super(key: key);

  @override
  State<MobileRightControlDrawer> createState() =>
      _MobileRightControlDrawerState();
}

class _MobileRightControlDrawerState
    extends State<MobileRightControlDrawer> {
  _DrawerSubPage _subPage = _DrawerSubPage.root;

  bool _lowLatency = true;
  int _selectedFps = 60;
  int _qualityModeTab = 0; // 0: 预设画质, 1: 自定义码率
  String _qualityPreset = 'high'; // auto | high | ultra | original
  String _viewStyle = kRemoteViewStyleAdaptive;
  bool _audioDisabled = false;
  bool _clipboardDisabled = false;
  bool _lockAfterEnd = false;
  bool _tabletTouchMode = true;

  @override
  void initState() {
    super.initState();
    _lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
    _audioDisabled = bind.sessionGetToggleOptionSync(
        sessionId: widget.ffi.sessionId, arg: 'disable-audio');
    _clipboardDisabled = bind.sessionGetToggleOptionSync(
        sessionId: widget.ffi.sessionId, arg: 'disable-clipboard');
    _lockAfterEnd = bind.sessionGetToggleOptionSync(
        sessionId: widget.ffi.sessionId, arg: 'lock-after-session-end');
    _loadAsyncOptions();
  }

  static const int _kOriginalPresetCustomQuality = 280;

  Future<void> _loadAsyncOptions() async {
    try {
      final quality =
          await bind.sessionGetImageQuality(sessionId: widget.ffi.sessionId) ??
              '';
      final customQuality = await bind.sessionGetCustomImageQuality(
          sessionId: widget.ffi.sessionId);
      final style =
          await bind.sessionGetViewStyle(sessionId: widget.ffi.sessionId) ?? '';
      if (!mounted) return;
      setState(() {
        if (quality == kRemoteImageQualityBest) {
          _qualityModeTab = 0;
          _qualityPreset = 'ultra';
        } else if (quality == kRemoteImageQualityLow) {
          _qualityModeTab = 0;
          _qualityPreset = 'auto';
        } else if (quality == kRemoteImageQualityCustom) {
          final qVal =
              (customQuality != null && customQuality.isNotEmpty)
                  ? customQuality[0]
                  : 0;
          if (qVal >= 260 && qVal <= 300) {
            _qualityModeTab = 0;
            _qualityPreset = 'original';
          } else {
            _qualityModeTab = 1;
          }
        } else {
          _qualityModeTab = 0;
          _qualityPreset = 'high';
        }
        if (style.isNotEmpty) _viewStyle = style;
      });
    } catch (_) {}
  }

  Future<void> _sendShowDesktop() async {
    final isMac = widget.ffi.ffiModel.pi.platform == kPeerPlatformMacOS;
    await widget.inputModel.sendRemoteShortcutSpec(
      RemoteShortcutSpec(
        id: 'show_desktop',
        label: isMac ? 'Cmd+F3' : 'Win+D',
        key: isMac ? 'VK_F3' : 'VK_D',
        command: true,
        category: 'system',
      ),
    );
    widget.onCloseDrawer();
  }

  Future<void> _sendTaskView() async {
    final isMac = widget.ffi.ffiModel.pi.platform == kPeerPlatformMacOS;
    await widget.inputModel.sendRemoteShortcutSpec(
      RemoteShortcutSpec(
        id: 'task_view',
        label: isMac ? 'Cmd+Tab' : 'Win+Tab',
        key: 'VK_TAB',
        command: true,
        category: 'system',
      ),
    );
    widget.onCloseDrawer();
  }

  Future<void> _toggleViewOnly() async {
    final next = !widget.ffi.ffiModel.viewOnly;
    await bind.sessionToggleOption(
        sessionId: widget.ffi.sessionId, value: kOptionToggleViewOnly);
    widget.ffi.ffiModel.setViewOnly(widget.ffi.id, next);
    if (mounted) setState(() {});
    showToast(next ? '已切换：仅观看模式' : '已恢复：可操控模式');
  }

  Future<void> _toggleAudio() async {
    await bind.sessionToggleOption(
        sessionId: widget.ffi.sessionId, value: 'disable-audio');
    if (mounted) setState(() => _audioDisabled = !_audioDisabled);
    showToast(_audioDisabled ? '已静音远端声音' : '已开启远端声音');
  }

  Future<void> _applyQualityPreset(String preset) async {
    setState(() {
      _qualityModeTab = 0;
      _qualityPreset = preset;
    });
    if (preset == 'original') {
      await bind.sessionSetCustomImageQuality(
          sessionId: widget.ffi.sessionId,
          value: _kOriginalPresetCustomQuality);
    } else {
      String value = kRemoteImageQualityBalanced;
      if (preset == 'auto') {
        value = kRemoteImageQualityLow;
      } else if (preset == 'ultra') {
        value = kRemoteImageQualityBest;
      }
      await bind.sessionSetImageQuality(
          sessionId: widget.ffi.sessionId, value: value);
    }
    bind.sessionRefresh(
        sessionId: widget.ffi.sessionId,
        display: widget.ffi.ffiModel.pi.currentDisplay);
    final labelMap = {
      'auto': '自动流畅',
      'high': '高清（原生分辨率）',
      'ultra': '超清（14M 原生）',
      'original': '原画（30M 原生）',
    };
    showToast('画质已切换：${labelMap[preset]}');
  }

  String _trafficEstimate() {
    switch (_qualityPreset) {
      case 'auto':
        return '使用流量时，预估消耗：25 MB/分钟';
      case 'high':
        return '使用流量时，预估消耗：57 MB/分钟';
      case 'ultra':
        return '使用流量时，预估消耗：105 MB/分钟';
      case 'original':
        return '使用流量时，预估消耗：210 MB/分钟';
      default:
        return '按实际画面动态调整码率';
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    const railW = 58.0;
    final panelW = (screenW * 0.74).clamp(268.0, 348.0);

    return Material(
      color: Colors.transparent,
      child: Stack(
        children: [
          // Tap left dim backdrop to dismiss drawer while seeing live desktop
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCloseDrawer,
              child: Container(color: Colors.black.withOpacity(0.18)),
            ),
          ),
          // Right side drawer + fixed 4-slot right rail
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            child: SafeArea(
              left: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Frosted Drawer Content Panel
                  Container(
                    width: panelW,
                    decoration: BoxDecoration(
                      color: _kDrawerBg,
                      border: Border(
                        left: BorderSide(color: Colors.white.withOpacity(0.1)),
                        right: BorderSide(color: Colors.white.withOpacity(0.08)),
                      ),
                    ),
                    child: _buildPanelBody(),
                  ),
                  // Fixed 4-slot Right Vertical Quick Rail
                  Container(
                    width: railW,
                    color: _kRailBg,
                    child: Column(
                      children: [
                        _railItem(
                          icon: Icons.tune_rounded,
                          label: '操作',
                          selected: true,
                          onTap: () {
                            if (_subPage != _DrawerSubPage.root) {
                              setState(() => _subPage = _DrawerSubPage.root);
                            } else {
                              widget.onCloseDrawer();
                            }
                          },
                        ),
                        _railItem(
                          icon: Icons.keyboard_alt_outlined,
                          label: '键盘',
                          selected: false,
                          onTap: () {
                            widget.onCloseDrawer();
                            widget.onOpenKeyboard();
                          },
                        ),
                        _railItem(
                          icon: Icons.desktop_windows_outlined,
                          label: '显示桌面',
                          selected: false,
                          onTap: _sendShowDesktop,
                        ),
                        _railItem(
                          icon: Icons.dashboard_outlined,
                          label: '展示所\n有窗口',
                          selected: false,
                          onTap: _sendTaskView,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _railItem({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: selected ? Colors.white : Colors.white70,
                size: 21,
              ),
              const SizedBox(height: 5),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white60,
                  fontSize: 10.5,
                  height: 1.15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanelBody() {
    switch (_subPage) {
      case _DrawerSubPage.root:
        return _buildRootMenu();
      case _DrawerSubPage.display:
        return _buildSubPageShell('显示', _buildDisplaySubPage());
      case _DrawerSubPage.security:
        return _buildSubPageShell('安全', _buildSecuritySubPage());
      case _DrawerSubPage.peripherals:
        return _buildSubPageShell('外设', _buildPeripheralsSubPage());
      case _DrawerSubPage.more:
        return _buildSubPageShell('更多', _buildMoreSubPage());
      case _DrawerSubPage.systemActions:
        return _buildSubPageShell('系统快捷操作', _buildSystemActionsSubPage());
    }
  }

  Widget _buildSubPageShell(String title, Widget content) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 12, 8),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _subPage = _DrawerSubPage.root),
                icon: const Icon(Icons.chevron_left_rounded,
                    color: Colors.white, size: 26),
              ),
              Expanded(
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 34),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 18),
            child: content,
          ),
        ),
      ],
    );
  }

  Widget _buildRootMenu() {
    final touchMode = widget.ffi.ffiModel.touchMode;
    final viewOnly = widget.ffi.ffiModel.viewOnly;
    final virtualMouse = widget.ffi.ffiModel.virtualMouseMode.showVirtualMouse;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top compact status bar (pure RustDesk branding)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                loadIcon(16),
                const SizedBox(width: 6),
                ChangeNotifierProvider.value(
                  value: widget.ffi.qualityMonitorModel,
                  child: Consumer<QualityMonitorModel>(
                    builder: (_, q, __) {
                      final delay = q.data.delay ?? '--';
                      final fps = q.data.fps ?? '--';
                      return Text(
                        'RustDesk · ${_lowLatency ? "低延迟" : "标准"} · ${fps}fps · ${delay}ms',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.75),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // Top 4 Square Quick Tiles: 退出远控 | 旋转屏幕 | 声音 | 仅观看
          Row(
            children: [
              _topSquareTile(
                icon: Icons.exit_to_app_rounded,
                label: '退出远控',
                active: false,
                onTap: () {
                  widget.onCloseDrawer();
                  widget.onCloseSession();
                },
              ),
              const SizedBox(width: 8),
              _topSquareTile(
                icon: Icons.screen_rotation_rounded,
                label: '旋转屏幕',
                active: widget.isLandscapeLocked,
                onTap: () {
                  widget.onToggleOrientation();
                },
              ),
              const SizedBox(width: 8),
              _topSquareTile(
                icon: _audioDisabled
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                label: '声音',
                active: !_audioDisabled,
                onTap: _toggleAudio,
              ),
              const SizedBox(width: 8),
              _topSquareTile(
                icon: Icons.visibility_outlined,
                label: '仅观看',
                active: viewOnly,
                onTap: _toggleViewOnly,
              ),
            ],
          ),

          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 7),
            child: Text(
              '操作',
              style: TextStyle(
                color: Colors.white.withOpacity(0.62),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          // Card 1: 启用按键映射
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: _kCardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: Colors.white70, width: 1.4),
                  ),
                  child: const Text(
                    'A',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    '启用按键映射',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Switch(
                  value: widget.gameOverlayOpen,
                  activeColor: Colors.white,
                  activeTrackColor: _kAccentBlue,
                  onChanged: (v) {
                    widget.onToggleGameOverlay(v);
                    if (v) widget.onCloseDrawer();
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Card 2: 屏幕触控 | 鼠标指针 segmented card
          Container(
            decoration: BoxDecoration(
              color: _kCardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Row(
                  children: [
                    _modeTabHeader(
                      label: '屏幕触控',
                      selected: touchMode,
                      onTap: () {
                        if (!touchMode) {
                          widget.ffi.ffiModel.toggleTouchMode();
                          bind.mainSetLocalOption(
                              key: kOptionTouchMode, value: 'Y');
                          setState(() {});
                        }
                      },
                    ),
                    _modeTabHeader(
                      label: '鼠标指针',
                      selected: !touchMode,
                      onTap: () {
                        if (touchMode) {
                          widget.ffi.ffiModel.toggleTouchMode();
                          bind.mainSetLocalOption(
                              key: kOptionTouchMode, value: 'N');
                          setState(() {});
                        }
                      },
                    ),
                  ],
                ),
                if (touchMode) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 10, 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '平板触控模式',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '支持触控直点、长按拖拽与双指轻点右键，右侧悬浮右键球',
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.55),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _tabletTouchMode,
                          activeColor: Colors.white,
                          activeTrackColor: _kAccentBlue,
                          onChanged: (v) {
                            setState(() => _tabletTouchMode = v);
                            showToast(v ? '平板触控模式已开启' : '平板触控模式已关闭');
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, indent: 12, endIndent: 12, color: Colors.white.withOpacity(0.08)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 10, 4),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '虚拟鼠标',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: virtualMouse,
                          activeColor: Colors.white,
                          activeTrackColor: _kAccentBlue,
                          onChanged: (_) async {
                            await widget.ffi.ffiModel.virtualMouseMode
                                .toggleVirtualMouse();
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, indent: 12, endIndent: 12, color: Colors.white.withOpacity(0.08)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 10, 4),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '显示模拟滚轮',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: widget.showMouseButtons,
                          activeColor: Colors.white,
                          activeTrackColor: _kAccentBlue,
                          onChanged: (v) {
                            widget.onToggleMouseButtons(v);
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 10, 4),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '显示鼠标按键与滚轮',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: widget.showMouseButtons,
                          activeColor: Colors.white,
                          activeTrackColor: _kAccentBlue,
                          onChanged: (v) {
                            widget.onToggleMouseButtons(v);
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(
                      height: 1,
                      indent: 12,
                      endIndent: 12,
                      color: Colors.white.withOpacity(0.08)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              '指针移动灵敏度',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${widget.ffi.cursorModel.mobilePointerSpeed.toStringAsFixed(1)}x',
                              style: const TextStyle(
                                color: _kAccentBlue,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7),
                            overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 14),
                          ),
                          child: Slider(
                            value: widget.ffi.cursorModel.mobilePointerSpeed,
                            min: 0.5,
                            max: 2.0,
                            divisions: 15,
                            activeColor: _kAccentBlue,
                            inactiveColor: Colors.white24,
                            onChanged: (v) {
                              widget.ffi.cursorModel.setMobilePointerSpeed(v);
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Card 3: 显示 / 安全 / 外设 / 更多
          Container(
            decoration: BoxDecoration(
              color: _kCardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                _menuNavRow(
                  icon: Icons.tv_rounded,
                  label: '显示',
                  onTap: () => setState(() => _subPage = _DrawerSubPage.display),
                ),
                _thinDivider(),
                _menuNavRow(
                  icon: Icons.verified_user_outlined,
                  label: '安全',
                  onTap: () =>
                      setState(() => _subPage = _DrawerSubPage.security),
                ),
                _thinDivider(),
                _menuNavRow(
                  icon: Icons.usb_rounded,
                  label: '外设',
                  onTap: () =>
                      setState(() => _subPage = _DrawerSubPage.peripherals),
                ),
                _thinDivider(),
                _menuNavRow(
                  icon: Icons.grid_view_rounded,
                  label: '更多',
                  onTap: () => setState(() => _subPage = _DrawerSubPage.more),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Card 4: 系统快捷操作
          Container(
            decoration: BoxDecoration(
              color: _kCardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _menuNavRow(
              icon: Icons.window_rounded,
              label: '系统快捷操作',
              onTap: () =>
                  setState(() => _subPage = _DrawerSubPage.systemActions),
            ),
          ),
        ],
      ),
    );
  }

  /// Subpage 1: 显示 (30/60/90/144 fps, Preset/Custom quality, Multi-display, Adaptive anti-cutout)
  Widget _buildDisplaySubPage() {
    final pi = widget.ffi.ffiModel.pi;
    final displays = pi.displays;
    final curDisplay = pi.currentDisplay;
    final curDisplayObj = (curDisplay >= 0 && curDisplay < displays.length)
        ? displays[curDisplay]
        : (displays.isNotEmpty ? displays[0] : null);
    final resText = curDisplayObj != null
        ? '跟随被控端 (${curDisplayObj.width} × ${curDisplayObj.height})'
        : '跟随被控端';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _subTitle('帧率与画面'),
        // FPS 4-segment bar: 30 / 60 / 90 / 144
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [30, 60, 90, 144].map((fps) {
              final active = _selectedFps == fps;
              return Expanded(
                child: InkWell(
                  onTap: () async {
                    setState(() => _selectedFps = fps);
                    await bind.sessionSetCustomFps(
                        sessionId: widget.ffi.sessionId, fps: fps);
                    showToast('目标帧率：$fps 帧');
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    alignment: Alignment.center,
                    color: active ? _kAccentBlue : Colors.transparent,
                    child: Text(
                      '$fps 帧',
                      style: TextStyle(
                        color: active ? Colors.white : Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 10),

        // Preset quality vs Custom bitrate
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Row(
                children: [
                  _modeTabHeader(
                    label: '预设画质',
                    selected: _qualityModeTab == 0,
                    onTap: () => setState(() => _qualityModeTab = 0),
                  ),
                  _modeTabHeader(
                    label: '自定义码率',
                    selected: _qualityModeTab == 1,
                    onTap: () {
                      setState(() => _qualityModeTab = 1);
                      bind.sessionSetImageQuality(
                          sessionId: widget.ffi.sessionId,
                          value: kRemoteImageQualityCustom);
                      widget.onCloseDrawer();
                      customImageQualityDialog(
                          widget.ffi.sessionId, widget.ffi.id, widget.ffi);
                    },
                  ),
                ],
              ),
              if (_qualityModeTab == 0)
                Row(
                  children: [
                    _qualityPresetCell('auto', '自动', '--'),
                    _qualityPresetCell('high', '高清', '8M'),
                    _qualityPresetCell('ultra', '超清', '14M'),
                    _qualityPresetCell('original', '原画', '30M'),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _trafficEstimate(),
          style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 11),
        ),
        const SizedBox(height: 14),

        _subTitle('多显示屏管理'),
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              if (displays.isEmpty)
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.radio_button_checked,
                      color: _kAccentBlue, size: 18),
                  title: Text('显示屏 1',
                      style: TextStyle(color: Colors.white, fontSize: 13)),
                )
              else
                for (int i = 0; i < displays.length; i++) ...[
                  if (i > 0) _thinDivider(),
                  InkWell(
                    onTap: () {
                      if (i != curDisplay) {
                        openMonitorInTheSameTab(i, widget.ffi, pi);
                        setState(() {});
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                      child: Row(
                        children: [
                          Icon(
                            i == curDisplay
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: i == curDisplay ? _kAccentBlue : Colors.white54,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '显示屏 ${i + 1} (${displays[i].width}×${displays[i].height})',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              _thinDivider(),
              _kvRow(
                label: '分辨率',
                value: resText,
                onTap: () {
                  widget.onCloseDrawer();
                  widget.onOpenResolutionDialog();
                },
              ),
              _thinDivider(),
              _kvRow(
                label: '画面比例',
                value: _viewStyle == kRemoteViewStyleOriginal
                    ? '1:1 原始比例'
                    : '自适应屏幕',
                onTap: () async {
                  final next = _viewStyle == kRemoteViewStyleOriginal
                      ? kRemoteViewStyleAdaptive
                      : kRemoteViewStyleOriginal;
                  await bind.sessionSetViewStyle(
                      sessionId: widget.ffi.sessionId, value: next);
                  widget.ffi.canvasModel.updateViewStyle();
                  if (mounted) setState(() => _viewStyle = next);
                },
              ),
              _thinDivider(),
              _kvRow(
                label: '刷新关键帧',
                value: '立即同步',
                onTap: () {
                  bind.sessionRefresh(
                      sessionId: widget.ffi.sessionId,
                      display: pi.currentDisplay);
                  showToast('已强制刷新关键帧');
                },
              ),
              _thinDivider(),
              _kvRow(
                label: '虚拟屏管理',
                value: '配置',
                onTap: () {
                  widget.onCloseDrawer();
                  widget.onOpenVirtualDisplayDialog();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 自适应防遮挡
        _switchCard(
          icon: Icons.stay_current_landscape_rounded,
          title: '自适应防遮挡',
          subtitle: '开启后，画面会自动避开刘海/打孔摄像头等遮挡区域。',
          value: widget.avoidCutout,
          onChanged: (v) {
            widget.onToggleAvoidCutout(v);
            setState(() {});
          },
        ),
      ],
    );
  }

  /// Subpage 2: 安全
  Widget _buildSecuritySubPage() {
    final privacyState = PrivacyModeState.find(widget.ffi.id);
    final privacyMenus =
        toolbarPrivacyMode(privacyState, context, widget.ffi.id, widget.ffi);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _switchCard(
          icon: Icons.bolt_rounded,
          title: '低延迟零积压加速',
          subtitle: '开启后优先渲染最新帧并自动丢弃卡顿排队旧帧。',
          value: _lowLatency,
          onChanged: (v) async {
            await mainSetLocalBoolOption(kOptionLowLatency, v);
            if (v) {
              await bind.sessionSetCustomFps(
                  sessionId: widget.ffi.sessionId, fps: _selectedFps);
            }
            if (mounted) setState(() => _lowLatency = v);
            showToast(v ? '低延迟模式已开启' : '低延迟模式已关闭');
          },
        ),
        const SizedBox(height: 10),
        _switchCard(
          icon: Icons.lock_clock_outlined,
          title: '远程结束后，被控端锁屏',
          subtitle: '断开本次远程会话后自动锁定电脑桌面。',
          value: _lockAfterEnd,
          onChanged: (v) async {
            await bind.sessionToggleOption(
                sessionId: widget.ffi.sessionId,
                value: 'lock-after-session-end');
            if (mounted) setState(() => _lockAfterEnd = v);
          },
        ),
        const SizedBox(height: 10),
        _switchCard(
          icon: Icons.volume_off_outlined,
          title: '静音远端音频传输',
          subtitle: '开启后本机不播放被控端声音，适合安静办公环境。',
          value: _audioDisabled,
          onChanged: (_) => _toggleAudio(),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _kvRow(
            icon: Icons.visibility_off_outlined,
            label: '被控端防窥模式',
            value: privacyState.value.isEmpty ? '不启用' : '已启用',
            onTap: () {
              if (privacyMenus.isEmpty) {
                showToast('当前被控端不支持防窥模式');
                return;
              }
              if (privacyMenus.length == 1) {
                privacyMenus[0].onChanged?.call(privacyState.value.isEmpty);
                setState(() {});
              } else {
                widget.onCloseDrawer();
                widget.onOpenNativeDisplay();
              }
            },
          ),
        ),
        const SizedBox(height: 10),
        _switchCard(
          icon: Icons.content_copy_rounded,
          title: '同步剪贴板',
          subtitle: '开启后可与被控端互相复制粘贴文字。',
          value: !_clipboardDisabled,
          onChanged: (v) async {
            await bind.sessionToggleOption(
                sessionId: widget.ffi.sessionId, value: 'disable-clipboard');
            if (mounted) setState(() => _clipboardDisabled = !v);
            showToast(v ? '已开启剪贴板同步' : '已关闭剪贴板同步');
          },
        ),
      ],
    );
  }

  /// Subpage 3: 外设
  Widget _buildPeripheralsSubPage() {
    final virtualJoystick =
        widget.ffi.ffiModel.virtualMouseMode.showVirtualJoystick;
    final virtualMouse = widget.ffi.ffiModel.virtualMouseMode.showVirtualMouse;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              _kvRow(
                icon: Icons.sports_esports_outlined,
                label: '虚拟摇杆',
                value: virtualJoystick ? '已开启' : '未开启',
                onTap: () async {
                  await widget.ffi.ffiModel.virtualMouseMode
                      .toggleVirtualJoystick();
                  if (mounted) setState(() {});
                },
              ),
              _thinDivider(),
              _kvRow(
                icon: Icons.keyboard_outlined,
                label: 'PC虚拟键盘',
                value: '展开',
                onTap: () {
                  widget.onCloseDrawer();
                  widget.onOpenKeyboard();
                },
              ),
              _thinDivider(),
              _kvRow(
                icon: Icons.mouse_outlined,
                label: '虚拟鼠标指针',
                value: virtualMouse ? '已开启' : '未开启',
                onTap: () async {
                  await widget.ffi.ffiModel.virtualMouseMode
                      .toggleVirtualMouse();
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _kvRow(
            icon: Icons.mic_none_rounded,
            label: '语音与文字聊天',
            value: '打开',
            onTap: () {
              widget.onCloseDrawer();
              widget.onOpenChat();
            },
          ),
        ),
      ],
    );
  }

  /// Subpage 4: 更多
  Widget _buildMoreSubPage() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _singleNavCard(
          icon: Icons.folder_copy_outlined,
          label: '文件传输',
          onTap: () {
            widget.onCloseDrawer();
            connect(context, widget.ffi.id, isFileTransfer: true);
          },
        ),
        const SizedBox(height: 8),
        ChangeNotifierProvider.value(
          value: widget.ffi.qualityMonitorModel,
          child: Consumer<QualityMonitorModel>(
            builder: (_, q, __) {
              final delay = q.data.delay ?? '--';
              return _singleNavCard(
                icon: Icons.network_check_rounded,
                label: '网络状态（悬浮显示）',
                trailing: '$delay ms · ${widget.showLatencyPill ? "已显" : "隐藏"}',
                onTap: () {
                  widget.onToggleLatencyPill(!widget.showLatencyPill);
                  setState(() {});
                },
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        _switchCard(
          icon: Icons.view_stream_rounded,
          title: '显示底部原生工具栏',
          subtitle: '默认隐藏以保持全屏视野，可随时开启兼容旧操作。',
          value: widget.showBottomBar,
          onChanged: (v) {
            widget.onToggleBottomBar(v);
            setState(() {});
          },
        ),
        const SizedBox(height: 8),
        _singleNavCard(
          icon: Icons.tune_rounded,
          label: '高级选项',
          onTap: () {
            widget.onCloseDrawer();
            widget.onOpenNativeDisplay();
          },
        ),
        const SizedBox(height: 8),
        _singleNavCard(
          icon: Icons.more_horiz_rounded,
          label: '全部会话操作',
          onTap: () {
            widget.onCloseDrawer();
            widget.onOpenMoreActions();
          },
        ),
        const SizedBox(height: 8),
        _singleNavCard(
          icon: Icons.touch_app_outlined,
          label: '操控指南',
          onTap: () {
            widget.onCloseDrawer();
            widget.onToggleGestureHelp();
          },
        ),
      ],
    );
  }

  /// Subpage 5: 系统快捷操作 (锁定桌面 / 重启电脑 / 任务管理器 / Ctrl+Alt+Del)
  Widget _buildSystemActionsSubPage() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              _menuNavRow(
                icon: Icons.lock_outline_rounded,
                label: '锁定桌面',
                showChevron: false,
                onTap: () async {
                  await bind.sessionLockScreen(sessionId: widget.ffi.sessionId);
                  showToast('已发送锁定桌面指令');
                  widget.onCloseDrawer();
                },
              ),
              _thinDivider(),
              _menuNavRow(
                icon: Icons.restart_alt_rounded,
                label: '重启电脑',
                showChevron: false,
                onTap: () {
                  widget.onCloseDrawer();
                  showRestartRemoteDevice(widget.ffi.ffiModel.pi, widget.ffi.id,
                      widget.ffi.sessionId, widget.ffi.dialogManager);
                },
              ),
              _thinDivider(),
              _menuNavRow(
                icon: Icons.security_rounded,
                label: '发送 Ctrl+Alt+Del',
                showChevron: false,
                onTap: () async {
                  await bind.sessionCtrlAltDel(sessionId: widget.ffi.sessionId);
                  showToast('已发送 Ctrl+Alt+Del');
                  widget.onCloseDrawer();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: _kCardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _menuNavRow(
            icon: Icons.monitor_heart_outlined,
            label: '任务管理器',
            showChevron: false,
            onTap: () async {
              await widget.inputModel.sendRemoteShortcutSpec(
                const RemoteShortcutSpec(
                  id: 'task_manager',
                  label: 'Ctrl+Shift+Esc',
                  key: 'VK_ESCAPE',
                  ctrl: true,
                  shift: true,
                  category: 'system',
                ),
              );
              showToast('已打开远程任务管理器');
              widget.onCloseDrawer();
            },
          ),
        ),
      ],
    );
  }

  Widget _topSquareTile({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 66,
          decoration: BoxDecoration(
            color: active ? _kAccentBlue : _kCardAltBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeTabHeader({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          alignment: Alignment.center,
          color: selected ? _kAccentBlue : _kCardAltBg,
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _qualityPresetCell(String id, String title, String bitrate) {
    final active = _qualityPreset == id;
    return Expanded(
      child: InkWell(
        onTap: () => _applyQualityPreset(id),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          color: active ? _kAccentBlue : Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: active ? Colors.white : Colors.white70,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                bitrate,
                style: TextStyle(
                  color: active ? Colors.white70 : Colors.white38,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuNavRow({
    required IconData icon,
    required String label,
    bool showChevron = true,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        child: Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (showChevron)
              Icon(Icons.chevron_right_rounded,
                  color: Colors.white.withOpacity(0.45), size: 19),
          ],
        ),
      ),
    );
  }

  Widget _singleNavCard({
    required IconData icon,
    required String label,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: _kCardBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null) ...[
                Text(
                  trailing,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.65),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Icon(Icons.chevron_right_rounded,
                  color: Colors.white.withOpacity(0.45), size: 19),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kvRow({
    IconData? icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 9),
            ],
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.62),
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                color: Colors.white.withOpacity(0.45), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _switchCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: _kCardBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: Colors.white, size: 18),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.55),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeColor: Colors.white,
            activeTrackColor: _kAccentBlue,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _subTitle(String text) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 7),
        child: Text(
          text,
          style: TextStyle(
            color: Colors.white.withOpacity(0.62),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _thinDivider() => Divider(
        height: 1,
        indent: 12,
        endIndent: 12,
        color: Colors.white.withOpacity(0.08),
      );
}

/// 1:1 Bottom 3-Tab Keyboard System (`输入法` | `快捷键` | `电脑键盘` | `×`)
/// modeled directly after real Android 4.52.0 captures (`uu-real-09/10/11`):
/// - Tab 0 (`输入法`): directly opens the mobile system IME for live typing & reliable backspace,
///   docking this clean 3-tab switcher bar right above the system keyboard.
/// - Tab 1 (`快捷键`): 2-row large shortcut cards with `编辑` custom add/remove/reset support.
/// - Tab 2 (`电脑键盘`): `☑ 组合键模式` checkbox + 4 extra-wide modifiers + 2-page swipeable large keys.
class MobileVirtualKeyboard extends StatefulWidget {
  final FFI ffi;
  final InputModel inputModel;
  final MobileKeyboardTab initialTab;
  final VoidCallback onClose;
  final ValueChanged<bool> onRequestSystemIme;

  const MobileVirtualKeyboard({
    Key? key,
    required this.ffi,
    required this.inputModel,
    this.initialTab = MobileKeyboardTab.ime,
    required this.onClose,
    required this.onRequestSystemIme,
  }) : super(key: key);

  @override
  State<MobileVirtualKeyboard> createState() =>
      _MobileVirtualKeyboardState();
}

class _MobileVirtualKeyboardState extends State<MobileVirtualKeyboard> {
  late MobileKeyboardTab _tab;
  bool _comboMode = false;
  bool _capsLock = false;
  bool _editingShortcuts = false;
  int _pcPage = 0;

  final PageController _pageCtrl = PageController();

  List<RemoteShortcutSpec> _shortcuts = [];

  InputModel get inputModel => widget.inputModel;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _loadShortcuts();
    if (_tab == MobileKeyboardTab.ime) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tab == MobileKeyboardTab.ime) {
          widget.onRequestSystemIme(true);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant MobileVirtualKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _switchTab(widget.initialTab);
    }
  }

  @override
  void dispose() {
    _releaseLatchedModifiers();
    _pageCtrl.dispose();
    super.dispose();
  }

  void _loadShortcuts() {
    final defaults = widget.inputModel.remoteShortcutList;
    try {
      final raw = bind.mainGetLocalOption(key: _kOptionCustomShortcuts);
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.isNotEmpty) {
          _shortcuts = decoded
              .whereType<Map>()
              .map((m) => RemoteShortcutSpec(
                    id: (m['id'] ?? '').toString(),
                    label: (m['label'] ?? '').toString(),
                    description: m['description']?.toString(),
                    key: (m['key'] ?? 'VK_A').toString(),
                    alt: m['alt'] == true,
                    ctrl: m['ctrl'] == true,
                    shift: m['shift'] == true,
                    command: m['command'] == true,
                    useCtrlAltDel: m['useCtrlAltDel'] == true,
                    category: (m['category'] ?? 'custom').toString(),
                  ))
              .where((s) => s.label.isNotEmpty)
              .toList();
          if (_shortcuts.isNotEmpty) return;
        }
      }
    } catch (_) {}
    _shortcuts = List<RemoteShortcutSpec>.from(defaults);
  }

  Future<void> _persistShortcuts() async {
    final encoded = jsonEncode(_shortcuts
        .map((s) => {
              'id': s.id,
              'label': s.label,
              'description': s.description,
              'key': s.key,
              'alt': s.alt,
              'ctrl': s.ctrl,
              'shift': s.shift,
              'command': s.command,
              'useCtrlAltDel': s.useCtrlAltDel,
              'category': s.category,
            })
        .toList());
    await bind.mainSetLocalOption(key: _kOptionCustomShortcuts, value: encoded);
  }

  Future<void> _resetDefaultShortcuts() async {
    await bind.mainSetLocalOption(key: _kOptionCustomShortcuts, value: '');
    setState(() {
      _shortcuts = List<RemoteShortcutSpec>.from(
          widget.inputModel.remoteShortcutList);
      _editingShortcuts = false;
    });
    showToast('已恢复默认快捷键');
  }

  void _releaseLatchedModifiers() {
    if (inputModel.ctrl) {
      inputModel.ctrl = false;
      inputModel.sendVirtualKey('VK_CONTROL', down: false);
    }
    if (inputModel.alt) {
      inputModel.alt = false;
      inputModel.sendVirtualKey('VK_MENU', down: false);
    }
    if (inputModel.shift) {
      inputModel.shift = false;
      inputModel.sendVirtualKey('VK_SHIFT', down: false);
    }
    if (inputModel.command) {
      inputModel.command = false;
      inputModel.sendVirtualKey('Meta', down: false);
    }
  }

  void _switchTab(MobileKeyboardTab next) {
    if (next == _tab) {
      if (next == MobileKeyboardTab.ime) {
        widget.onRequestSystemIme(true);
      }
      return;
    }
    setState(() {
      _tab = next;
      _editingShortcuts = false;
    });
    if (next == MobileKeyboardTab.ime) {
      widget.onRequestSystemIme(true);
    } else {
      widget.onRequestSystemIme(false);
    }
  }

  Future<void> _onModifierTap(String mod) async {
    if (_comboMode) {
      setState(() {
        switch (mod) {
          case 'ctrl':
            inputModel.ctrl = !inputModel.ctrl;
            inputModel.sendVirtualKey('VK_CONTROL', down: inputModel.ctrl);
            break;
          case 'alt':
            inputModel.alt = !inputModel.alt;
            inputModel.sendVirtualKey('VK_MENU', down: inputModel.alt);
            break;
          case 'shift':
            inputModel.shift = !inputModel.shift;
            inputModel.sendVirtualKey('VK_SHIFT', down: inputModel.shift);
            break;
          case 'command':
            inputModel.command = !inputModel.command;
            inputModel.sendVirtualKey('Meta', down: inputModel.command);
            break;
        }
      });
    } else {
      // Single tap sends immediate press & release (e.g. Win opens Start menu immediately)
      final vkMap = {
        'ctrl': 'VK_CONTROL',
        'alt': 'VK_MENU',
        'shift': 'VK_SHIFT',
        'command': 'Meta',
      };
      final vk = vkMap[mod]!;
      await inputModel.sendVirtualKey(vk, down: true);
      await inputModel.sendVirtualKey(vk, down: false);
    }
  }

  void _showAddShortcutDialog() {
    bool useCtrl = true;
    bool useAlt = false;
    bool useShift = false;
    bool useWin = false;
    String selectedKey = 'A';
    final descCtrl = TextEditingController();
    final keyChoices = <String>[
      ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''),
      'F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12',
      'TAB', 'ESCAPE', 'RETURN', 'SPACE', 'DELETE',
    ];

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final isMac = widget.ffi.ffiModel.pi.platform == kPeerPlatformMacOS;
          final parts = <String>[
            if (useCtrl) 'Ctrl',
            if (useAlt) 'Alt',
            if (useShift) 'Shift',
            if (useWin) (isMac ? 'Cmd' : 'Win'),
            selectedKey == 'ESCAPE'
                ? 'Esc'
                : selectedKey == 'RETURN'
                    ? 'Enter'
                    : selectedKey == 'DELETE'
                        ? 'Del'
                        : selectedKey,
          ];
          return AlertDialog(
            backgroundColor: const Color(0xFF222630),
            title: const Text('新增自定义快捷键',
                style: TextStyle(color: Colors.white, fontSize: 16)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('Ctrl'),
                        selected: useCtrl,
                        onSelected: (v) => setDlg(() => useCtrl = v),
                      ),
                      FilterChip(
                        label: const Text('Alt'),
                        selected: useAlt,
                        onSelected: (v) => setDlg(() => useAlt = v),
                      ),
                      FilterChip(
                        label: const Text('Shift'),
                        selected: useShift,
                        onSelected: (v) => setDlg(() => useShift = v),
                      ),
                      FilterChip(
                        label: Text(isMac ? 'Cmd' : 'Win'),
                        selected: useWin,
                        onSelected: (v) => setDlg(() => useWin = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: selectedKey,
                    dropdownColor: const Color(0xFF2A2F3C),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: '主键',
                      labelStyle: TextStyle(color: Colors.white70),
                      border: OutlineInputBorder(),
                    ),
                    items: keyChoices
                        .map((k) => DropdownMenuItem(value: k, child: Text(k)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => selectedKey = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: '中文说明（可选，如：截图）',
                      labelStyle: TextStyle(color: Colors.white70),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '预览：${parts.join("+")}',
                    style: const TextStyle(
                        color: Color(0xFF93C5FD), fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: _kAccentBlue),
                onPressed: () async {
                  final spec = RemoteShortcutSpec(
                    id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                    label: parts.join('+'),
                    description: descCtrl.text.trim().isEmpty
                        ? null
                        : descCtrl.text.trim(),
                    key: 'VK_$selectedKey',
                    ctrl: useCtrl,
                    alt: useAlt,
                    shift: useShift,
                    command: useWin,
                    category: 'custom',
                  );
                  setState(() => _shortcuts.add(spec));
                  await _persistShortcuts();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('保存', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _kKeyboardBg,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: Colors.white.withOpacity(0.1)),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1:1 3-Tab Header: 输入法 | 快捷键 | 电脑键盘 | ×
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    _headerTab(MobileKeyboardTab.ime, '输入法'),
                    _headerTab(MobileKeyboardTab.shortcuts, '快捷键'),
                    _headerTab(MobileKeyboardTab.pcKeyboard, '电脑键盘'),
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: GestureDetector(
                        onTap: () {
                          widget.onRequestSystemIme(false);
                          widget.onClose();
                        },
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close_rounded,
                              color: Color(0xFF1A1D24), size: 17),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_tab != MobileKeyboardTab.ime)
                Divider(height: 1, color: Colors.white.withOpacity(0.08)),
              // Body per tab (`输入法` uses native mobile system IME directly below this 3-tab bar)
              if (_tab == MobileKeyboardTab.shortcuts) _buildShortcutsTab(),
              if (_tab == MobileKeyboardTab.pcKeyboard) _buildPcKeyboardTab(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerTab(MobileKeyboardTab target, String label) {
    final active = _tab == target;
    return Expanded(
      child: InkWell(
        onTap: () => _switchTab(target),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                color: active ? _kAccentBlue : Colors.white70,
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: 44,
              height: 2.2,
              decoration: BoxDecoration(
                color: active ? _kAccentBlue : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Tab 1: 快捷键 (2-row large cards + leading blue 编辑 button, matching `uu-real-10-kbd-shortcuts.png`)
  Widget _buildShortcutsTab() {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final cols = isLandscape ? 8 : 4;
    final itemCount =
        _shortcuts.length + 1 + (_editingShortcuts ? 2 : 0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: isLandscape ? 168 : 210),
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        itemCount: itemCount,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: isLandscape ? 1.85 : 1.55,
        ),
        itemBuilder: (_, idx) {
          // Slot 0: 编辑 / 完成
          if (idx == 0) {
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () =>
                  setState(() => _editingShortcuts = !_editingShortcuts),
              child: Container(
                decoration: BoxDecoration(
                  color: _editingShortcuts
                      ? _kAccentBlue.withOpacity(0.24)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _editingShortcuts
                          ? Icons.check_rounded
                          : Icons.edit_rounded,
                      color: _kAccentBlue,
                      size: 18,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _editingShortcuts ? '完成' : '编辑',
                      style: const TextStyle(
                        color: _kAccentBlue,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          // Edit-mode extra action tiles: + 新增 & 恢复默认
          if (_editingShortcuts && idx == itemCount - 2) {
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _showAddShortcutDialog,
              child: Container(
                decoration: BoxDecoration(
                  color: _kAccentBlue.withOpacity(0.22),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _kAccentBlue.withOpacity(0.6)),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_rounded, color: Colors.white, size: 18),
                    Text('新增',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            );
          }
          if (_editingShortcuts && idx == itemCount - 1) {
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _resetDefaultShortcuts,
              child: Container(
                decoration: BoxDecoration(
                  color: _kCardBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.restore_rounded,
                        color: Colors.white70, size: 17),
                    Text('恢复默认',
                        style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            );
          }

          final specIdx = idx - 1;
          final spec = _shortcuts[specIdx];
          return Stack(
            children: [
              Positioned.fill(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () async {
                    if (_editingShortcuts) {
                      setState(() => _shortcuts.removeAt(specIdx));
                      await _persistShortcuts();
                      return;
                    }
                    await widget.inputModel.sendRemoteShortcutSpec(spec);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: _kKeyCapBg,
                      borderRadius: BorderRadius.circular(8),
                      border: _editingShortcuts
                          ? Border.all(color: Colors.redAccent.withOpacity(0.5))
                          : null,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          spec.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (spec.description != null &&
                            spec.description!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            spec.description!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.65),
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (_editingShortcuts)
                const Positioned(
                  top: 3,
                  right: 3,
                  child: Icon(Icons.remove_circle,
                      color: Colors.redAccent, size: 15),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Tab 2: 电脑键盘 (`☑ 组合键模式` + 4 wide modifiers + 2-page swipeable large keys,
  /// strictly matching `uu-real-11-kbd-pc.png`)
  Widget _buildPcKeyboardTab() {
    final isMac = widget.ffi.ffiModel.pi.platform == kPeerPlatformMacOS;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final pageH = isLandscape ? 168.0 : 184.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top combo row: ☑ 组合键模式 | Ctrl | Shift | Alt | Win
          SizedBox(
            height: 32,
            child: Row(
              children: [
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _comboMode = !_comboMode;
                      if (!_comboMode) _releaseLatchedModifiers();
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _comboMode
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          color: _comboMode ? _kAccentBlue : Colors.white70,
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          '组合键模式',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _wideModBtn('Ctrl', 'ctrl', inputModel.ctrl),
                const SizedBox(width: 5),
                _wideModBtn('Shift', 'shift', inputModel.shift),
                const SizedBox(width: 5),
                _wideModBtn('Alt', 'alt', inputModel.alt),
                const SizedBox(width: 5),
                _wideModBtn(isMac ? 'Cmd' : 'Win', 'command',
                    inputModel.command,
                    icon: isMac ? null : Icons.window_rounded),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // 2-Page Swipeable Large Key Deck
          SizedBox(
            height: pageH,
            child: PageView(
              controller: _pageCtrl,
              onPageChanged: (idx) => setState(() => _pcPage = idx),
              children: [
                _buildPcPage1MainKeys(),
                _buildPcPage2FnSymbolsArrows(),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // Bottom 2-dot page indicator (tap to toggle page directly too)
          GestureDetector(
            onTap: () {
              final next = _pcPage == 0 ? 1 : 0;
              _pageCtrl.animateToPage(
                next,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
              );
            },
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _pageDot(_pcPage == 0),
                const SizedBox(width: 6),
                _pageDot(_pcPage == 1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pageDot(bool active) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: active ? 18 : 10,
      height: 4,
      decoration: BoxDecoration(
        color: active ? Colors.white : Colors.white30,
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }

  Widget _wideModBtn(String label, String mod, bool active, {IconData? icon}) {
    return Expanded(
      child: GestureDetector(
        onTap: () => _onModifierTap(mod),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? _kAccentBlue : _kKeyCapBg,
            borderRadius: BorderRadius.circular(6),
            border: active
                ? Border.all(color: Colors.white70, width: 1)
                : null,
          ),
          child: icon != null
              ? Icon(icon, color: Colors.white, size: 16)
              : Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }

  /// Page 1: 4 rows of large anti-mistouch PC keys (1:1 match to `uu-real-11-kbd-pc.png`)
  Widget _buildPcPage1MainKeys() {
    final shifted = inputModel.shift || _capsLock;
    String ch(String c) => shifted ? c.toUpperCase() : c.toUpperCase();

    return Column(
      children: [
        Expanded(
          child: _keyRow([
            for (final d in const ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'])
              _k(d, 'VK_$d', flex: 10),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            for (final l in const ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'])
              _k(ch(l), 'VK_${l.toUpperCase()}', flex: 10),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            for (final l in const ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'])
              _k(ch(l), 'VK_${l.toUpperCase()}', flex: 10),
            _k('⌫', 'VK_BACK', flex: 14, dim: true),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            for (final l in const ['z', 'x', 'c', 'v', 'b', 'n', 'm'])
              _k(ch(l), 'VK_${l.toUpperCase()}', flex: 10),
            _k('Space', 'VK_SPACE', flex: 20),
            _k('Enter', 'VK_RETURN', flex: 16, dim: true),
          ]),
        ),
      ],
    );
  }

  /// Page 2: 4 rows of Function keys (Esc/F1-F12), Symbols, Navigation & Arrow keys
  Widget _buildPcPage2FnSymbolsArrows() {
    return Column(
      children: [
        Expanded(
          child: _keyRow([
            _k('Esc', 'VK_ESCAPE', flex: 12, dim: true),
            for (int i = 1; i <= 12; i++) _k('F$i', 'VK_F$i', flex: 10),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            _k('`', '`', flex: 10),
            _k('-', 'VK_MINUS', flex: 10),
            _k('=', 'VK_PLUS', flex: 10),
            _k('[', 'VK_LBRACKET', flex: 10),
            _k(']', 'VK_RBRACKET', flex: 10),
            _k('\\', 'VK_BACKSLASH', flex: 10),
            _k(';', 'VK_SEMICOLON', flex: 10),
            _k("'", 'VK_QUOTE', flex: 10),
            _k(',', 'VK_COMMA', flex: 10),
            _k('.', '.', flex: 10),
            _k('/', 'VK_SLASH', flex: 10),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            _k('Tab', 'VK_TAB', flex: 13, dim: true),
            _capsKey(flex: 13),
            _k('Ins', 'VK_INSERT', flex: 11, dim: true),
            _k('Home', 'VK_HOME', flex: 12, dim: true),
            _k('PgUp', 'VK_PRIOR', flex: 12, dim: true),
            _k('Del', 'VK_DELETE', flex: 12, dim: true),
            _k('End', 'VK_END', flex: 12, dim: true),
            _k('PgDn', 'VK_NEXT', flex: 12, dim: true),
            _k('↑', 'VK_UP', flex: 13, accent: true),
          ]),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: _keyRow([
            _k('PrtSc', 'VK_SNAPSHOT', flex: 14, dim: true),
            _k('/', 'VK_DIVIDE', flex: 9, dim: true),
            _k('*', 'VK_MULTIPLY', flex: 9, dim: true),
            _k('-', 'VK_SUBTRACT', flex: 9, dim: true),
            _k('+', 'VK_ADD', flex: 9, dim: true),
            _k('Space', 'VK_SPACE', flex: 21),
            _k('←', 'VK_LEFT', flex: 13, accent: true),
            _k('↓', 'VK_DOWN', flex: 13, accent: true),
            _k('→', 'VK_RIGHT', flex: 13, accent: true),
          ]),
        ),
      ],
    );
  }

  Widget _keyRow(List<Widget> keys) {
    final spaced = <Widget>[];
    for (int i = 0; i < keys.length; i++) {
      if (i > 0) spaced.add(const SizedBox(width: 4));
      spaced.add(keys[i]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: spaced,
    );
  }

  Widget _k(
    String label,
    String vk, {
    int flex = 10,
    bool accent = false,
    bool dim = false,
  }) {
    return Expanded(
      flex: flex,
      child: _FlexHoldKeyButton(
        label: label,
        accent: accent,
        dim: dim,
        onDown: () => inputModel.sendVirtualKey(vk, down: true),
        onUp: () => inputModel.sendVirtualKey(vk, down: false),
      ),
    );
  }

  Widget _capsKey({int flex = 13}) {
    return Expanded(
      flex: flex,
      child: GestureDetector(
        onTap: () async {
          setState(() => _capsLock = !_capsLock);
          await inputModel.sendVirtualKey('VK_CAPITAL', down: true);
          await inputModel.sendVirtualKey('VK_CAPITAL', down: false);
        },
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _capsLock ? _kAccentBlue : _kKeyCapDimBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text(
            'Caps',
            maxLines: 1,
            style: TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

/// Transparent floating WASD + Action key-mapping overlay for full-screen remote play.
class MobileGameOverlay extends StatelessWidget {
  final InputModel inputModel;
  final VoidCallback onClose;

  const MobileGameOverlay({
    Key? key,
    required this.inputModel,
    required this.onClose,
  }) : super(key: key);

  Widget _padKey(
    String label,
    String vk, {
    double width = 54,
    double height = 46,
    bool accent = false,
  }) {
    return _HoldKeyButton(
      label: label,
      width: width,
      height: height,
      accent: accent,
      translucent: true,
      onDown: () => inputModel.sendVirtualKey(vk, down: true),
      onUp: () => inputModel.sendVirtualKey(vk, down: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          top: 10,
          left: 12,
          child: GestureDetector(
            onTap: onClose,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xCC161922),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _kAccentBlue.withOpacity(0.75)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sports_esports_rounded,
                      color: Color(0xFF60A5FA), size: 14),
                  SizedBox(width: 5),
                  Text(
                    '关闭按键映射',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 18,
          bottom: 22,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _padKey('W', 'VK_W', accent: true),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _padKey('A', 'VK_A', accent: true),
                  const SizedBox(width: 6),
                  _padKey('S', 'VK_S', accent: true),
                  const SizedBox(width: 6),
                  _padKey('D', 'VK_D', accent: true),
                ],
              ),
            ],
          ),
        ),
        Positioned(
          right: 18,
          bottom: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _padKey('Q', 'VK_Q', width: 46, height: 42),
                  const SizedBox(width: 6),
                  _padKey('E', 'VK_E', width: 46, height: 42),
                  const SizedBox(width: 6),
                  _padKey('R', 'VK_R', width: 46, height: 42),
                  const SizedBox(width: 6),
                  _padKey('F', 'VK_F', width: 46, height: 42),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _padKey('Tab', 'VK_TAB', width: 52, height: 42),
                  const SizedBox(width: 6),
                  _padKey('Shift', 'VK_SHIFT', width: 58, height: 42),
                  const SizedBox(width: 6),
                  _padKey('Ctrl', 'VK_CONTROL', width: 52, height: 42),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _padKey('Esc', 'VK_ESCAPE', width: 56, height: 44),
                  const SizedBox(width: 6),
                  _padKey('Space', 'VK_SPACE',
                      width: 112, height: 44, accent: true),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FlexHoldKeyButton extends StatefulWidget {
  final String label;
  final bool accent;
  final bool dim;
  final VoidCallback onDown;
  final VoidCallback onUp;

  const _FlexHoldKeyButton({
    required this.label,
    required this.accent,
    required this.dim,
    required this.onDown,
    required this.onUp,
  });

  @override
  State<_FlexHoldKeyButton> createState() => _FlexHoldKeyButtonState();
}

class _FlexHoldKeyButtonState extends State<_FlexHoldKeyButton> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next) return;
    setState(() => _pressed = next);
    if (next) {
      widget.onDown();
    } else {
      widget.onUp();
    }
  }

  @override
  void dispose() {
    if (_pressed) widget.onUp();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = _pressed
        ? _kAccentBlue
        : widget.accent
            ? const Color(0xFF28488A)
            : widget.dim
                ? _kKeyCapDimBg
                : _kKeyCapBg;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          widget.label,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: TextStyle(
            color: Colors.white,
            fontSize: widget.label.length > 3 ? 11.5 : 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _HoldKeyButton extends StatefulWidget {
  final String label;
  final double width;
  final double height;
  final bool accent;
  final bool translucent;
  final VoidCallback onDown;
  final VoidCallback onUp;

  const _HoldKeyButton({
    required this.label,
    required this.width,
    required this.height,
    required this.accent,
    this.translucent = false,
    required this.onDown,
    required this.onUp,
  });

  @override
  State<_HoldKeyButton> createState() => _HoldKeyButtonState();
}

class _HoldKeyButtonState extends State<_HoldKeyButton> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next) return;
    setState(() => _pressed = next);
    if (next) {
      widget.onDown();
    } else {
      widget.onUp();
    }
  }

  @override
  void dispose() {
    if (_pressed) widget.onUp();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = _pressed
        ? _kAccentBlue.withOpacity(0.92)
        : widget.translucent
            ? (widget.accent
                ? const Color(0x992B6EF6)
                : const Color(0x8C181B24))
            : (widget.accent ? const Color(0xFF28488A) : _kCardBg);
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: Container(
        width: widget.width,
        height: widget.height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _pressed
                ? Colors.white
                : widget.accent
                    ? const Color(0xFF60A5FA).withOpacity(0.8)
                    : Colors.white.withOpacity(0.28),
            width: _pressed ? 1.6 : 1.1,
          ),
        ),
        child: Text(
          widget.label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
