import 'package:flutter_hbb/mobile/widgets/peer_thumbnail_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PeerThumbnailStore dynamic relay server wallpaper URL resolution', () {
    test('returns empty list when no self-hosted server is configured', () {
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: '',
          idServer: '',
        ),
        isEmpty,
      );
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: '   ',
          idServer: ' , ',
        ),
        isEmpty,
      );
    });

    test('prefers relay-server over custom-rendezvous-server and strips port for IPv4',
        () {
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: '198.51.100.10:21117',
          idServer: '203.0.113.5:21116',
        ),
        ['http://198.51.100.10/rustdesk-wallpapers'],
      );
    });

    test('falls back to custom-rendezvous-server when relay-server is empty', () {
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: '',
          idServer: 'relay.example.com:21116',
        ),
        [
          'https://relay.example.com/rustdesk-wallpapers',
          'http://relay.example.com/rustdesk-wallpapers',
        ],
      );
    });

    test('supports IPv6 literal and explicit scheme URLs', () {
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: '[2001:db8::1]:21117',
          idServer: '',
        ),
        ['http://[2001:db8::1]/rustdesk-wallpapers'],
      );
      expect(
        PeerThumbnailStore.resolveWallpaperBaseUrlsFromConfig(
          relayServer: 'https://wp.example.com:8443/extra',
          idServer: '',
        ),
        ['https://wp.example.com:8443/rustdesk-wallpapers'],
      );
    });
  });
}
