import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../common.dart' hide Dialog;
import '../../common/formatter/id_formatter.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';

/// Opens the Modern split Control Center dialog (split Control Center layout).
Future<void> showRemoteControlCenterDialog({
  required BuildContext context,
  required String id,
  required FFI ffi,
  int initialTab = 0, // 0: 显示与低延迟, 1: 键鼠与快捷键, 2: 网络与诊断
}) async {
  var activeTab = initialTab;
  var lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
  var selectedFps = 60;
  var selectedQuality = 'balanced';
  var currentKbMode =
      await bind.sessionGetKeyboardMode(sessionId: ffi.sessionId) ??
          kKeyLegacyMode;
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final panelBg = isDark ? const Color(0xFF151F32) : Colors.white;
          final railBg =
              isDark ? const Color(0xFF101827) : const Color(0xFFF3F7FB);
          final lineColor =
              isDark ? const Color(0xFF253552) : const Color(0xFFE4ECF4);
          final textPrimary = isDark ? Colors.white : const Color(0xFF141D30);
          final textMuted = isDark ? Colors.white60 : const Color(0xFF6B778C);
          final q = ffi.qualityMonitorModel.data;
          final specs = ffi.inputModel.remoteShortcutList;
          final systemSpecs =
              specs.where((s) => s.category == 'system').toList();
          final editSpecs = specs.where((s) => s.category == 'edit').toList();

          Widget railItem(int idx, IconData icon, String label) {
            final selected = activeTab == idx;
            return InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => setState(() => activeTab = idx),
              child: Container(
                height: 38,
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: selected
                      ? MyTheme.accent.withOpacity(0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  children: [
                    Icon(icon,
                        size: 17,
                        color: selected ? MyTheme.accent : textMuted),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: TextStyle(
                        color: selected ? MyTheme.accent : textPrimary,
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          Widget segmented<T>({
            required List<(T, String)> items,
            required T current,
            required ValueChanged<T> onSelect,
          }) {
            return Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: railBg,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: lineColor),
              ),
              child: Row(
                children: items.map((item) {
                  final active = item.$1 == current;
                  return Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(7),
                      onTap: () => onSelect(item.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active ? panelBg : Colors.transparent,
                          borderRadius: BorderRadius.circular(7),
                          boxShadow: active && !isDark
                              ? [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.06),
                                    blurRadius: 4,
                                    offset: const Offset(0, 1),
                                  ),
                                ]
                              : null,
                        ),
                        child: Text(
                          item.$2,
                          style: TextStyle(
                            color: active ? MyTheme.accent : textMuted,
                            fontSize: 12.5,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            );
          }

          return Dialog(
            backgroundColor: panelBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: lineColor),
            ),
            child: SizedBox(
              width: 560,
              height: 450,
              child: Column(
                children: [
                  // Header
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                    child: Row(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('控制中心',
                                style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800)),
                            Text('RustDesk 远程控制 · 设备 ${formatID(id)}',
                                style:
                                    TextStyle(color: textMuted, fontSize: 11.5)),
                          ],
                        ),
                        const Spacer(),
                        IconButton(
                          icon: Icon(Icons.close_rounded, color: textMuted),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 1, color: lineColor),

                  // Split body
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Left navigation rail
                        Container(
                          width: 132,
                          color: railBg,
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            children: [
                              railItem(0, Icons.monitor_rounded, '显示画质'),
                              railItem(1, Icons.keyboard_rounded, '键鼠操控'),
                              railItem(2, Icons.network_check_rounded, '网络延迟'),
                            ],
                          ),
                        ),
                        Container(width: 1, color: lineColor),

                        // Right settings content
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (activeTab == 0) ...[
                                  Text('画质',
                                      style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  segmented<String>(
                                    current: selectedQuality,
                                    items: const [
                                      ('best', '原画超清'),
                                      ('balanced', '高清均衡'),
                                      ('low', '省流极速'),
                                    ],
                                    onSelect: (v) async {
                                      selectedQuality = v;
                                      await bind.sessionSetImageQuality(
                                          sessionId: ffi.sessionId, value: v);
                                      setState(() {});
                                      showToast('画质已切换');
                                    },
                                  ),
                                  const SizedBox(height: 16),
                                  Text('帧率上限',
                                      style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  segmented<int>(
                                    current: selectedFps,
                                    items: const [
                                      (30, '30 帧'),
                                      (60, '60 帧'),
                                      (90, '90 帧'),
                                      (120, '120 帧'),
                                    ],
                                    onSelect: (fps) async {
                                      selectedFps = fps;
                                      await bind.sessionSetCustomFps(
                                          sessionId: ffi.sessionId, fps: fps);
                                      setState(() {});
                                      showToast('目标帧率已切换至 $fps 帧');
                                    },
                                  ),
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: railBg,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: lineColor),
                                    ),
                                    child: SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      activeColor: MyTheme.accent,
                                      title: Text('低延迟零积压模式',
                                          style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700)),
                                      subtitle: Text(
                                        '关键帧到达即清空旧队列，优先呈现最新画面',
                                        style: TextStyle(
                                            color: textMuted, fontSize: 11.5),
                                      ),
                                      value: lowLatency,
                                      onChanged: (v) async {
                                        await mainSetLocalBoolOption(
                                            kOptionLowLatency, v);
                                        lowLatency = v;
                                        setState(() {});
                                        showToast(
                                            v ? '低延迟模式已开启' : '低延迟模式已关闭');
                                      },
                                    ),
                                  ),
                                ],
                                if (activeTab == 1) ...[
                                  Text('键盘映射模式（推荐 Map 模式直传系统与游戏键位）',
                                      style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  segmented<String>(
                                    current: currentKbMode,
                                    items: const [
                                      (kKeyMapMode, 'Map 物理映射'),
                                      (kKeyTranslateMode, 'Translate'),
                                      (kKeyLegacyMode, 'Legacy'),
                                    ],
                                    onSelect: (mode) async {
                                      await bind.sessionSetKeyboardMode(
                                          sessionId: ffi.sessionId,
                                          value: mode);
                                      await ffi.inputModel.updateKeyboardMode();
                                      currentKbMode = mode;
                                      setState(() {});
                                      showToast('键盘模式已切换');
                                    },
                                  ),
                                  const SizedBox(height: 14),
                                  Text('系统与窗口组合键',
                                      style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: systemSpecs.map((spec) {
                                      return ActionChip(
                                        backgroundColor:
                                            MyTheme.accent.withOpacity(0.1),
                                        side: BorderSide(
                                            color: MyTheme.accent
                                                .withOpacity(0.35)),
                                        label: Text(spec.label,
                                            style: const TextStyle(
                                                color: MyTheme.accent,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700)),
                                        onPressed: () async {
                                          await ffi.inputModel
                                              .sendRemoteShortcutSpec(spec);
                                          showToast('已发送 ${spec.label}');
                                        },
                                      );
                                    }).toList(),
                                  ),
                                  const SizedBox(height: 14),
                                  Text('常用编辑组合键',
                                      style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: editSpecs.map((spec) {
                                      return ActionChip(
                                        backgroundColor: railBg,
                                        side: BorderSide(color: lineColor),
                                        label: Text(spec.label,
                                            style: TextStyle(
                                                color: textPrimary,
                                                fontSize: 12)),
                                        onPressed: () async {
                                          await ffi.inputModel
                                              .sendRemoteShortcutSpec(spec);
                                          showToast('已发送 ${spec.label}');
                                        },
                                      );
                                    }).toList(),
                                  ),
                                ],
                                if (activeTab == 2) ...[
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: railBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: lineColor),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceAround,
                                      children: [
                                        _statCell(
                                            '画面延迟',
                                            q.delay != null
                                                ? '${q.delay} ms'
                                                : '--',
                                            textPrimary,
                                            textMuted),
                                        _statCell(
                                            '实时帧率',
                                            q.fps != null
                                                ? '${q.fps} FPS'
                                                : '--',
                                            textPrimary,
                                            textMuted),
                                        _statCell(
                                            '编解码器',
                                            q.codecFormat ?? '--',
                                            textPrimary,
                                            textMuted),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  OutlinedButton.icon(
                                    onPressed: () {
                                      bind.sessionRefresh(
                                          sessionId: ffi.sessionId,
                                          display:
                                              ffi.ffiModel.pi.currentDisplay);
                                      showToast('已请求刷新关键帧');
                                    },
                                    icon: const Icon(Icons.refresh_rounded,
                                        size: 17),
                                    label: const Text('立即刷新关键帧并清空缓冲'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Container(height: 1, color: lineColor),
                  // Footer actions
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            bind.sessionRefresh(
                                sessionId: ffi.sessionId,
                                display: ffi.ffiModel.pi.currentDisplay);
                            showToast('已刷新画面');
                          },
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('刷新画面'),
                        ),
                        const Spacer(),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: MyTheme.accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

Widget _statCell(
    String label, String value, Color textPrimary, Color textMuted) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value,
          style: TextStyle(
              color: textPrimary, fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 2),
      Text(label, style: TextStyle(color: textMuted, fontSize: 11.5)),
    ],
  );
}

/// Compact live low-latency + FPS/RTT pill rendered directly on the desktop remote toolbar.
class DesktopLowLatencyButton extends StatefulWidget {
  final String id;
  final FFI ffi;

  const DesktopLowLatencyButton({
    Key? key,
    required this.id,
    required this.ffi,
  }) : super(key: key);

  @override
  State<DesktopLowLatencyButton> createState() =>
      _DesktopLowLatencyButtonState();
}

class _DesktopLowLatencyButtonState extends State<DesktopLowLatencyButton> {
  @override
  Widget build(BuildContext context) {
    final lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
    return ChangeNotifierProvider.value(
      value: widget.ffi.qualityMonitorModel,
      child: Consumer<QualityMonitorModel>(
        builder: (context, qModel, _) {
          final delay = qModel.data.delay;
          final fps = qModel.data.fps;
          final parts = <String>[
            lowLatency ? '低延迟' : '标准',
            if (fps != null && fps.isNotEmpty) '${fps}fps',
            if (delay != null && delay.isNotEmpty) '${delay}ms',
          ];
          return Tooltip(
            message: '打开控制中心（画质 / 帧率 / 低延迟）',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () async {
                await showRemoteControlCenterDialog(
                  context: context,
                  id: widget.id,
                  ffi: widget.ffi,
                  initialTab: 0,
                );
                if (mounted) setState(() {});
              },
              child: Container(
                height: 24,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: lowLatency
                      ? const Color(0xFF10B981).withOpacity(0.18)
                      : Colors.grey.withOpacity(0.22),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: lowLatency
                        ? const Color(0xFF10B981).withOpacity(0.6)
                        : Colors.grey.withOpacity(0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 14,
                      color: lowLatency ? const Color(0xFF10B981) : Colors.grey,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      parts.join(' · '),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: lowLatency
                            ? const Color(0xFF0EA571)
                            : Theme.of(context).textTheme.bodySmall?.color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Direct shortcut & keyboard-mode control button on the desktop remote toolbar.
class DesktopShortcutButton extends StatelessWidget {
  final String id;
  final FFI ffi;

  const DesktopShortcutButton({
    Key? key,
    required this.id,
    required this.ffi,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final ffiModel = Provider.of<FfiModel>(context);
    if (!ffiModel.keyboard ||
        ffiModel.viewOnly ||
        ffi.inputModel.isViewCamera) {
      return const Offstage();
    }
    return Tooltip(
      message: '打开控制中心 - 键鼠与组合键',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => showRemoteControlCenterDialog(
          context: context,
          id: id,
          ffi: ffi,
          initialTab: 1,
        ),
        child: Container(
          height: 24,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: MyTheme.accent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune_rounded, size: 13.5, color: Colors.white),
              SizedBox(width: 4),
              Text(
                '控制中心',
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
    );
  }
}
