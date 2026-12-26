import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/peers_view.dart';
import '../../consts.dart';
import '../../mobile/widgets/peer_thumbnail_store.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../pages/desktop_setting_page.dart';

enum _ModernDesktopSection {
  myDevice,
  allDevices,
  remoteAssist,
  favorites,
}

class _QuickLaunchItem {
  final String name;
  final String id;

  const _QuickLaunchItem({required this.name, required this.id});
}

/// Glacier-white single-topbar desktop shell matching the clean two-pane remote control UX,
/// branded strictly as RustDesk and backed by real RustDesk sessions, peers, and host services.
class ModernDesktopShell extends StatefulWidget {
  final Widget? banner;

  const ModernDesktopShell({Key? key, this.banner}) : super(key: key);

  @override
  State<ModernDesktopShell> createState() => _ModernDesktopShellState();
}

class _ModernDesktopShellState extends State<ModernDesktopShell> {
  _ModernDesktopSection _section = _ModernDesktopSection.myDevice;
  bool _devicesExpanded = true;
  bool _assistExpanded = true;
  String? _selectedPeerId; // null => local machine

  late final Peers _recentPeers;
  late final Peers _favPeers;
  late final Peers _lanPeers;

  final _partnerIdController = IDTextEditingController();
  final _partnerPasswordController = TextEditingController();
  final _partnerIdFocus = FocusNode();

  bool _lowLatency = true;
  final Set<String> _favIdSet = <String>{};
  final List<_QuickLaunchItem> _quickLaunchItems = <_QuickLaunchItem>[];
  Timer? _onlineTimer;
  File? _localWallpaperFile;
  DateTime? _localWallpaperMtime;

  @override
  void initState() {
    super.initState();
    _lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
    _recentPeers = Peers(
      name: 'modern_desktop_recent',
      getInitPeers: null,
      loadEvent: LoadEvent.recent,
    )..addListener(_onPeersChanged);
    _favPeers = Peers(
      name: 'modern_desktop_fav',
      getInitPeers: null,
      loadEvent: LoadEvent.favorite,
    )..addListener(_onPeersChanged);
    _lanPeers = Peers(
      name: 'modern_desktop_lan',
      getInitPeers: null,
      loadEvent: LoadEvent.lan,
    )..addListener(_onPeersChanged);

    _checkLocalWallpaper();
    _refreshAllPeers();
    _onlineTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _queryPeerOnlineStates();
      if (_checkLocalWallpaper() && mounted) {
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final lastId = await bind.mainGetLastRemoteId();
      if (mounted && lastId.isNotEmpty && _partnerIdController.id.isEmpty) {
        setState(() {
          _partnerIdController.id = lastId;
        });
      }
    });
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    _recentPeers.removeListener(_onPeersChanged);
    _favPeers.removeListener(_onPeersChanged);
    _lanPeers.removeListener(_onPeersChanged);
    _recentPeers.dispose();
    _favPeers.dispose();
    _lanPeers.dispose();
    _partnerIdController.dispose();
    _partnerPasswordController.dispose();
    _partnerIdFocus.dispose();
    super.dispose();
  }

  void _onPeersChanged() {
    if (!mounted) return;
    _favIdSet
      ..clear()
      ..addAll(_favPeers.peers.map((e) => e.id));
    for (final p in _mergedRemotePeers()) {
      PeerThumbnailStore.loadThumbnail(p.id).then((f) {
        if (f != null && mounted) setState(() {});
      });
      PeerThumbnailStore.syncRemoteWallpaper(p.id);
    }
    _queryPeerOnlineStates();
    setState(() {});
  }

  void _queryPeerOnlineStates() {
    final ids = _mergedRemotePeers()
        .map((e) => e.id.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    try {
      bind.queryOnlines(ids: ids);
    } catch (_) {}
  }

  bool _checkLocalWallpaper({bool forceEvict = false}) {
    final wp = PeerThumbnailStore.localWindowsWallpaperFile();
    DateTime? mtime;
    if (wp != null) {
      try {
        mtime = wp.lastModifiedSync();
      } catch (_) {}
    }
    final changed =
        wp?.path != _localWallpaperFile?.path || mtime != _localWallpaperMtime;
    if (changed || forceEvict) {
      if (wp != null) {
        FileImage(wp).evict();
      }
      _localWallpaperFile = wp;
      _localWallpaperMtime = mtime;
    }
    if (wp == null) {
      final myId = gFFI.serverModel.serverId.text.replaceAll(' ', '').trim();
      if (myId.isNotEmpty && myId != '-') {
        PeerThumbnailStore.syncRemoteWallpaper(myId);
      }
    }
    return changed;
  }

  Future<void> _refreshAllPeers() async {
    _checkLocalWallpaper(forceEvict: true);
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    bind.mainLoadLanPeers();
    bind.mainDiscover();
    try {
      final favs = await bind.mainGetFav();
      if (mounted) {
        setState(() {
          _favIdSet
            ..clear()
            ..addAll(favs);
        });
      }
    } catch (_) {}
    Future.delayed(const Duration(milliseconds: 350), () {
      _queryPeerOnlineStates();
      for (final p in _mergedRemotePeers()) {
        PeerThumbnailStore.syncRemoteWallpaper(p.id, force: true);
      }
    });
  }

  List<Peer> _mergedRemotePeers() {
    final myId = gFFI.serverModel.serverId.text.replaceAll(' ', '').trim();
    final map = <String, Peer>{};
    for (final list in [_favPeers.peers, _recentPeers.peers, _lanPeers.peers]) {
      for (final p in list) {
        final cleanId = p.id.replaceAll(' ', '').trim();
        if (cleanId.isEmpty) continue;
        if (myId.isNotEmpty && myId != '-' && cleanId == myId) continue;
        final existing = map[p.id];
        if (existing == null || (p.online && !existing.online)) {
          map[p.id] = p;
        }
      }
    }
    return map.values.toList();
  }

  Peer? _findPeerById(String? id) {
    if (id == null) return null;
    for (final p in _mergedRemotePeers()) {
      if (p.id == id) return p;
    }
    return null;
  }

  String _peerDisplayName(Peer p) {
    if (p.alias.trim().isNotEmpty) return p.alias.trim();
    if (p.hostname.trim().isNotEmpty) return p.hostname.trim();
    if (p.username.trim().isNotEmpty) return p.username.trim();
    return formatID(p.id);
  }

  bool _isMobilePeer(Peer p) {
    final plat = p.platform.toLowerCase();
    return plat.contains('android') || plat.contains('ios');
  }

  Future<void> _toggleFavorite(String rawId) async {
    final id = rawId.replaceAll(' ', '').trim();
    if (id.isEmpty) return;
    final favs = (await bind.mainGetFav()).toList();
    bool added;
    if (favs.contains(id)) {
      favs.remove(id);
      added = false;
    } else {
      favs.add(id);
      added = true;
    }
    await bind.mainStoreFav(favs: favs);
    bind.mainLoadFavPeers();
    if (!mounted) return;
    setState(() {
      if (added) {
        _favIdSet.add(id);
      } else {
        _favIdSet.remove(id);
      }
    });
    showToast(added ? '已添加到收藏设备' : '已取消收藏');
  }

  Future<void> _toggleLowLatency() async {
    final next = !_lowLatency;
    await mainSetLocalBoolOption(kOptionLowLatency, next);
    if (!mounted) return;
    setState(() => _lowLatency = next);
    showToast(next ? '低延迟模式已开启' : '低延迟模式已关闭');
  }

  void _connectTo(
    String rawId, {
    String? password,
    bool isFileTransfer = false,
    bool isTerminal = false,
    bool isTcpTunneling = false,
    bool viewOnly = false,
  }) {
    final id = rawId.replaceAll(' ', '').trim();
    if (id.isEmpty) {
      showToast('请输入伙伴的设备ID');
      _partnerIdFocus.requestFocus();
      return;
    }
    if (!isFileTransfer && !isTerminal && !isTcpTunneling) {
      bind.mainSetPeerOptionSync(
          id: id, key: kOptionViewOnly, value: viewOnly ? 'Y' : '');
    }
    final pwd = password?.trim();
    connect(
      context,
      id,
      password: (pwd != null && pwd.isNotEmpty) ? pwd : null,
      isFileTransfer: isFileTransfer,
      isTerminal: isTerminal,
      isTcpTunneling: isTcpTunneling,
    );
  }

  void _showAddFavoriteDialog() {
    final idCtrl = IDTextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('添加收藏设备',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('伙伴的设备 ID',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                TextField(
                  controller: idCtrl,
                  autofocus: true,
                  inputFormatters: [IDTextInputFormatter()],
                  decoration: const InputDecoration(
                    hintText: '请输入设备ID',
                    prefixIcon: Icon(Icons.devices_rounded, size: 18),
                  ),
                  onSubmitted: (_) async {
                    final clean = idCtrl.id.replaceAll(' ', '').trim();
                    if (clean.isEmpty) return;
                    Navigator.of(ctx).pop();
                    if (!_favIdSet.contains(clean)) {
                      await _toggleFavorite(clean);
                    }
                  },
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
              onPressed: () async {
                final clean = idCtrl.id.replaceAll(' ', '').trim();
                if (clean.isEmpty) {
                  showToast('请输入设备ID');
                  return;
                }
                Navigator.of(ctx).pop();
                if (!_favIdSet.contains(clean)) {
                  await _toggleFavorite(clean);
                } else {
                  showToast('该设备已在收藏列表中');
                }
              },
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
  }

  void _showAddQuickLaunchDialog() {
    final nameCtrl = TextEditingController();
    final idCtrl = IDTextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('添加快速启动设备',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('设备名称 / 备注',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '例如：办公室主力机'),
                ),
                const SizedBox(height: 12),
                const Text('设备 ID',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  controller: idCtrl,
                  inputFormatters: [IDTextInputFormatter()],
                  decoration: const InputDecoration(hintText: '请输入设备ID'),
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
              onPressed: () async {
                final clean = idCtrl.id.replaceAll(' ', '').trim();
                if (clean.isEmpty) {
                  showToast('请输入设备ID');
                  return;
                }
                final label = nameCtrl.text.trim().isEmpty
                    ? formatID(clean)
                    : nameCtrl.text.trim();
                Navigator.of(ctx).pop();
                setState(() {
                  _quickLaunchItems
                      .removeWhere((item) => item.id == clean);
                  _quickLaunchItems
                      .add(_QuickLaunchItem(name: label, id: clean));
                });
                if (!_favIdSet.contains(clean)) {
                  await _toggleFavorite(clean);
                }
              },
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sidebarBg =
        isDark ? const Color(0xFF111927) : const Color(0xFFF0F5F8);
    final contentBg = isDark ? const Color(0xFF0C121D) : Colors.white;
    final lineColor =
        isDark ? const Color(0xFF213049) : const Color(0xFFE7EDF3);

    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, serverModel, _) {
          return ValueListenableBuilder<int>(
            valueListenable: PeerThumbnailStore.version,
            builder: (_, __, ___) {
              return Container(
                color: contentBg,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSidebar(
                        context, serverModel, sidebarBg, lineColor, isDark),
                    Container(width: 1, color: lineColor),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (widget.banner != null) widget.banner!,
                          Expanded(
                            child: _buildActivePage(
                                context, serverModel, isDark, lineColor),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildSidebar(
    BuildContext context,
    ServerModel serverModel,
    Color sidebarBg,
    Color lineColor,
    bool isDark,
  ) {
    final remotePeers = _mergedRemotePeers();
    final localHost = Platform.localHostname;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1D2432);

    return Container(
      width: 218,
      color: sidebarBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          // Clean minimalist tree navigation (matching official sidebar proportions)
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _navGroupHeader(
                  icon: Icons.devices_outlined,
                  label: '我的设备',
                  expanded: _devicesExpanded,
                  isDark: isDark,
                  onTap: () => setState(() {
                    _devicesExpanded = !_devicesExpanded;
                  }),
                ),
                if (_devicesExpanded) ...[
                  const SizedBox(height: 2),
                  _navDeviceItem(
                    name: localHost,
                    online: true,
                    selected: _section == _ModernDesktopSection.myDevice &&
                        _selectedPeerId == null,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _selectedPeerId = null;
                      _section = _ModernDesktopSection.myDevice;
                    }),
                  ),
                  for (final peer in remotePeers.take(5))
                    _navDeviceItem(
                      name: _peerDisplayName(peer),
                      online: peer.online,
                      selected: _section == _ModernDesktopSection.myDevice &&
                          _selectedPeerId == peer.id,
                      isDark: isDark,
                      onTap: () => setState(() {
                        _selectedPeerId = peer.id;
                        _section = _ModernDesktopSection.myDevice;
                      }),
                    ),
                  _navSubItem(
                    icon: Icons.grid_view_rounded,
                    iconColor: MyTheme.accent,
                    label: '全部设备',
                    selected: _section == _ModernDesktopSection.allDevices,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _section = _ModernDesktopSection.allDevices;
                    }),
                  ),
                ],
                const SizedBox(height: 12),
                _navGroupHeader(
                  icon: Icons.connected_tv_outlined,
                  label: '远程协助',
                  expanded: _assistExpanded,
                  isDark: isDark,
                  onTap: () => setState(() {
                    _assistExpanded = !_assistExpanded;
                  }),
                ),
                if (_assistExpanded) ...[
                  const SizedBox(height: 2),
                  _navSubItem(
                    icon: Icons.phonelink_rounded,
                    iconColor: MyTheme.accent,
                    label: '开始协助',
                    selected: _section == _ModernDesktopSection.remoteAssist,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _section = _ModernDesktopSection.remoteAssist;
                    }),
                  ),
                  _navSubItem(
                    icon: Icons.bookmark_rounded,
                    iconColor: MyTheme.accent,
                    label: '收藏设备',
                    selected: _section == _ModernDesktopSection.favorites,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _section = _ModernDesktopSection.favorites;
                    }),
                  ),
                ],
              ],
            ),
          ),

          // Minimal bottom Settings item matching official sidebar
          Container(height: 1, color: lineColor),
          if (DesktopSettingPage.tabKeys.isNotEmpty &&
              !bind.isDisableSettings())
            InkWell(
              onTap: () => DesktopSettingPage.switch2page(
                  DesktopSettingPage.tabKeys.first),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                child: Row(
                  children: [
                    Icon(Icons.settings_outlined,
                        size: 18, color: textPrimary),
                    const SizedBox(width: 10),
                    Text(
                      '设置',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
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

  Widget _navGroupHeader({
    required IconData icon,
    required String label,
    required bool expanded,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final fg = isDark ? Colors.white : const Color(0xFF1D2432);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: fg.withOpacity(0.85)),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 17,
              color: isDark ? Colors.white54 : const Color(0xFF8893A5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navSubItem({
    required IconData icon,
    required Color iconColor,
    required String label,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final selectedBg =
        isDark ? const Color(0xFF1B2B49) : const Color(0xFFE3EAF1);
    final fg = isDark ? Colors.white : const Color(0xFF222B3B);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: selected ? selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 16,
                decoration: BoxDecoration(
                  color: selected ? MyTheme.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(width: 24),
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navDeviceItem({
    required String name,
    required bool online,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final selectedBg =
        isDark ? const Color(0xFF1B2B49) : const Color(0xFFE3EAF1);
    final fg = isDark ? Colors.white : const Color(0xFF222B3B);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: selected ? selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 16,
                decoration: BoxDecoration(
                  color: selected ? MyTheme.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(width: 24),
              Icon(
                Icons.window_rounded,
                size: 16,
                color: online
                    ? MyTheme.accent
                    : (isDark ? Colors.white38 : const Color(0xFF9AA4B2)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActivePage(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
    Color lineColor,
  ) {
    return switch (_section) {
      _ModernDesktopSection.myDevice =>
        _buildMyDeviceDetailPage(context, serverModel, isDark, lineColor),
      _ModernDesktopSection.allDevices =>
        _buildAllDevicesPage(context, serverModel, isDark, lineColor),
      _ModernDesktopSection.remoteAssist =>
        _buildRemoteAssistPage(context, serverModel, isDark, lineColor),
      _ModernDesktopSection.favorites =>
        _buildFavoritesPage(context, isDark, lineColor),
    };
  }

  /// Default landing page: 1:1 matching official "我的设备" layout (status badge + title + preview card + 5-item bar + dashed "快速启动")
  Widget _buildMyDeviceDetailPage(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
    Color lineColor,
  ) {
    final peer = _findPeerById(_selectedPeerId);
    final isLocal = peer == null;
    final deviceName = isLocal ? Platform.localHostname : _peerDisplayName(peer);
    final deviceId = isLocal ? serverModel.serverId.text : formatID(peer.id);
    final online = isLocal ? true : peer.online;
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF222B3B);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF7B8596);
    final isFav = !isLocal && _favIdSet.contains(peer.id);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Title row: [状态胶囊] [设备名称] [⋮] ... [低延迟状态胶囊]
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: online
                          ? const Color(0xFF10B981).withOpacity(0.12)
                          : (isDark
                              ? const Color(0xFF253248)
                              : const Color(0xFFEBEEF2)),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isLocal ? '本机' : (online ? '在线' : '离线'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: online
                            ? const Color(0xFF0E9F6E)
                            : textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    tooltip: '更多操作',
                    icon: Icon(Icons.more_vert_rounded,
                        size: 20, color: textPrimary),
                    onSelected: (value) {
                      if (value == 'copy') {
                        Clipboard.setData(
                            ClipboardData(text: deviceId.replaceAll(' ', '')));
                        showToast('设备ID 已复制 ($deviceId)');
                      } else if (value == 'assist') {
                        setState(
                            () => _section = _ModernDesktopSection.remoteAssist);
                      } else if (value == 'refresh') {
                        _refreshAllPeers();
                        showToast('已刷新设备列表');
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'copy',
                        child: Text('复制设备ID ($deviceId)'),
                      ),
                      const PopupMenuItem(
                        value: 'assist',
                        child: Text('前往远程协助'),
                      ),
                      const PopupMenuItem(
                        value: 'refresh',
                        child: Text('刷新设备列表'),
                      ),
                    ],
                  ),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _toggleLowLatency,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: _lowLatency
                            ? const Color(0xFF10B981).withOpacity(0.11)
                            : (isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _lowLatency
                              ? const Color(0xFF10B981).withOpacity(0.38)
                              : lineColor,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            size: 14,
                            color: _lowLatency
                                ? const Color(0xFF10B981)
                                : textMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _lowLatency ? '低延迟加速已开' : '标准模式',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _lowLatency
                                  ? const Color(0xFF0E9F6E)
                                  : textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Main preview card + attached 5-action strip (matching official proportions)
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: lineColor),
                  boxShadow: isDark
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Column(
                    children: [
                      // Hero screen preview canvas (real local/remote desktop wallpaper)
                      SizedBox(
                        height: 236,
                        width: double.infinity,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _heroWallpaperBackdrop(
                              isLocal: isLocal,
                              peer: peer,
                              localId: serverModel.serverId.text,
                              online: online,
                              isDark: isDark,
                            ),
                            // Subtle dark scrim for crisp foreground legibility without hiding the wallpaper
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.08),
                                    Colors.black.withOpacity(0.26),
                                    Colors.black.withOpacity(0.46),
                                  ],
                                ),
                              ),
                            ),
                            Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    isLocal
                                        ? Icons.desktop_windows_rounded
                                        : (_isMobilePeer(peer)
                                            ? Icons.smartphone_rounded
                                            : Icons.desktop_windows_rounded),
                                    size: 46,
                                    color: Colors.white.withOpacity(0.92),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    isLocal
                                        ? '本机 ID: $deviceId'
                                        : '$deviceName · ID $deviceId',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      shadows: [
                                        Shadow(
                                          color: Colors.black54,
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    isLocal
                                        ? '已就绪，可通过远程协助连接其他设备或接受控制'
                                        : '支持低延迟零积压渲染与跨平台快捷键盘操控',
                                    style: TextStyle(
                                      color: Colors.white.withOpacity(0.88),
                                      fontSize: 12.5,
                                      shadows: const [
                                        Shadow(
                                          color: Colors.black54,
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: MyTheme.accent,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 22, vertical: 11),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    icon: Icon(
                                      isLocal
                                          ? Icons.connected_tv_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 18,
                                    ),
                                    label: Text(
                                      isLocal ? '进入远程协助' : '开始远控',
                                      style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700),
                                    ),
                                    onPressed: () {
                                      if (isLocal) {
                                        setState(() => _section =
                                            _ModernDesktopSection.remoteAssist);
                                      } else {
                                        _connectTo(peer.id);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // White 5-button strip right underneath preview canvas
                      Container(
                        color: cardBg,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 11),
                        child: Row(
                          children: [
                            _deviceToolButton(
                              icon: Icons.folder_copy_outlined,
                              label: '文件传输',
                              isDark: isDark,
                              onTap: () {
                                if (isLocal) {
                                  setState(() => _section =
                                      _ModernDesktopSection.remoteAssist);
                                  showToast('请在远程协助中输入伙伴ID发起文件传输');
                                } else {
                                  _connectTo(peer.id, isFileTransfer: true);
                                }
                              },
                            ),
                            _verticalHairline(lineColor),
                            _deviceToolButton(
                              icon: Icons.play_circle_outline_rounded,
                              label: '观看模式',
                              isDark: isDark,
                              onTap: () {
                                if (isLocal) {
                                  setState(() => _section =
                                      _ModernDesktopSection.remoteAssist);
                                } else {
                                  _connectTo(peer.id, viewOnly: true);
                                }
                              },
                            ),
                            _verticalHairline(lineColor),
                            _deviceToolButton(
                              icon: Icons.terminal_rounded,
                              label: '终端',
                              isDark: isDark,
                              onTap: () {
                                if (isLocal) {
                                  setState(() => _section =
                                      _ModernDesktopSection.remoteAssist);
                                  showToast('请在远程协助中输入伙伴ID发起终端远控');
                                } else {
                                  _connectTo(peer.id, isTerminal: true);
                                }
                              },
                            ),
                            _verticalHairline(lineColor),
                            _deviceToolButton(
                              icon: Icons.hub_outlined,
                              label: '端口映射',
                              isDark: isDark,
                              onTap: () {
                                if (isLocal) {
                                  setState(() => _section =
                                      _ModernDesktopSection.remoteAssist);
                                  showToast('请在远程协助中输入伙伴ID发起端口映射');
                                } else {
                                  _connectTo(peer.id, isTcpTunneling: true);
                                }
                              },
                            ),
                            _verticalHairline(lineColor),
                            SizedBox(
                              width: 48,
                              child: IconButton(
                                tooltip: isFav ? '取消收藏' : '全部设备/收藏',
                                icon: Icon(
                                  isFav
                                      ? Icons.star_rounded
                                      : Icons.grid_view_rounded,
                                  size: 19,
                                  color: isFav
                                      ? const Color(0xFFF59E0B)
                                      : textPrimary,
                                ),
                                onPressed: () {
                                  if (isLocal) {
                                    setState(() => _section =
                                        _ModernDesktopSection.allDevices);
                                  } else {
                                    _toggleFavorite(peer.id);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 22),

              // "快速启动" section with 1:1 dashed-border area matching official UI
              Row(
                children: [
                  Text(
                    '快速启动',
                    style: TextStyle(
                      color: textMuted,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (_quickLaunchItems.isNotEmpty)
                    TextButton.icon(
                      onPressed: _showAddQuickLaunchDialog,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('添加', style: TextStyle(fontSize: 12.5)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              CustomPaint(
                painter: _DashedBorderPainter(
                  color: isDark
                      ? const Color(0xFF2B3B58)
                      : const Color(0xFFDCE3EC),
                  radius: 10,
                ),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 165),
                  padding: const EdgeInsets.all(16),
                  child: _quickLaunchItems.isEmpty
                      ? InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: _showAddQuickLaunchDialog,
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1C2940)
                                        : const Color(0xFFF2F4F7),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(Icons.add_rounded,
                                      size: 24, color: textMuted),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '添加',
                                  style: TextStyle(
                                    color: textMuted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: _quickLaunchItems.map((item) {
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _connectTo(item.id),
                              child: Container(
                                width: 170,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF162033)
                                      : const Color(0xFFF7FAFD),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: lineColor),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: MyTheme.accent.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(Icons.bolt_rounded,
                                          size: 18, color: MyTheme.accent),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            formatID(item.id),
                                            style: TextStyle(
                                              color: textMuted,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRemoteAssistPage(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
    Color lineColor,
  ) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final subBg = isDark ? const Color(0xFF101828) : const Color(0xFFF7FAFC);
    final textPrimary = isDark ? Colors.white : const Color(0xFF1D2432);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B778C);
    final svcStopped = Get.find<RxBool>(tag: 'stop-service');
    final showOneTime = serverModel.approveMode != 'click' &&
        serverModel.verificationMethod != kUsePermanentPassword;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 580;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '远程协助',
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _toggleLowLatency,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _lowLatency
                                ? const Color(0xFF10B981).withOpacity(0.11)
                                : subBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: _lowLatency
                                  ? const Color(0xFF10B981).withOpacity(0.4)
                                  : lineColor,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt_rounded,
                                  size: 14,
                                  color: _lowLatency
                                      ? const Color(0xFF10B981)
                                      : textMuted),
                              const SizedBox(width: 4),
                              Text(
                                _lowLatency ? '低延迟加速已开' : '标准模式',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _lowLatency
                                      ? const Color(0xFF0E9F6E)
                                      : textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Card 1: 本设备
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lineColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text(
                              '本设备',
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Obx(() {
                              final allowed = !svcStopped.value;
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '允许他人远程协助',
                                    style: TextStyle(
                                        color: textMuted, fontSize: 12.5),
                                  ),
                                  const SizedBox(width: 6),
                                  Switch(
                                    value: allowed,
                                    activeColor: MyTheme.accent,
                                    onChanged: (next) async {
                                      if (next) {
                                        await start_service(true);
                                      } else {
                                        await bind.mainSetOption(
                                            key: kOptionStopService,
                                            value: 'Y');
                                        showToast('已暂停接受远程协助');
                                      }
                                    },
                                  ),
                                ],
                              );
                            }),
                          ],
                        ),
                        Divider(height: 18, color: lineColor),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: subBg,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: lineColor),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('本设备ID',
                                        style: TextStyle(
                                            color: textMuted, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: SelectableText(
                                        serverModel.serverId.text,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontFamily: 'WorkSans',
                                          fontSize: 21,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: subBg,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: lineColor),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text('设备验证码',
                                              style: TextStyle(
                                                  color: textMuted,
                                                  fontSize: 12)),
                                          const SizedBox(height: 4),
                                          Text(
                                            serverModel.serverPasswd.text,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 18,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (showOneTime)
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: '刷新验证码',
                                        icon: const Icon(Icons.refresh_rounded,
                                            size: 17, color: MyTheme.accent),
                                        onPressed: () =>
                                            bind.mainUpdateTemporaryPassword(),
                                      ),
                                    if (!bind.isDisableSettings())
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: '修改验证方式/密码',
                                        icon: Icon(Icons.settings_outlined,
                                            size: 17, color: textMuted),
                                        onPressed: () =>
                                            DesktopSettingPage.switch2page(
                                                SettingsTabKey.safety),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (!compact) ...[
                              const SizedBox(width: 10),
                              SizedBox(
                                height: 42,
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textPrimary,
                                    side: BorderSide(color: lineColor),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                  ),
                                  onPressed: () {
                                    final idText = serverModel.serverId.text;
                                    final pwdText =
                                        serverModel.serverPasswd.text;
                                    final payload = (pwdText.isNotEmpty &&
                                            pwdText != '-' &&
                                            !pwdText.contains('*'))
                                        ? '设备ID: $idText\n设备验证码: $pwdText'
                                        : idText.replaceAll(' ', '');
                                    Clipboard.setData(
                                        ClipboardData(text: payload));
                                    showToast('已复制本机设备ID与验证码');
                                  },
                                  child: const Text('复制并分享',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Card 2: 远控伙伴设备
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lineColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '远控伙伴设备',
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '通过其他设备的【设备ID】及【设备验证码】启动远程控制',
                          style: TextStyle(color: textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 14),
                        if (compact) ...[
                          TextField(
                            controller: _partnerIdController,
                            focusNode: _partnerIdFocus,
                            inputFormatters: [IDTextInputFormatter()],
                            style: const TextStyle(
                              fontFamily: 'WorkSans',
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: InputDecoration(
                              hintText: '请输入设备ID',
                              filled: true,
                              fillColor: subBg,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 12),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: lineColor),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: lineColor),
                              ),
                            ),
                            onSubmitted: (_) => _connectTo(
                              _partnerIdController.id,
                              password: _partnerPasswordController.text,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _partnerPasswordController,
                                  obscureText: true,
                                  decoration: InputDecoration(
                                    hintText: '设备验证码（可选）',
                                    filled: true,
                                    fillColor: subBg,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 12),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: BorderSide(color: lineColor),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: BorderSide(color: lineColor),
                                    ),
                                  ),
                                  onSubmitted: (_) => _connectTo(
                                    _partnerIdController.id,
                                    password: _partnerPasswordController.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                height: 42,
                                width: 104,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: MyTheme.accent,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () => _connectTo(
                                    _partnerIdController.id,
                                    password: _partnerPasswordController.text,
                                  ),
                                  child: const Text('连接',
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('伙伴的设备ID',
                                        style: TextStyle(
                                            color: textMuted, fontSize: 12)),
                                    const SizedBox(height: 6),
                                    TextField(
                                      controller: _partnerIdController,
                                      focusNode: _partnerIdFocus,
                                      inputFormatters: [IDTextInputFormatter()],
                                      style: const TextStyle(
                                        fontFamily: 'WorkSans',
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: '请输入设备ID',
                                        filled: true,
                                        fillColor: subBg,
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 12),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: lineColor),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: lineColor),
                                        ),
                                      ),
                                      onSubmitted: (_) => _connectTo(
                                        _partnerIdController.id,
                                        password:
                                            _partnerPasswordController.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('设备验证码（可选）',
                                        style: TextStyle(
                                            color: textMuted, fontSize: 12)),
                                    const SizedBox(height: 6),
                                    TextField(
                                      controller: _partnerPasswordController,
                                      obscureText: true,
                                      decoration: InputDecoration(
                                        hintText: '请输入设备验证码',
                                        filled: true,
                                        fillColor: subBg,
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 12),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: lineColor),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: lineColor),
                                        ),
                                      ),
                                      onSubmitted: (_) => _connectTo(
                                        _partnerIdController.id,
                                        password:
                                            _partnerPasswordController.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                height: 42,
                                width: 104,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: MyTheme.accent,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () => _connectTo(
                                    _partnerIdController.id,
                                    password: _partnerPasswordController.text,
                                  ),
                                  child: const Text('连接',
                                      style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          children: [
                            TextButton.icon(
                              icon: const Icon(Icons.folder_copy_outlined,
                                  size: 15),
                              label: const Text('文件传输',
                                  style: TextStyle(fontSize: 12.5)),
                              onPressed: () => _connectTo(
                                _partnerIdController.id,
                                password: _partnerPasswordController.text,
                                isFileTransfer: true,
                              ),
                            ),
                            if (!isTerminalMenuHidden())
                              TextButton.icon(
                                icon: const Icon(Icons.terminal_rounded,
                                    size: 15),
                                label: const Text('终端',
                                    style: TextStyle(fontSize: 12.5)),
                                onPressed: () => _connectTo(
                                  _partnerIdController.id,
                                  password: _partnerPasswordController.text,
                                  isTerminal: true,
                                ),
                              ),
                            if (!isTcpTunnelingMenuHidden())
                              TextButton.icon(
                                icon: const Icon(Icons.hub_outlined, size: 15),
                                label: const Text('端口映射',
                                    style: TextStyle(fontSize: 12.5)),
                                onPressed: () => _connectTo(
                                  _partnerIdController.id,
                                  password: _partnerPasswordController.text,
                                  isTcpTunneling: true,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  if (_recentPeers.peers.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      '最近连接',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final peer in _recentPeers.peers.take(6))
                      _peerRowCard(
                          peer, cardBg, lineColor, textPrimary, textMuted),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildAllDevicesPage(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
    Color lineColor,
  ) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1D2432);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B778C);
    final peers = _mergedRemotePeers();
    final desktops = peers.where((p) => !_isMobilePeer(p)).toList();
    final mobiles = peers.where(_isMobilePeer).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '全部设备',
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: MyTheme.accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('添加设备',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    onPressed: _showAddFavoriteDialog,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('电脑 ${desktops.length + 1}',
                  style: TextStyle(
                      color: textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: lineColor),
                ),
                child: Row(
                  children: [
                    _miniWallpaperThumb(
                      isLocal: true,
                      peer: null,
                      localId: serverModel.serverId.text,
                      online: true,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(Platform.localHostname,
                              style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(
                            'Windows 客户端 · ID ${serverModel.serverId.text}',
                            style: TextStyle(color: textMuted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: MyTheme.accent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        '本机',
                        style: TextStyle(
                          color: MyTheme.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (final p in desktops)
                _peerRowCard(p, cardBg, lineColor, textPrimary, textMuted),
              if (mobiles.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('手机/平板 ${mobiles.length}',
                    style: TextStyle(
                        color: textMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                for (final p in mobiles)
                  _peerRowCard(p, cardBg, lineColor, textPrimary, textMuted),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFavoritesPage(
    BuildContext context,
    bool isDark,
    Color lineColor,
  ) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1D2432);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B778C);
    final favs = _favPeers.peers;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '收藏设备',
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('添加收藏设备',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    onPressed: _showAddFavoriteDialog,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (favs.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 64),
                  child: Column(
                    children: [
                      Container(
                        width: 104,
                        height: 104,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: MyTheme.accent.withOpacity(0.08),
                          border: Border.all(
                            color: MyTheme.accent.withOpacity(0.18),
                            width: 1.5,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: MyTheme.accent,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(Icons.star_rounded,
                                color: Colors.white, size: 30),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '暂无收藏',
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '添加经常协助的伙伴设备，下次无需重复输入设备ID。',
                        style: TextStyle(color: textMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: MyTheme.accent,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('添加收藏设备',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        onPressed: _showAddFavoriteDialog,
                      ),
                    ],
                  ),
                )
              else
                for (final peer in favs)
                  _peerRowCard(peer, cardBg, lineColor, textPrimary, textMuted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _peerRowCard(
    Peer peer,
    Color cardBg,
    Color lineColor,
    Color textPrimary,
    Color textMuted,
  ) {
    final isFav = _favIdSet.contains(peer.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: lineColor),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() {
          _selectedPeerId = peer.id;
          _section = _ModernDesktopSection.myDevice;
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              _miniWallpaperThumb(
                isLocal: false,
                peer: peer,
                localId: '',
                online: peer.online,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _peerDisplayName(peer),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ID ${formatID(peer.id)} · ${peer.platform.isEmpty ? "远程设备" : peer.platform}',
                      style: TextStyle(color: textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isFav ? '取消收藏' : '收藏设备',
                icon: Icon(
                  isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 18,
                  color: isFav ? const Color(0xFFF59E0B) : textMuted,
                ),
                onPressed: () => _toggleFavorite(peer.id),
              ),
              IconButton(
                tooltip: '文件传输',
                icon: Icon(Icons.folder_copy_outlined,
                    size: 18, color: textMuted),
                onPressed: () => _connectTo(peer.id, isFileTransfer: true),
              ),
              const SizedBox(width: 4),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MyTheme.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () => _connectTo(peer.id),
                child: const Text('远控',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heroWallpaperBackdrop({
    required bool isLocal,
    required Peer? peer,
    required String localId,
    required bool online,
    required bool isDark,
  }) {
    final File? wpFile = isLocal
        ? (_localWallpaperFile ??
            PeerThumbnailStore.localWindowsWallpaperFile() ??
            PeerThumbnailStore.cachedFile(localId))
        : (peer != null ? PeerThumbnailStore.cachedFile(peer.id) : null);

    Widget fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF283244), Color(0xFF171E2B)]
              : const [Color(0xFF6B6F76), Color(0xFF4D5158)],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -40,
            top: -40,
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.04),
              ),
            ),
          ),
        ],
      ),
    );

    if (wpFile == null || !wpFile.existsSync()) {
      return fallback;
    }

    final img = Image.file(
      wpFile,
      key: ValueKey(
        '${wpFile.path}:${isLocal ? (_localWallpaperMtime?.millisecondsSinceEpoch ?? 0) : PeerThumbnailStore.version.value}',
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => fallback,
    );

    if (online) return img;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.28, 0.52, 0.10, 0, -10,
        0.28, 0.52, 0.10, 0, -10,
        0.28, 0.52, 0.10, 0, -10,
        0,    0,    0,    1, 0,
      ]),
      child: img,
    );
  }

  Widget _miniWallpaperThumb({
    required bool isLocal,
    required Peer? peer,
    required String localId,
    required bool online,
  }) {
    final File? wpFile = isLocal
        ? (_localWallpaperFile ??
            PeerThumbnailStore.localWindowsWallpaperFile() ??
            PeerThumbnailStore.cachedFile(localId))
        : (peer != null ? PeerThumbnailStore.cachedFile(peer.id) : null);

    if (wpFile != null && wpFile.existsSync()) {
      final img = Image.file(
        wpFile,
        key: ValueKey(
          'mini:${wpFile.path}:${isLocal ? (_localWallpaperMtime?.millisecondsSinceEpoch ?? 0) : PeerThumbnailStore.version.value}',
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _miniFallbackIcon(isLocal, peer),
      );
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 72,
          height: 44,
          child: online
              ? img
              : ColorFiltered(
                  colorFilter: const ColorFilter.matrix(<double>[
                    0.28, 0.52, 0.10, 0, -10,
                    0.28, 0.52, 0.10, 0, -10,
                    0.28, 0.52, 0.10, 0, -10,
                    0,    0,    0,    1, 0,
                  ]),
                  child: img,
                ),
        ),
      );
    }
    return _miniFallbackIcon(isLocal, peer);
  }

  Widget _miniFallbackIcon(bool isLocal, Peer? peer) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: MyTheme.accent.withOpacity(0.1),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(
        isLocal
            ? Icons.laptop_windows_rounded
            : (_isMobilePeer(peer!)
                ? Icons.smartphone_rounded
                : Icons.desktop_windows_rounded),
        color: MyTheme.accent,
        size: 20,
      ),
    );
  }

  Widget _deviceToolButton({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final color = isDark ? Colors.white70 : const Color(0xFF6B778C);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _verticalHairline(Color color) {
    return Container(width: 1, height: 18, color: color);
  }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.6, 0.6, size.width - 1.2, size.height - 1.2),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashWidth = 6.0;
    const dashSpace = 4.5;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
