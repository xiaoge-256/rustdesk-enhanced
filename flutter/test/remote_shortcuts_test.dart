import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/remote_shortcuts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows uses Alt for task switching and Ctrl for editing', () {
    expect(remoteShortcutLabels(kPeerPlatformWindows), {
      'Alt+Tab': 'VK_TAB',
      'Ctrl+A': 'VK_A',
      'Ctrl+C': 'VK_C',
      'Ctrl+V': 'VK_V',
      'Ctrl+Z': 'VK_Z',
      'Ctrl+S': 'VK_S',
    });
    expect(remoteShortcutModifiers(kPeerPlatformWindows, 'VK_TAB'),
        (alt: true, ctrl: false, shift: false, command: false));
    expect(remoteShortcutModifiers(kPeerPlatformWindows, 'VK_C'),
        (alt: false, ctrl: true, shift: false, command: false));

    final specs = remoteShortcutSpecs(kPeerPlatformWindows);
    expect(specs.any((s) => s.id == 'show_desktop' && s.command && s.key == 'VK_D'), isTrue);
    expect(specs.any((s) => s.id == 'task_manager' && s.ctrl && s.shift && s.key == 'VK_ESCAPE'), isTrue);
    expect(specs.any((s) => s.id == 'ctrl_alt_del' && s.useCtrlAltDel), isTrue);
    expect(specs.any((s) => s.id == 'start_menu' && s.key == 'Meta'), isTrue);
    expect(specs.any((s) => s.id == 'edit_c' && s.description == '复制'), isTrue);

    final macSpecs = remoteShortcutSpecs(kPeerPlatformMacOS);
    expect(macSpecs.any((s) => s.id == 'spotlight' && s.command && s.key == 'VK_SPACE'), isTrue);
    expect(macSpecs.any((s) => s.id == 'lock_screen' && s.ctrl && s.command && s.key == 'VK_Q'), isTrue);
  });

  test('Linux uses Alt for task switching and Ctrl for editing', () {
    expect(remoteShortcutLabels(kPeerPlatformLinux)['Alt+Tab'], 'VK_TAB');
    expect(remoteShortcutModifiers(kPeerPlatformLinux, 'VK_TAB'),
        (alt: true, ctrl: false, shift: false, command: false));
    expect(remoteShortcutModifiers(kPeerPlatformLinux, 'VK_S'),
        (alt: false, ctrl: true, shift: false, command: false));
  });

  test('Mac shortcuts use Command without Ctrl or Alt', () {
    expect(remoteShortcutLabels(kPeerPlatformMacOS), {
      'Cmd+Tab': 'VK_TAB',
      'Cmd+A': 'VK_A',
      'Cmd+C': 'VK_C',
      'Cmd+V': 'VK_V',
      'Cmd+Z': 'VK_Z',
      'Cmd+S': 'VK_S',
    });
    expect(remoteShortcutModifiers(kPeerPlatformMacOS, 'VK_TAB'),
        (alt: false, ctrl: false, shift: false, command: true));
    expect(remoteShortcutModifiers(kPeerPlatformMacOS, 'VK_V'),
        (alt: false, ctrl: false, shift: false, command: true));
  });

  test('unavailable and unknown shortcuts are not sent', () {
    expect(remoteShortcutLabels(kPeerPlatformAndroid).containsValue('VK_TAB'),
        isFalse);
    expect(remoteShortcutModifiers(kPeerPlatformAndroid, 'VK_TAB'), isNull);
    expect(remoteShortcutModifiers(kPeerPlatformWindows, 'VK_UNKNOWN'), isNull);
  });
}
