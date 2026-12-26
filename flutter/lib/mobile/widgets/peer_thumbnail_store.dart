import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Persists both synced Windows system wallpapers (from optional self-hosted wallpaper service) and
/// lightweight live-session desktop thumbnails per peer ID so the Modern
/// "可控设备" card list and device detail page display real computer wallpapers.
class PeerThumbnailStore {
  PeerThumbnailStore._();

  /// Optional self-hosted wallpaper sync base URL injected via
  /// `--dart-define=RUSTDESK_WALLPAPER_BASE_URL=https://your-domain/rustdesk-wallpapers`.
  /// Leave empty to disable remote wallpaper fetching (local Windows direct-read still works).
  static const String _kWallpaperBaseUrl = String.fromEnvironment(
    'RUSTDESK_WALLPAPER_BASE_URL',
    defaultValue: '',
  );

  static final ValueNotifier<int> version = ValueNotifier<int>(0);
  static final Map<String, File?> _wallpaperCache = <String, File?>{};
  static final Map<String, File?> _thumbCache = <String, File?>{};
  static final Map<String, int> _lastCaptureMs = <String, int>{};
  static final Map<String, int> _lastSyncMs = <String, int>{};
  static final Set<String> _inFlightSync = <String>{};

  static String? _thumbDirPath;
  static String? _wallpaperDirPath;

  static String _sanitizeId(String peerId) =>
      peerId.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '');

  /// Deterministic anonymous 64-char hex device key matching Windows Rust uploader:
  /// `sha256("rustdesk-wp-v1:" + sanitizedId)`.
  static String deviceKeyForId(String peerId) {
    final clean = _sanitizeId(peerId);
    return sha256.convert(utf8.encode('rustdesk-wp-v1:$clean')).toString();
  }

  static String wallpaperUrlForId(String peerId) => _kWallpaperBaseUrl.isEmpty
      ? ''
      : '$_kWallpaperBaseUrl/${deviceKeyForId(peerId)}.jpg';

  static Future<String?> _ensureThumbDir() async {
    if (_thumbDirPath != null) return _thumbDirPath;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/peer_thumbs');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _thumbDirPath = dir.path;
      return _thumbDirPath;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _ensureWallpaperDir() async {
    if (_wallpaperDirPath != null) return _wallpaperDirPath;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/peer_wallpapers');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _wallpaperDirPath = dir.path;
      return _wallpaperDirPath;
    } catch (_) {
      return null;
    }
  }

  /// Synchronous best-effort lookup: prefers synced real PC system wallpaper,
  /// then falls back to cached live desktop screenshot.
  static File? cachedFile(String peerId) {
    final key = _sanitizeId(peerId);
    if (key.isEmpty) return null;
    final wp = _wallpaperCache[key];
    if (wp != null && wp.existsSync()) return wp;
    final thumb = _thumbCache[key];
    if (thumb != null && thumb.existsSync()) return thumb;
    return null;
  }

  /// Windows-only zero-latency lookup for the local PC's currently active
  /// rendered desktop wallpaper (`%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper`).
  static File? localWindowsWallpaperFile() {
    if (!Platform.isWindows) return null;
    try {
      final appData = Platform.environment['APPDATA'];
      if (appData == null || appData.isEmpty) return null;
      final file = File(
          '$appData\\Microsoft\\Windows\\Themes\\TranscodedWallpaper');
      if (file.existsSync() && file.lengthSync() > 256) {
        return file;
      }
    } catch (_) {}
    return null;
  }

  static Future<File?> loadThumbnail(String peerId) async {
    final key = _sanitizeId(peerId);
    if (key.isEmpty) return null;

    // 1. Prefer locally cached real system wallpaper synced from Windows host
    final wpDir = await _ensureWallpaperDir();
    if (wpDir != null) {
      final wpFile = File('$wpDir/$key.jpg');
      if (await wpFile.exists() && (await wpFile.length()) > 256) {
        _wallpaperCache[key] = wpFile;
        return wpFile;
      }
      _wallpaperCache[key] = null;
    }

    // 2. Fallback to last live-session desktop screenshot
    final thumbDir = await _ensureThumbDir();
    if (thumbDir != null) {
      final file = File('$thumbDir/$key.png');
      if (await file.exists() && (await file.length()) > 256) {
        _thumbCache[key] = file;
        return file;
      }
      _thumbCache[key] = null;
    }
    return null;
  }

  /// Fetches the peer's latest Windows system wallpaper from optional self-hosted wallpaper service using
  /// conditional HTTP ETag (`If-None-Match`) so unchanged wallpapers cost 0 bytes.
  static Future<bool> syncRemoteWallpaper(
    String peerId, {
    bool force = false,
  }) async {
    final key = _sanitizeId(peerId);
    if (key.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final prev = _lastSyncMs[key] ?? 0;
    if (!force && now - prev < 20000) return false;
    if (_inFlightSync.contains(key)) return false;

    _inFlightSync.add(key);
    _lastSyncMs[key] = now;
    HttpClient? client;
    try {
      final wpDir = await _ensureWallpaperDir();
      if (wpDir == null) return false;
      final target = File('$wpDir/$key.jpg');
      final etagFile = File('$wpDir/$key.etag');

      String? cachedEtag;
      if (await target.exists() && (await target.length()) > 256) {
        _wallpaperCache[key] = target;
        if (await etagFile.exists()) {
          final raw = (await etagFile.readAsString()).trim();
          if (raw.isNotEmpty) cachedEtag = raw;
        }
      }

      client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
      final req = await client
          .getUrl(Uri.parse(wallpaperUrlForId(key)))
          .timeout(const Duration(seconds: 8));
      if (cachedEtag != null) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, cachedEtag);
      }
      final resp = await req.close().timeout(const Duration(seconds: 8));

      if (resp.statusCode == HttpStatus.notModified) {
        await resp.drain<void>();
        return false;
      }
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return false;
      }

      final chunks = <int>[];
      await for (final c in resp) {
        chunks.addAll(c);
        if (chunks.length > 300 * 1024) {
          return false;
        }
      }
      if (chunks.length < 256 ||
          chunks[0] != 0xFF ||
          chunks[1] != 0xD8 ||
          chunks[2] != 0xFF) {
        return false;
      }

      final tmp = File('$wpDir/$key.jpg.tmp');
      await tmp.writeAsBytes(chunks, flush: true);
      await tmp.rename(target.path);

      final newEtag = resp.headers.value(HttpHeaders.etagHeader);
      if (newEtag != null && newEtag.trim().isNotEmpty) {
        await etagFile.writeAsString(newEtag.trim(), flush: true);
      }

      _wallpaperCache[key] = target;
      FileImage(target).evict();
      version.value++;
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
      _inFlightSync.remove(key);
    }
  }

  static Future<void> captureFromBoundary(
    String peerId,
    GlobalKey boundaryKey, {
    bool force = false,
  }) async {
    final key = _sanitizeId(peerId);
    if (key.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final prev = _lastCaptureMs[key] ?? 0;
    if (!force && now - prev < 15000) return;

    try {
      final renderObj = boundaryKey.currentContext?.findRenderObject();
      if (renderObj is! RenderRepaintBoundary) return;
      if (!renderObj.hasSize ||
          renderObj.size.width < 40 ||
          renderObj.size.height < 40) {
        return;
      }
      final ratio = (360.0 / renderObj.size.width).clamp(0.18, 0.45);
      final ui.Image image = await renderObj.toImage(pixelRatio: ratio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null || byteData.lengthInBytes < 256) return;

      final dir = await _ensureThumbDir();
      if (dir == null) return;
      final tmp = File('$dir/$key.png.tmp');
      final target = File('$dir/$key.png');
      await tmp.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
      await tmp.rename(target.path);

      _lastCaptureMs[key] = now;
      _thumbCache[key] = target;
      FileImage(target).evict();
      version.value++;
    } catch (e) {
      debugPrint('PeerThumbnailStore capture skipped: $e');
    }
  }
}
