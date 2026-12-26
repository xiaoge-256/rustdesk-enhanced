import 'dart:typed_data';

import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _blankRgba(int w, int h) => Uint8List(w * h * 4);

void _setOpaque(Uint8List rgba, int w, int x, int y) {
  final idx = (y * w + x) * 4;
  rgba[idx] = 255;
  rgba[idx + 1] = 255;
  rgba[idx + 2] = 255;
  rgba[idx + 3] = 255;
}

void main() {
  test('detects standard Windows/macOS I-beam text cursor', () {
    const w = 32;
    const h = 32;
    final rgba = _blankRgba(w, h);
    // Draw a 9x20 I-beam centered at (16, 16): top cap, thin vertical stem, bottom cap
    for (int x = 12; x <= 20; x++) {
      _setOpaque(rgba, w, x, 6);
      _setOpaque(rgba, w, x, 25);
    }
    for (int y = 7; y <= 24; y++) {
      _setOpaque(rgba, w, 16, y);
    }
    expect(
      CursorModel.detectTextInputCursorFromRgba(rgba, w, h, 16, 16),
      isTrue,
    );
  });

  test('does not misclassify standard arrow cursor as text input', () {
    const w = 32;
    const h = 32;
    final rgba = _blankRgba(w, h);
    // Draw standard top-left arrow triangle with hotspot at (0, 0)
    for (int y = 0; y < 18; y++) {
      for (int x = 0; x <= y && x < 14; x++) {
        _setOpaque(rgba, w, x, y);
      }
    }
    expect(
      CursorModel.detectTextInputCursorFromRgba(rgba, w, h, 0, 0),
      isFalse,
    );
  });

  test('does not misclassify thick square/wait cursor as text input', () {
    const w = 32;
    const h = 32;
    final rgba = _blankRgba(w, h);
    for (int y = 6; y < 26; y++) {
      for (int x = 6; x < 26; x++) {
        _setOpaque(rgba, w, x, y);
      }
    }
    expect(
      CursorModel.detectTextInputCursorFromRgba(rgba, w, h, 16, 16),
      isFalse,
    );
  });
}
