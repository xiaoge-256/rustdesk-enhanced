import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/chat_page.dart';
import '../../common/widgets/peers_view.dart';
import '../../consts.dart';
import '../../desktop/widgets/update_progress.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../pages/server_page.dart';
import '../pages/settings_page.dart';
import '../utils/mobile_remote_bridge.dart';
import 'peer_thumbnail_store.dart';

enum _DeviceFilter { all, favorites, lan }

/// Modern Android 3-tab shell (我的设备 / 远程协助 / 我的)
/// backed by real RustDesk peers, live online status, real desktop thumbnails,
/// host service, and remote sessions — with 100% pure RustDesk branding.
class ModernMobileShell extends StatefulWidget {
  const ModernMobileShell({Key? key}) : super(key: key);

  @override
  State<ModernMobileShell> createState() => _ModernMobileShellState();
}

class _ModernMobileShellState extends State<ModernMobileShell>
    with WidgetsBindingObserver {
  static const Color _kLightBg = Color(0xFFF3F5F8);
  static const Color _kDarkBg = Color(0xFF0C121D);
  static const Color _kAccentBlue = Color(0xFF2F6BFF);
  static const Color _kAccentBlueDisabled = Color(0xFFB4CEFA);

  int _selectedIndex = 0; // 0: 我的设备, 1: 远程协助, 2: 我的
  _DeviceFilter _filter = _DeviceFilter.all;
  bool _onlineExpanded = true;
  bool _offlineExpanded = true;

  late final Peers _recentPeers;
  late final Peers _favPeers;
  late final Peers _lanPeers;

  final _partnerIdCtrl = IDTextEditingController();
  final _partnerIdFocus = FocusNode();

  bool _lowLatency = true;
  String _fallbackMyId = '';
  final Set<String> _favIdSet = <String>{};
  Timer? _onlineTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MobileRemoteBridge.lockNonRemotePortrait();
    _lowLatency = mainGetLocalBoolOptionSync(kOptionLowLatency);
    _recentPeers = Peers(
      name: 'modern_mobile_recent',
      getInitPeers: null,
      loadEvent: LoadEvent.recent,
    )..addListener(_onPeersChanged);
    _favPeers = Peers(
      name: 'modern_mobile_fav',
      getInitPeers: null,
      loadEvent: LoadEvent.favorite,
    )..addListener(_onPeersChanged);
    _lanPeers = Peers(
      name: 'modern_mobile_lan',
      getInitPeers: null,
      loadEvent: LoadEvent.lan,
    )..addListener(_onPeersChanged);
    _partnerIdCtrl.addListener(_onPartnerIdChanged);

    _refreshPeers();
    _loadFallbackMyId();
    _onlineTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _queryPeerOnlineStates();
    });
  }

  void _onPartnerIdChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFallbackMyId() async {
    try {
      final raw = (await bind.mainGetMyId()).trim();
      if (mounted && raw.isNotEmpty && raw != '-') {
        setState(() => _fallbackMyId = formatID(raw));
      }
    } catch (_) {}
  }

  String _resolvedMyId(ServerModel serverModel) {
    final live = serverModel.serverId.text.trim();
    if (live.isNotEmpty && live != '-' && live != '正在生成...') {
      return live;
    }
    if (_fallbackMyId.isNotEmpty) {
      return _fallbackMyId;
    }
    return '正在生成...';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !MobileRemoteBridge.isRemoteSessionActive) {
      MobileRemoteBridge.lockNonRemotePortrait();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _onlineTimer?.cancel();
    _partnerIdCtrl.removeListener(_onPartnerIdChanged);
    _recentPeers.removeListener(_onPeersChanged);
    _favPeers.removeListener(_onPeersChanged);
    _lanPeers.removeListener(_onPeersChanged);
    _recentPeers.dispose();
    _favPeers.dispose();
    _lanPeers.dispose();
    _partnerIdCtrl.dispose();
    _partnerIdFocus.dispose();
    super.dispose();
  }

  void _onPeersChanged() {
    if (!mounted) return;
    _favIdSet
      ..clear()
      ..addAll(_favPeers.peers.map((e) => e.id));
    final peers = _mergedPeers(ignoreFilter: true);
    for (final p in peers) {
      PeerThumbnailStore.loadThumbnail(p.id).then((f) {
        if (f != null && mounted) setState(() {});
      });
      PeerThumbnailStore.syncRemoteWallpaper(p.id);
    }
    _queryPeerOnlineStates();
    setState(() {});
  }

  void _queryPeerOnlineStates() {
    final ids = _mergedPeers(ignoreFilter: true)
        .map((e) => e.id.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    try {
      bind.queryOnlines(ids: ids);
    } catch (_) {}
  }

  Future<void> _refreshPeers() async {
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
      for (final p in _mergedPeers(ignoreFilter: true)) {
        PeerThumbnailStore.syncRemoteWallpaper(p.id, force: true);
      }
    });
  }

  List<Peer> _mergedPeers({bool ignoreFilter = false}) {
    final sources = ignoreFilter
        ? [_favPeers.peers, _recentPeers.peers, _lanPeers.peers]
        : switch (_filter) {
            _DeviceFilter.all => [
                _favPeers.peers,
                _recentPeers.peers,
                _lanPeers.peers
              ],
            _DeviceFilter.favorites => [_favPeers.peers],
            _DeviceFilter.lan => [_lanPeers.peers],
          };

    final map = <String, Peer>{};
    for (final list in sources) {
      for (final p in list) {
        if (p.id.isEmpty) continue;
        final existing = map[p.id];
        if (existing == null || (p.online && !existing.online)) {
          map[p.id] = p;
        }
      }
    }
    return map.values.toList();
  }

  String _peerName(Peer p) {
    if (p.alias.trim().isNotEmpty) return p.alias.trim();
    if (p.hostname.trim().isNotEmpty) return p.hostname.trim().toUpperCase();
    if (p.username.trim().isNotEmpty) return p.username.trim();
    return formatID(p.id);
  }

  bool _isMobilePeer(Peer p) {
    final plat = p.platform.toLowerCase();
    return plat.contains('android') || plat.contains('ios');
  }

  Future<void> _toggleLowLatency() async {
    final next = !_lowLatency;
    await mainSetLocalBoolOption(kOptionLowLatency, next);
    if (!mounted) return;
    setState(() => _lowLatency = next);
    showToast(next ? '低延迟模式已开启' : '低延迟模式已关闭');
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

  Future<void> _connectTo(
    String rawId, {
    String? password,
    bool isFileTransfer = false,
    bool viewOnly = false,
  }) async {
    final id = rawId.replaceAll(' ', '').trim();
    if (id.isEmpty) {
      showToast('请输入伙伴的设备ID');
      _partnerIdFocus.requestFocus();
      return;
    }
    if (!isFileTransfer) {
      await bind.mainSetPeerOption(
          id: id, key: kOptionViewOnly, value: viewOnly ? 'Y' : '');
    }
    if (!mounted) return;
    final pwd = password?.trim();
    connect(
      context,
      id,
      password: (pwd != null && pwd.isNotEmpty) ? pwd : null,
      isFileTransfer: isFileTransfer,
    );
  }

  void _showFilterSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF162033) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        Widget item(_DeviceFilter f, IconData icon, String title, int count) {
          final selected = _filter == f;
          return ListTile(
            leading: Icon(icon,
                color: selected
                    ? _kAccentBlue
                    : (isDark ? Colors.white70 : const Color(0xFF4B5563))),
            title: Text(
              title,
              style: TextStyle(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? _kAccentBlue
                    : (isDark ? Colors.white : const Color(0xFF111827)),
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$count',
                    style: TextStyle(
                        color: isDark ? Colors.white54 : Colors.black45)),
                if (selected) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.check_rounded, color: _kAccentBlue, size: 20),
                ],
              ],
            ),
            onTap: () {
              Navigator.of(ctx).pop();
              setState(() => _filter = f);
            },
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                item(_DeviceFilter.all, Icons.devices_rounded, '全部设备',
                    _mergedPeers(ignoreFilter: true).length),
                item(_DeviceFilter.favorites, Icons.star_outline_rounded,
                    '收藏设备', _favPeers.peers.length),
                item(_DeviceFilter.lan, Icons.lan_outlined, '局域网设备',
                    _lanPeers.peers.length),
                const Divider(height: 12),
                ListTile(
                  leading: const Icon(Icons.add_circle_outline_rounded,
                      color: _kAccentBlue),
                  title: const Text('添加可控设备',
                      style: TextStyle(
                          color: _kAccentBlue, fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _showAddFavoriteSheet();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.refresh_rounded),
                  title: const Text('刷新设备状态'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _refreshPeers();
                    showToast('正在刷新设备在线状态...');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showPeerListSheet({required bool favoritesOnly}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final list = favoritesOnly ? _favPeers.peers : _recentPeers.peers;
    final title = favoritesOnly ? '收藏设备' : '最近连接';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF162033) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.62,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                  child: Row(
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      if (favoritesOnly)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _showAddFavoriteSheet();
                          },
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('添加'),
                        ),
                    ],
                  ),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Text(
                      favoritesOnly ? '暂无收藏设备' : '暂无最近连接记录',
                      style: TextStyle(
                        color: isDark ? Colors.white54 : Colors.black45,
                        fontSize: 13.5,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      itemCount: list.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = list[i];
                        return ListTile(
                          leading: _platformSquareBadge(p, size: 32),
                          title: Text(
                            _peerName(p),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            'ID ${formatID(p.id)} · ${p.online ? "在线" : "离线"}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _partnerIdCtrl.id = p.id;
                                },
                                child: const Text('填入'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _kAccentBlue,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  minimumSize: const Size(0, 32),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _connectTo(p.id);
                                },
                                child: const Text('远控',
                                    style: TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _partnerIdCtrl.id = p.id;
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showPeerContextSheet(Peer peer) {
    final isFav = _favIdSet.contains(peer.id);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.desktop_windows_rounded,
                    color: _kAccentBlue),
                title: Text('直接远控 ${_peerName(peer)}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _connectTo(peer.id);
                },
              ),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('文件传输'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _connectTo(peer.id, isFileTransfer: true);
                },
              ),
              ListTile(
                leading: Icon(
                  isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: isFav ? const Color(0xFFF59E0B) : null,
                ),
                title: Text(isFav ? '取消收藏' : '添加到收藏设备'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _toggleFavorite(peer.id);
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: Text('复制设备ID（${formatID(peer.id)}）'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Clipboard.setData(ClipboardData(text: peer.id));
                  showToast('设备ID 已复制');
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _showAddFavoriteSheet() {
    final idCtrl = IDTextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
              18, 18, 18, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('添加可控设备',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              TextField(
                controller: idCtrl,
                autofocus: true,
                inputFormatters: [IDTextInputFormatter()],
                decoration: InputDecoration(
                  hintText: '请输入伙伴的设备ID',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  backgroundColor: _kAccentBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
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
                    showToast('该设备已在列表中');
                  }
                },
                child: const Text('添加',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openFullSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(translate('Settings')),
            actions: bind.isDisableSettings() ? [] : [ScanButton()],
          ),
          body: SettingsPage(),
        ),
      ),
    );
  }

  void _openScreenSharePage() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('屏幕共享与被控权限')),
          body: ServerPage(),
        ),
      ),
    );
  }

  void _openMessagesPage() {
    gFFI.chatModel.hideChatIconOverlay();
    gFFI.chatModel.hideChatWindowOverlay();
    gFFI.chatModel.mobileClearClientUnread(gFFI.chatModel.currentKey.connId);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('消息中心')),
          body: ChatPage(type: ChatPageType.mobileMain),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? _kDarkBg : _kLightBg;
    final navBg = isDark ? const Color(0xFF141D30) : Colors.white;
    final lineColor =
        isDark ? const Color(0xFF23324D) : const Color(0xFFECEFF4);

    final overlayStyle = isDark
        ? const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFF141D30),
            systemNavigationBarIconBrightness: Brightness.light,
          )
        : const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: Colors.white,
            systemNavigationBarIconBrightness: Brightness.dark,
          );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: PopScope(
        canPop: _selectedIndex == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _selectedIndex != 0) {
            setState(() => _selectedIndex = 0);
          }
        },
        child: ChangeNotifierProvider.value(
          value: gFFI.serverModel,
          child: Consumer<ServerModel>(
            builder: (context, serverModel, _) {
              return Scaffold(
                backgroundColor: pageBg,
                body: IndexedStack(
                  index: _selectedIndex,
                  children: [
                    _buildMyDevicesTab(context, isDark),
                    _buildRemoteAssistTab(context, serverModel, isDark),
                    _buildMineTab(context, serverModel, isDark, lineColor),
                  ],
                ),
                bottomNavigationBar: Container(
                  decoration: BoxDecoration(
                    color: navBg,
                    border: Border(top: BorderSide(color: lineColor, width: 0.8)),
                  ),
                  child: BottomNavigationBar(
                    currentIndex: _selectedIndex,
                    type: BottomNavigationBarType.fixed,
                    backgroundColor: navBg,
                    elevation: 0,
                    selectedItemColor: _kAccentBlue,
                    unselectedItemColor:
                        isDark ? Colors.white54 : const Color(0xFF5A6170),
                    iconSize: 24,
                    selectedFontSize: 11.5,
                    unselectedFontSize: 11.5,
                    onTap: (idx) => setState(() => _selectedIndex = idx),
                    items: const [
                      BottomNavigationBarItem(
                        icon: Icon(Icons.devices_outlined),
                        activeIcon: Icon(Icons.devices_rounded),
                        label: '我的设备',
                      ),
                      BottomNavigationBarItem(
                        icon: Icon(Icons.grid_view_outlined),
                        activeIcon: Icon(Icons.grid_view_rounded),
                        label: '远程协助',
                      ),
                      BottomNavigationBarItem(
                        icon: Icon(Icons.person_outline_rounded),
                        activeIcon: Icon(Icons.person_rounded),
                        label: '我的',
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  String get _filterPillLabel => switch (_filter) {
        _DeviceFilter.all => '全部设备',
        _DeviceFilter.favorites => '收藏设备',
        _DeviceFilter.lan => '局域网设备',
      };

  /// Tab 0: 可控设备 (Modern Android device list)
  Widget _buildMyDevicesTab(BuildContext context, bool isDark) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF141824);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B7280);
    final pillBg = isDark ? const Color(0xFF1E2B42) : const Color(0xFFE7EAEF);

    final peers = _mergedPeers();
    final onlinePeers = peers.where((p) => p.online).toList();
    final offlinePeers = peers.where((p) => !p.online).toList();

    return SafeArea(
      child: ValueListenableBuilder<int>(
        valueListenable: PeerThumbnailStore.version,
        builder: (_, __, ___) {
          return RefreshIndicator(
            color: _kAccentBlue,
            onRefresh: _refreshPeers,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                // Header: 可控设备 + [全部设备] rounded gray pill
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      '可控设备',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 25,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const Spacer(),
                    Material(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _showFilterSheet,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.devices_rounded,
                                size: 16,
                                color: textPrimary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _filterPillLabel,
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                if (peers.isEmpty)
                  _buildEmptyDevicesCard(cardBg, textPrimary, textMuted, isDark)
                else ...[
                  if (onlinePeers.isNotEmpty) ...[
                    _sectionToggleHeader(
                      label: '在线设备 ${onlinePeers.length}',
                      expanded: _onlineExpanded,
                      textMuted: textMuted,
                      onTap: () =>
                          setState(() => _onlineExpanded = !_onlineExpanded),
                    ),
                    if (_onlineExpanded) ...[
                      const SizedBox(height: 10),
                      for (final peer in onlinePeers)
                        _deviceCoverCard(
                          peer: peer,
                          cardBg: cardBg,
                          textPrimary: textPrimary,
                          textMuted: textMuted,
                          isDark: isDark,
                        ),
                    ],
                    const SizedBox(height: 8),
                  ],
                  if (offlinePeers.isNotEmpty) ...[
                    _sectionToggleHeader(
                      label: '离线设备 ${offlinePeers.length}',
                      expanded: _offlineExpanded,
                      textMuted: textMuted,
                      onTap: () =>
                          setState(() => _offlineExpanded = !_offlineExpanded),
                    ),
                    if (_offlineExpanded) ...[
                      const SizedBox(height: 10),
                      for (final peer in offlinePeers)
                        _deviceCoverCard(
                          peer: peer,
                          cardBg: cardBg,
                          textPrimary: textPrimary,
                          textMuted: textMuted,
                          isDark: isDark,
                        ),
                    ],
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sectionToggleHeader({
    required String label,
    required bool expanded,
    required Color textMuted,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: textMuted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: textMuted,
            ),
          ],
        ),
      ),
    );
  }

  /// Modern horizontal dual-column device card:
  /// Left ~40% desktop/mobile cover preview (+ dark translucent "● 在线" pill if online),
  /// Right ~60% uppercase device name + rounded square platform badge + subtle chevron.
  Widget _deviceCoverCard({
    required Peer peer,
    required Color cardBg,
    required Color textPrimary,
    required Color textMuted,
    required bool isDark,
  }) {
    final online = peer.online;
    final thumbFile = PeerThumbnailStore.cachedFile(peer.id);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      height: 100,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openDeviceDetail(peer),
          onLongPress: () => _showPeerContextSheet(peer),
          child: Row(
            children: [
              // Left cover preview (40% width)
              Expanded(
                flex: 40,
                child: SizedBox.expand(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _deviceCoverArt(
                        peer: peer,
                        thumbFile: thumbFile,
                        online: online,
                      ),
                      if (online)
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.55),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.circle,
                                    size: 6, color: Color(0xFF22C55E)),
                                SizedBox(width: 4),
                                Text(
                                  '在线',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Right info area (60% width)
              Expanded(
                flex: 60,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _peerName(peer),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: online ? textPrimary : textMuted,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                _platformSquareBadge(peer, size: 22),
                                if (_favIdSet.contains(peer.id)) ...[
                                  const SizedBox(width: 7),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF59E0B)
                                          .withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      '收藏',
                                      style: TextStyle(
                                        color: Color(0xFFD97706),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: isDark ? Colors.white38 : const Color(0xFF9CA3AF),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _deviceCoverArt({
    required Peer peer,
    required File? thumbFile,
    required bool online,
  }) {
    final Widget art;
    if (thumbFile != null && thumbFile.existsSync()) {
      art = Image.file(
        thumbFile,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _fallbackCoverArt(peer),
      );
    } else {
      art = _fallbackCoverArt(peer);
    }

    if (online) return art;
    // Offline muted grayscale effect for offline device cards
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.28, 0.52, 0.10, 0, -10,
        0.28, 0.52, 0.10, 0, -10,
        0.28, 0.52, 0.10, 0, -10,
        0,    0,    0,    1, 0,
      ]),
      child: art,
    );
  }

  Widget _fallbackCoverArt(Peer peer) {
    if (_isMobilePeer(peer)) {
      // Sleek blue phone silhouette card for mobile device cover
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF4CC6E8),
              Color(0xFF4582D6),
              Color(0xFF6B6DC8),
            ],
          ),
        ),
        child: Center(
          child: Container(
            width: 44,
            height: 76,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE0F2FE), Color(0xFF60A5FA)],
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.18),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                margin: const EdgeInsets.only(top: 5),
                width: 14,
                height: 3,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.65),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Crisp dusk-horizon desktop wallpaper artwork (replaced by real screenshot after first session)
    return CustomPaint(
      painter: _DesktopCoverPainter(),
      child: const SizedBox.expand(),
    );
  }

  Widget _platformSquareBadge(Peer peer, {double size = 22}) {
    final plat = peer.platform.toLowerCase();
    final online = peer.online;
    final Color bg;
    if (!online) {
      bg = const Color(0xFF9CA3AF);
    } else if (plat.contains('android')) {
      bg = const Color(0xFF3DDC84);
    } else if (plat.contains('mac') || plat.contains('ios')) {
      bg = const Color(0xFF1F2937);
    } else if (plat.contains('linux')) {
      bg = const Color(0xFFF59E0B);
    } else {
      bg = const Color(0xFF2B6DF8);
    }

    Widget iconChild;
    if (plat.contains('android')) {
      iconChild =
          Icon(Icons.android_rounded, color: Colors.white, size: size * 0.68);
    } else if (plat.contains('mac') || plat.contains('ios')) {
      iconChild = Icon(Icons.laptop_mac_rounded,
          color: Colors.white, size: size * 0.66);
    } else if (plat.contains('linux')) {
      iconChild =
          Icon(Icons.terminal_rounded, color: Colors.white, size: size * 0.64);
    } else {
      // Classic 4-pane Windows grid icon clean desktop icon
      iconChild = SizedBox(
        width: size * 0.56,
        height: size * 0.56,
        child: CustomPaint(painter: _WindowsPanePainter()),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      alignment: Alignment.center,
      child: iconChild,
    );
  }

  Widget _buildEmptyDevicesCard(
      Color cardBg, Color textPrimary, Color textMuted, bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: _kAccentBlue.withOpacity(0.1),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.devices_rounded, color: _kAccentBlue, size: 30),
          ),
          const SizedBox(height: 14),
          Text(
            '暂无可控设备',
            style: TextStyle(
              color: textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '前往「远程协助」输入电脑设备ID连接，连接后将自动出现在此列表',
            textAlign: TextAlign.center,
            style: TextStyle(color: textMuted, fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccentBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => setState(() => _selectedIndex = 1),
              child: const Text(
                '去连接设备',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Tab 1: 远程协助 (1:1 minimalist clean card clean desktop icon screenshot 4)
  Widget _buildRemoteAssistTab(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
  ) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final inputBg =
        isDark ? const Color(0xFF101828) : const Color(0xFFF1F3F6);
    final textPrimary = isDark ? Colors.white : const Color(0xFF141824);
    final textSecondary =
        isDark ? Colors.white70 : const Color(0xFF374151);
    final textMuted = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final hasId = _partnerIdCtrl.id.replaceAll(' ', '').trim().isNotEmpty;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: constraints.maxHeight - 36),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Clean modern title: 远程协助
                      Text(
                        '远程协助',
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Centered clean white card clean desktop icon 1:1
                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(16),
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '远控伙伴设备',
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 18.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '通过其他设备的【设备ID】及【设备验证码】启动远程控制',
                              style: TextStyle(
                                color: textMuted,
                                fontSize: 13.5,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 22),
                            Text(
                              '伙伴的设备ID',
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _partnerIdCtrl,
                              focusNode: _partnerIdFocus,
                              keyboardType: TextInputType.visiblePassword,
                              inputFormatters: [IDTextInputFormatter()],
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w600,
                              ),
                              decoration: InputDecoration(
                                hintText: '请输入设备ID',
                                hintStyle: TextStyle(
                                  color: isDark
                                      ? Colors.white38
                                      : const Color(0xFF9CA3AF),
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w400,
                                ),
                                suffixIcon: hasId
                                    ? IconButton(
                                        icon: const Icon(Icons.close_rounded,
                                            size: 18),
                                        color: textMuted,
                                        onPressed: () => _partnerIdCtrl.clear(),
                                      )
                                    : null,
                                filled: true,
                                fillColor: inputBg,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                      color: _kAccentBlue, width: 1.2),
                                ),
                              ),
                              onSubmitted: (_) =>
                                  _connectTo(_partnerIdCtrl.id),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              height: 50,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      hasId ? _kAccentBlue : _kAccentBlueDisabled,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => _connectTo(_partnerIdCtrl.id),
                                child: const Text(
                                  '开始远控',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _showPeerListSheet(
                                      favoritesOnly: false),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 6),
                                    child: Text(
                                      '最近连接',
                                      style: TextStyle(
                                        color: _kAccentBlue,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 14,
                                  color: isDark
                                      ? Colors.white24
                                      : const Color(0xFFE5E7EB),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () =>
                                      _showPeerListSheet(favoritesOnly: true),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 6),
                                    child: Text(
                                      '收藏设备',
                                      style: TextStyle(
                                        color: _kAccentBlue,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Unobtrusive bottom strip preserving my-ID copy & screen share access
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Center(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.center,
                        spacing: 10,
                        children: [
                          GestureDetector(
                            onTap: () {
                              final idStr = _resolvedMyId(serverModel)
                                  .replaceAll(' ', '');
                              if (idStr.isEmpty || idStr == '正在生成...') {
                                showToast('设备ID 尚未就绪');
                                return;
                              }
                              Clipboard.setData(ClipboardData(text: idStr));
                              showToast('本机设备ID 已复制');
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '本机 ID: ${_resolvedMyId(serverModel)}',
                                  style: TextStyle(
                                    color: textMuted,
                                    fontSize: 12.5,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.copy_rounded,
                                    size: 13, color: textMuted),
                              ],
                            ),
                          ),
                          Text('·', style: TextStyle(color: textMuted)),
                          GestureDetector(
                            onTap: _openScreenSharePage,
                            child: Text(
                              serverModel.isStart ? '共享中' : '本机被控',
                              style: const TextStyle(
                                color: _kAccentBlue,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (hasId) ...[
                            Text('·', style: TextStyle(color: textMuted)),
                            GestureDetector(
                              onTap: () => _connectTo(_partnerIdCtrl.id,
                                  isFileTransfer: true),
                              child: const Text(
                                '传文件',
                                style: TextStyle(
                                  color: _kAccentBlue,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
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

  /// Tab 2: 我的 (clean Modern touch-friendly layout with pure RustDesk branding)
  Widget _buildMineTab(
    BuildContext context,
    ServerModel serverModel,
    bool isDark,
    Color lineColor,
  ) {
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF141824);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B7280);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
        children: [
          // Profile header
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark ? const Color(0xFF1E2D47) : Colors.white,
                  boxShadow: isDark
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                ),
                alignment: Alignment.center,
                child: loadIcon(36),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RustDesk',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    GestureDetector(
                      onTap: () {
                        final idStr =
                            _resolvedMyId(serverModel).replaceAll(' ', '');
                        if (idStr.isEmpty || idStr == '正在生成...') return;
                        Clipboard.setData(ClipboardData(text: idStr));
                        showToast('本机设备ID 已复制');
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '本机 ID: ${_resolvedMyId(serverModel)}',
                            style: TextStyle(color: textMuted, fontSize: 12.5),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.copy_rounded, size: 13, color: textMuted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardBg,
                  foregroundColor: textPrimary,
                  side: BorderSide(color: lineColor),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _openFullSettings,
                child: const Text('设置',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),

          const SizedBox(height: 22),

          // Main menu card
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              boxShadow: isDark
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.03),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.bolt_rounded,
                      color: Color(0xFF10B981)),
                  title: Text('低延迟零积压模式',
                      style: TextStyle(
                          color: textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600)),
                  subtitle: Text('默认开启，自动清理排队旧帧并优先高帧率',
                      style: TextStyle(color: textMuted, fontSize: 12)),
                  value: _lowLatency,
                  activeColor: _kAccentBlue,
                  onChanged: (_) => _toggleLowLatency(),
                ),
                Divider(height: 1, indent: 16, color: lineColor),
                _mineRow(
                  icon: Icons.screen_share_outlined,
                  title: '屏幕共享与被控权限',
                  textPrimary: textPrimary,
                  textMuted: textMuted,
                  onTap: _openScreenSharePage,
                ),
                Divider(height: 1, indent: 16, color: lineColor),
                _mineRow(
                  icon: Icons.mail_outline_rounded,
                  title: '消息中心',
                  textPrimary: textPrimary,
                  textMuted: textMuted,
                  onTap: _openMessagesPage,
                ),
                Divider(height: 1, indent: 16, color: lineColor),
                _mineRow(
                  icon: Icons.settings_outlined,
                  title: '系统与网络设置',
                  textPrimary: textPrimary,
                  textMuted: textMuted,
                  onTap: _openFullSettings,
                ),
                Divider(height: 1, indent: 16, color: lineColor),
                _mineRow(
                  icon: Icons.system_update_alt_rounded,
                  title: '检查版本更新',
                  trailingText: 'v$version',
                  textPrimary: textPrimary,
                  textMuted: textMuted,
                  onTap: checkForSoftwareUpdate,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mineRow({
    required IconData icon,
    required String title,
    String? trailingText,
    required Color textPrimary,
    required Color textMuted,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: textPrimary, size: 22),
      title: Text(title,
          style: TextStyle(
              color: textPrimary, fontSize: 14.5, fontWeight: FontWeight.w500)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailingText != null)
            Text(trailingText,
                style: TextStyle(color: textMuted, fontSize: 12.5)),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, color: textMuted, size: 20),
        ],
      ),
      onTap: onTap,
    );
  }

  void _openDeviceDetail(Peer peer) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ModernMobileDeviceDetailPage(
          peer: peer,
          displayName: _peerName(peer),
          isFavorite: _favIdSet.contains(peer.id),
          onToggleFavorite: () => _toggleFavorite(peer.id),
          onOpenSettings: _openFullSettings,
        ),
      ),
    );
  }
}

/// Crisp 4-pane Windows logo painter clean desktop icon platform badge.
class _WindowsPanePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    const gap = 1.6;
    final w = (size.width - gap) / 2;
    final h = (size.height - gap) / 2;
    final r = Radius.circular(0.8);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), r), paint);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(w + gap, 0, w, h), r), paint);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, h + gap, w, h), r), paint);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(w + gap, h + gap, w, h), r),
        paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Scenic dusk-horizon desktop preview fallback artwork when no live desktop
/// thumbnail has been cached yet.
class _DesktopCoverPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Sky-to-sea dusk gradient
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF9EB5D6),
          Color(0xFFD6B9A8),
          Color(0xFF567396),
          Color(0xFF283A52),
        ],
        stops: [0.0, 0.42, 0.68, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, skyPaint);

    // Subtle sunlit horizon glow
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.25, -0.05),
        radius: 0.9,
        colors: [
          const Color(0xFFFFE5B8).withOpacity(0.52),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, glowPaint);

    // Coastal rock/ridge silhouette on right-bottom
    final ridgePath = Path()
      ..moveTo(size.width * 0.28, size.height)
      ..quadraticBezierTo(size.width * 0.48, size.height * 0.56,
          size.width * 0.72, size.height * 0.38)
      ..quadraticBezierTo(size.width * 0.88, size.height * 0.25, size.width,
          size.height * 0.34)
      ..lineTo(size.width, size.height)
      ..close();
    final ridgePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF8C6447), Color(0xFF4E3628)],
      ).createShader(rect);
    canvas.drawPath(ridgePath, ridgePaint);

    // Subtle sea shimmer lines on left-bottom
    final shimmerPaint = Paint()
      ..color = Colors.white.withOpacity(0.16)
      ..strokeWidth = 1.2;
    for (int i = 0; i < 4; i++) {
      final y = size.height * (0.64 + i * 0.085);
      canvas.drawLine(
          Offset(size.width * 0.06, y), Offset(size.width * (0.36 - i * 0.04), y), shimmerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 1:1 Android Device Detail Page (real desktop preview banner + 5-action strip + quick launch).
class _ModernMobileDeviceDetailPage extends StatefulWidget {
  final Peer peer;
  final String displayName;
  final bool isFavorite;
  final Future<void> Function() onToggleFavorite;
  final VoidCallback onOpenSettings;

  const _ModernMobileDeviceDetailPage({
    required this.peer,
    required this.displayName,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onOpenSettings,
  });

  @override
  State<_ModernMobileDeviceDetailPage> createState() =>
      _ModernMobileDeviceDetailPageState();
}

class _ModernMobileDeviceDetailPageState extends State<_ModernMobileDeviceDetailPage> {
  late bool _isFav;

  @override
  void initState() {
    super.initState();
    _isFav = widget.isFavorite;
    PeerThumbnailStore.loadThumbnail(widget.peer.id).then((f) {
      if (f != null && mounted) setState(() {});
    });
    PeerThumbnailStore.syncRemoteWallpaper(widget.peer.id, force: true);
  }

  Future<void> _connectDesktop({bool viewOnly = false}) async {
    if (viewOnly) {
      await bind.mainSetPeerOption(
          id: widget.peer.id, key: kOptionViewOnly, value: 'Y');
    } else {
      await bind.mainSetPeerOption(
          id: widget.peer.id, key: kOptionViewOnly, value: '');
    }
    if (!mounted) return;
    connect(context, widget.peer.id);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? const Color(0xFF0C121D) : const Color(0xFFF3F5F8);
    final cardBg = isDark ? const Color(0xFF162033) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF111827);
    final textMuted = isDark ? Colors.white60 : const Color(0xFF6B7280);
    final lineColor =
        isDark ? const Color(0xFF23324D) : const Color(0xFFE5E7EB);

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: PeerThumbnailStore.version,
          builder: (_, __, ___) {
            final thumbFile = PeerThumbnailStore.cachedFile(widget.peer.id);
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                // Top bar: < | 在线 badge | Device Name | star | more
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.chevron_left_rounded,
                          color: textPrimary, size: 28),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF181C24),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.circle,
                            size: 7,
                            color: widget.peer.online
                                ? const Color(0xFF22C55E)
                                : const Color(0xFF9CA3AF),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            widget.peer.online ? '在线' : '离线',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _isFav ? '取消收藏' : '收藏设备',
                      icon: Icon(
                        _isFav
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        color: _isFav ? const Color(0xFFF59E0B) : textMuted,
                      ),
                      onPressed: () async {
                        await widget.onToggleFavorite();
                        if (mounted) setState(() => _isFav = !_isFav);
                      },
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert_rounded, color: textPrimary),
                      onSelected: (v) {
                        if (v == 'copy') {
                          Clipboard.setData(
                              ClipboardData(text: widget.peer.id));
                          showToast('设备ID 已复制');
                        } else if (v == 'relay') {
                          bind.mainSetPeerOptionSync(
                              id: widget.peer.id,
                              key: kOptionViewOnly,
                              value: '');
                          connect(context, widget.peer.id, forceRelay: true);
                        } else if (v == 'settings') {
                          widget.onOpenSettings();
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'copy', child: Text('复制设备ID')),
                        PopupMenuItem(
                            value: 'relay', child: Text('使用安全中转连接')),
                        PopupMenuItem(
                            value: 'settings', child: Text('网络与系统设置')),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Large Desktop Preview Card + 5-action strip
                Container(
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: isDark
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.05),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: () => _connectDesktop(),
                        child: SizedBox(
                          height: 210,
                          width: double.infinity,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (thumbFile != null && thumbFile.existsSync())
                                Image.file(
                                  thumbFile,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                )
                              else
                                CustomPaint(
                                  painter: _DesktopCoverPainter(),
                                  child: Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.32),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          loadIcon(26),
                                          const SizedBox(width: 8),
                                          Text(
                                            'ID ${formatID(widget.peer.id)}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black.withOpacity(0.65),
                                      ],
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        '进入桌面',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      SizedBox(width: 4),
                                      Icon(Icons.chevron_right_rounded,
                                          color: Colors.white, size: 20),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // 5-action strip
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          children: [
                            _detailAction(
                              icon: Icons.folder_copy_outlined,
                              label: '文件传输',
                              color: textPrimary,
                              onTap: () => connect(context, widget.peer.id,
                                  isFileTransfer: true),
                            ),
                            _vDiv(lineColor),
                            _detailAction(
                              icon: Icons.ondemand_video_rounded,
                              label: '观看模式',
                              color: textPrimary,
                              onTap: () => _connectDesktop(viewOnly: true),
                            ),
                            _vDiv(lineColor),
                            _detailAction(
                              icon: Icons.terminal_rounded,
                              label: '终端',
                              color: textPrimary,
                              onTap: () => connect(context, widget.peer.id,
                                  isTerminal: true),
                            ),
                            _vDiv(lineColor),
                            _detailAction(
                              icon: Icons.bolt_rounded,
                              label: '安全中转',
                              color: textPrimary,
                              onTap: () {
                                bind.mainSetPeerOptionSync(
                                    id: widget.peer.id,
                                    key: kOptionViewOnly,
                                    value: '');
                                connect(context, widget.peer.id,
                                    forceRelay: true);
                              },
                            ),
                            _vDiv(lineColor),
                            _detailAction(
                              icon: Icons.grid_view_rounded,
                              label: '更多',
                              color: textPrimary,
                              onTap: () {
                                Clipboard.setData(
                                    ClipboardData(text: widget.peer.id));
                                showToast(
                                    '已复制设备ID：${formatID(widget.peer.id)}');
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),
                Text(
                  '快速启动',
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _connectDesktop(),
                  child: Container(
                    height: 112,
                    decoration: BoxDecoration(
                      color: cardBg.withOpacity(isDark ? 0.65 : 0.72),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withOpacity(0.16)
                            : const Color(0xFFD1D5DB),
                        width: 1.3,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withOpacity(0.1)
                                : const Color(0xFFE5E7EB),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.add_rounded,
                              color: textMuted, size: 22),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '一键直连桌面（低延迟模式）',
                          style: TextStyle(
                            color: textMuted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _vDiv(Color color) => Container(width: 1, height: 28, color: color);

  Widget _detailAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 21),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
