import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/utils/mobile_remote_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('computeNextManualOrientationMode', () {
    test('holding vertically in auto switches immediately to landscape', () {
      expect(
        computeNextManualOrientationMode(
          currentMode: MobileRemoteOrientationMode.auto,
          isCurrentlyLandscape: false,
        ),
        MobileRemoteOrientationMode.landscape,
      );
    });

    test('holding horizontally in auto switches immediately to portrait', () {
      expect(
        computeNextManualOrientationMode(
          currentMode: MobileRemoteOrientationMode.auto,
          isCurrentlyLandscape: true,
        ),
        MobileRemoteOrientationMode.portrait,
      );
    });

    test('manually locked landscape restores sensor auto-rotate', () {
      expect(
        computeNextManualOrientationMode(
          currentMode: MobileRemoteOrientationMode.landscape,
          isCurrentlyLandscape: true,
        ),
        MobileRemoteOrientationMode.auto,
      );
    });

    test('manually locked portrait restores sensor auto-rotate', () {
      expect(
        computeNextManualOrientationMode(
          currentMode: MobileRemoteOrientationMode.portrait,
          isCurrentlyLandscape: false,
        ),
        MobileRemoteOrientationMode.auto,
      );
    });
  });

  group('splitCommittedRemoteText', () {
    test('handles single Chinese voice-to-text sentence', () {
      final segments = splitCommittedRemoteText('今天天气真不错，我们去散步吧。');
      expect(segments, [
        const MobileImeSegment.text('今天天气真不错，我们去散步吧。'),
      ]);
    });

    test('splits multi-line voice-to-text with enter keys', () {
      final segments = splitCommittedRemoteText('第一行内容\r\n第二行内容\n');
      expect(segments, [
        const MobileImeSegment.text('第一行内容'),
        const MobileImeSegment.enter(),
        const MobileImeSegment.text('第二行内容'),
        const MobileImeSegment.enter(),
      ]);
    });

    test('maps standalone space to space key segment', () {
      expect(
        splitCommittedRemoteText(' '),
        [const MobileImeSegment.space()],
      );
    });
  });

  group('MobileImeTextProcessor', () {
    test(
        'emits voice-to-text sentence when finishComposingText clears composing without changing text',
        () {
      const sentinel = '11111111';
      final processor = MobileImeTextProcessor(initialBuffer: sentinel);

      // Step 1: IME streams voice recognition text while composing is active -> wait
      final streaming = processor.processValue(
        const TextEditingValue(
          text: '$sentinel你好世界今天天气很好',
          selection: TextSelection.collapsed(offset: 18),
          composing: TextRange(start: 8, end: 18),
        ),
      );
      expect(streaming.isEmpty, isTrue);

      // Step 2: IME calls finishComposingText() -> text is identical, composing becomes empty
      final committed = processor.processValue(
        const TextEditingValue(
          text: '$sentinel你好世界今天天气很好',
          selection: TextSelection.collapsed(offset: 18),
          composing: TextRange.empty,
        ),
      );
      expect(committed.backspaceCount, 0);
      expect(committed.segments, [
        const MobileImeSegment.text('你好世界今天天气很好'),
      ]);

      // Step 3: Subsequent redundant notification emits nothing
      final redundant = processor.processValue(
        const TextEditingValue(
          text: '$sentinel你好世界今天天气很好',
          selection: TextSelection.collapsed(offset: 18),
          composing: TextRange.empty,
        ),
      );
      expect(redundant.isEmpty, isTrue);
    });

    test('handles direct commitText and backspace reliably', () {
      const sentinel = '11111111';
      final processor = MobileImeTextProcessor(initialBuffer: sentinel);

      final added = processor.processValue(
        const TextEditingValue(
          text: '$sentinel语音输入测试',
          selection: TextSelection.collapsed(offset: 14),
        ),
      );
      expect(added.backspaceCount, 0);
      expect(added.segments, [const MobileImeSegment.text('语音输入测试')]);

      final deleted = processor.processValue(
        const TextEditingValue(
          text: '$sentinel语音输入测',
          selection: TextSelection.collapsed(offset: 13),
        ),
      );
      expect(deleted.backspaceCount, 1);
      expect(deleted.segments, isEmpty);
    });

    test('handles full buffer replacement by voice engine or paste', () {
      const sentinel = '11111111';
      final processor = MobileImeTextProcessor(initialBuffer: sentinel);

      final replaced = processor.processValue(
        const TextEditingValue(
          text: '整段替换的语音内容',
          selection: TextSelection.collapsed(offset: 9),
        ),
      );
      expect(replaced.backspaceCount, 0);
      expect(replaced.segments, [const MobileImeSegment.text('整段替换的语音内容')]);
    });
  });
}
