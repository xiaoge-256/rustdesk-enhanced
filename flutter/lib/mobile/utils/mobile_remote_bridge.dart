import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common.dart';

enum MobileRemoteOrientationMode {
  auto,
  landscape,
  portrait,
}

/// Computes the next orientation mode when the user taps the manual "旋转屏幕" button
/// in a remote session:
/// - Holding vertically in auto -> locks landscape immediately.
/// - Holding horizontally in auto -> locks portrait immediately.
/// - Already manually locked (landscape or portrait) -> restores sensor auto-rotate.
MobileRemoteOrientationMode computeNextManualOrientationMode({
  required MobileRemoteOrientationMode currentMode,
  required bool isCurrentlyLandscape,
}) {
  if (currentMode != MobileRemoteOrientationMode.auto) {
    return MobileRemoteOrientationMode.auto;
  }
  return isCurrentlyLandscape
      ? MobileRemoteOrientationMode.portrait
      : MobileRemoteOrientationMode.landscape;
}

class MobileImeAction {
  final int backspaceCount;
  final List<MobileImeSegment> segments;

  const MobileImeAction({
    this.backspaceCount = 0,
    this.segments = const [],
  });

  bool get isEmpty => backspaceCount == 0 && segments.isEmpty;
}

class MobileImeSegment {
  final String? text;
  final bool isEnter;
  final bool isSpace;

  const MobileImeSegment.text(this.text)
      : isEnter = false,
        isSpace = false;

  const MobileImeSegment.enter()
      : text = null,
        isEnter = true,
        isSpace = false;

  const MobileImeSegment.space()
      : text = null,
        isEnter = false,
        isSpace = true;

  @override
  bool operator ==(Object other) =>
      other is MobileImeSegment &&
      other.text == text &&
      other.isEnter == isEnter &&
      other.isSpace == isSpace;

  @override
  int get hashCode => Object.hash(text, isEnter, isSpace);

  @override
  String toString() =>
      isEnter ? '<ENTER>' : (isSpace ? '<SPACE>' : 'Text("$text")');
}

/// Splits committed text (including multi-line voice-to-text sentences) into ordered
/// text chunks, space keys, and enter keys suitable for sending to the remote host.
List<MobileImeSegment> splitCommittedRemoteText(String raw) {
  if (raw.isEmpty) return const [];
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final result = <MobileImeSegment>[];
  for (int i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line == ' ') {
      result.add(const MobileImeSegment.space());
    } else if (line.isNotEmpty) {
      result.add(MobileImeSegment.text(line));
    }
    if (i < lines.length - 1) {
      result.add(const MobileImeSegment.enter());
    }
  }
  return result;
}

/// Tracks Flutter TextEditingValue transitions (including composing -> non-composing
/// transitions where `value.text` does not change, such as Android/iOS voice-to-text
/// calling `finishComposingText()`).
class MobileImeTextProcessor {
  String _committedBuffer;

  MobileImeTextProcessor({String initialBuffer = ''})
      : _committedBuffer = initialBuffer;

  String get committedBuffer => _committedBuffer;

  void reset(String buffer) {
    _committedBuffer = buffer;
  }

  MobileImeAction processValue(TextEditingValue value) {
    // Wait until active IME composition finishes (e.g. pinyin / streaming voice preview).
    if (value.isComposingRangeValid) {
      return const MobileImeAction();
    }

    final newValue = value.text;
    var oldValue = _committedBuffer;
    if (newValue == oldValue) {
      return const MobileImeAction();
    }
    _committedBuffer = newValue;

    if (oldValue.isNotEmpty &&
        newValue.isNotEmpty &&
        oldValue[0] == '1' &&
        newValue[0] != '1') {
      // Buffer replaced completely (e.g. clipboard paste or voice engine replacing field)
      oldValue = '';
    }

    int common = 0;
    while (common < oldValue.length &&
        common < newValue.length &&
        oldValue[common] == newValue[common]) {
      common++;
    }

    final delCount = oldValue.length - common;
    final added = newValue.substring(common);
    final segments = splitCommittedRemoteText(added);

    return MobileImeAction(
      backspaceCount: delCount,
      segments: segments,
    );
  }
}

/// Bridge to Android native `MainActivity` (`com.carriez.flutter_hbb/mobile_remote`)
/// for sensor-based remote orientation, guaranteed non-remote portrait lock, and
/// native `RemoteImeEditText` (voice-to-text + CJK IME InputConnection).
class MobileRemoteBridge {
  static const MethodChannel _channel =
      MethodChannel('com.carriez.flutter_hbb/mobile_remote');

  static bool _handlerRegistered = false;
  static bool _remoteSessionActive = false;

  static void Function(String text)? _onCommitText;
  static void Function(int keyCode)? _onSpecialKey;
  static void Function(int display, int width, int height)? _onHwVideoReady;

  static bool get isRemoteSessionActive => _remoteSessionActive;

  static bool isTabletDevice() {
    try {
      final views = ui.PlatformDispatcher.instance.views;
      if (views.isEmpty) return false;
      final view = views.first;
      final logicalSize = view.physicalSize / view.devicePixelRatio;
      return logicalSize.shortestSide >= 600;
    } catch (_) {
      return false;
    }
  }

  static void _ensureHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'on_remote_ime_commit':
          final text = call.arguments as String?;
          if (text != null && text.isNotEmpty) {
            _onCommitText?.call(text);
          }
          break;
        case 'on_remote_ime_key':
          final code = call.arguments as int?;
          if (code != null) {
            _onSpecialKey?.call(code);
          }
          break;
        case 'on_hw_video_ready':
          if (call.arguments is Map) {
            final map = Map<String, dynamic>.from(call.arguments as Map);
            final display = (map['display'] as num?)?.toInt() ?? 0;
            final width = (map['width'] as num?)?.toInt() ?? 0;
            final height = (map['height'] as num?)?.toInt() ?? 0;
            _onHwVideoReady?.call(display, width, height);
          }
          break;
      }
      return null;
    });
  }

  static void attachImeCallbacks({
    required void Function(String text) onCommitText,
    required void Function(int keyCode) onSpecialKey,
  }) {
    _ensureHandler();
    _onCommitText = onCommitText;
    _onSpecialKey = onSpecialKey;
  }

  static void detachImeCallbacks() {
    _onCommitText = null;
    _onSpecialKey = null;
  }

  static void attachHwVideoReadyCallback(
    void Function(int display, int width, int height) onReady,
  ) {
    _ensureHandler();
    _onHwVideoReady = onReady;
  }

  static void detachHwVideoReadyCallback() {
    _onHwVideoReady = null;
  }

  static Future<int?> acquireHwVideoTexture(int display) async {
    if (!isAndroid || isWeb) return null;
    _ensureHandler();
    try {
      final tid = await _channel.invokeMethod<dynamic>(
          'acquire_hw_video_texture', display);
      return (tid as num?)?.toInt();
    } catch (e) {
      debugPrint('acquire_hw_video_texture($display) failed: $e');
      return null;
    }
  }

  static Future<void> releaseHwVideoTexture(int display) async {
    if (!isAndroid || isWeb) return;
    try {
      await _channel.invokeMethod('release_hw_video_texture', display);
    } catch (e) {
      debugPrint('release_hw_video_texture($display) failed: $e');
    }
  }

  static Future<void> releaseAllHwVideoTextures() async {
    if (!isAndroid || isWeb) return;
    try {
      await _channel.invokeMethod('release_all_hw_video_textures');
    } catch (e) {
      debugPrint('release_all_hw_video_textures failed: $e');
    }
  }

  static Future<void> lockNonRemotePortrait() async {
    _remoteSessionActive = false;
    if (!isMobile || isWeb) return;
    final tablet = isTabletDevice();
    if (tablet) {
      unawaited(SystemChrome.setPreferredOrientations([]));
      if (isAndroid) {
        try {
          await _channel.invokeMethod('set_screen_orientation', 'unspecified');
        } catch (e) {
          debugPrint('set_screen_orientation(unspecified) failed: $e');
        }
      }
      return;
    }
    unawaited(
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
    if (isAndroid) {
      try {
        await _channel.invokeMethod('set_screen_orientation', 'portrait');
      } catch (e) {
        debugPrint('set_screen_orientation(portrait) failed: $e');
      }
    }
  }

  static Future<void> applyRemoteOrientation(
      MobileRemoteOrientationMode mode) async {
    _remoteSessionActive = true;
    if (!isMobile || isWeb) return;

    switch (mode) {
      case MobileRemoteOrientationMode.auto:
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]));
        if (isAndroid) {
          try {
            await _channel.invokeMethod('set_screen_orientation', 'sensor');
          } catch (e) {
            debugPrint('set_screen_orientation(sensor) failed: $e');
          }
        }
        break;
      case MobileRemoteOrientationMode.landscape:
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]));
        if (isAndroid) {
          try {
            await _channel.invokeMethod('set_screen_orientation', 'landscape');
          } catch (e) {
            debugPrint('set_screen_orientation(landscape) failed: $e');
          }
        }
        break;
      case MobileRemoteOrientationMode.portrait:
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]));
        if (isAndroid) {
          try {
            await _channel.invokeMethod(
                'set_screen_orientation', 'remote_portrait');
          } catch (e) {
            debugPrint('set_screen_orientation(remote_portrait) failed: $e');
          }
        }
        break;
    }
  }

  static Future<bool> showRemoteIme() async {
    if (!isAndroid) return false;
    _ensureHandler();
    try {
      final ok = await _channel.invokeMethod<bool>('show_remote_ime');
      return ok == true;
    } catch (e) {
      debugPrint('show_remote_ime failed: $e');
      return false;
    }
  }

  static Future<void> hideRemoteIme() async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('hide_remote_ime');
    } catch (e) {
      debugPrint('hide_remote_ime failed: $e');
    }
  }
}
