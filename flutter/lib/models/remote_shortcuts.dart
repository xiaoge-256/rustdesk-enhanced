import '../consts.dart';

class RemoteShortcutSpec {
  final String id;
  final String label;
  final String? description;
  final String key;
  final bool alt;
  final bool ctrl;
  final bool shift;
  final bool command;
  final bool useCtrlAltDel;
  final String category;

  const RemoteShortcutSpec({
    required this.id,
    required this.label,
    this.description,
    required this.key,
    this.alt = false,
    this.ctrl = false,
    this.shift = false,
    this.command = false,
    this.useCtrlAltDel = false,
    required this.category,
  });

  String get displayLabel =>
      description != null && description!.isNotEmpty ? '$label $description' : label;
}

/// Complete shortcut catalog aligned with Android 4.52.0 reverse-engineered sets
/// (`research/android-jadx/src/sources/p056db/a.java:126`), covering Windows/Linux
/// and macOS system + editing shortcuts.
List<RemoteShortcutSpec> remoteShortcutSpecs(String? platform) {
  final mac = platform == kPeerPlatformMacOS;
  final desktop = mac ||
      platform == kPeerPlatformWindows ||
      platform == kPeerPlatformLinux;
  final mod = mac ? 'Cmd' : 'Ctrl';

  return [
    if (desktop)
      RemoteShortcutSpec(
        id: 'switch_window',
        label: mac ? 'Cmd+Tab' : 'Alt+Tab',
        description: '切换应用',
        key: 'VK_TAB',
        alt: !mac,
        command: mac,
        category: 'system',
      ),
    if (platform == kPeerPlatformWindows) ...[
      const RemoteShortcutSpec(
        id: 'show_desktop',
        label: 'Win+D',
        description: '桌面',
        key: 'VK_D',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'task_view',
        label: 'Win+Tab',
        description: '所有窗口',
        key: 'VK_TAB',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'task_manager',
        label: 'Ctrl+Shift+Esc',
        description: '任务管理器',
        key: 'VK_ESCAPE',
        ctrl: true,
        shift: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'ctrl_alt_del',
        label: 'Ctrl+Alt+Del',
        description: '安全菜单',
        key: 'VK_DELETE',
        ctrl: true,
        alt: true,
        useCtrlAltDel: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'close_window',
        label: 'Alt+F4',
        description: '关闭窗口',
        key: 'VK_F4',
        alt: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'lock_screen',
        label: 'Win+L',
        description: '锁屏',
        key: 'VK_L',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'start_menu',
        label: 'Win',
        description: '开始菜单',
        key: 'Meta',
        category: 'system',
      ),
    ],
    if (mac) ...[
      const RemoteShortcutSpec(
        id: 'spotlight',
        label: 'Cmd+Space',
        description: '聚焦搜索',
        key: 'VK_SPACE',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'close_window',
        label: 'Cmd+Q',
        description: '退出应用',
        key: 'VK_Q',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'minimize_window',
        label: 'Cmd+M',
        description: '最小化',
        key: 'VK_M',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'hide_app',
        label: 'Cmd+H',
        description: '隐藏应用',
        key: 'VK_H',
        command: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'lock_screen',
        label: 'Ctrl+Cmd+Q',
        description: '锁屏',
        key: 'VK_Q',
        ctrl: true,
        command: true,
        category: 'system',
      ),
    ],
    if (platform == kPeerPlatformLinux) ...[
      const RemoteShortcutSpec(
        id: 'close_window',
        label: 'Alt+F4',
        description: '关闭窗口',
        key: 'VK_F4',
        alt: true,
        category: 'system',
      ),
      const RemoteShortcutSpec(
        id: 'ctrl_alt_del',
        label: 'Ctrl+Alt+Del',
        description: '安全菜单',
        key: 'VK_DELETE',
        ctrl: true,
        alt: true,
        useCtrlAltDel: true,
        category: 'system',
      ),
    ],
    const RemoteShortcutSpec(
      id: 'escape',
      label: 'Esc',
      description: '返回',
      key: 'VK_ESCAPE',
      category: 'system',
    ),
    const RemoteShortcutSpec(
      id: 'tab_key',
      label: 'Tab',
      description: '切换焦点',
      key: 'VK_TAB',
      category: 'system',
    ),
    RemoteShortcutSpec(
      id: 'edit_c',
      label: '$mod+C',
      description: '复制',
      key: 'VK_C',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_v',
      label: '$mod+V',
      description: '粘贴',
      key: 'VK_V',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_x',
      label: '$mod+X',
      description: '剪切',
      key: 'VK_X',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_a',
      label: '$mod+A',
      description: '全选',
      key: 'VK_A',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_z',
      label: '$mod+Z',
      description: '撤销',
      key: 'VK_Z',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_s',
      label: '$mod+S',
      description: '保存',
      key: 'VK_S',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_f',
      label: '$mod+F',
      description: '查找',
      key: 'VK_F',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
    RemoteShortcutSpec(
      id: 'edit_w',
      label: '$mod+W',
      description: '关闭标签',
      key: 'VK_W',
      ctrl: !mac,
      command: mac,
      category: 'edit',
    ),
  ];
}

Map<String, String> remoteShortcutLabels(String? platform) {
  final mac = platform == kPeerPlatformMacOS;
  final modifier = mac ? 'Cmd' : 'Ctrl';
  return {
    if (mac ||
        platform == kPeerPlatformWindows ||
        platform == kPeerPlatformLinux)
      (mac ? 'Cmd+Tab' : 'Alt+Tab'): 'VK_TAB',
    for (final key in ['A', 'C', 'V', 'Z', 'S']) '$modifier+$key': 'VK_$key',
  };
}

({bool alt, bool ctrl, bool shift, bool command})? remoteShortcutModifiers(
    String? platform, String key) {
  if (!remoteShortcutLabels(platform).containsValue(key)) return null;
  final mac = platform == kPeerPlatformMacOS;
  final switchWindow = key == 'VK_TAB';
  return (
    alt: switchWindow && !mac,
    ctrl: !switchWindow && !mac,
    shift: false,
    command: mac,
  );
}
