#!/usr/bin/env python3
"""Self-hosted zero-dependency wallpaper sync upload endpoint (listens on 127.0.0.1:18791).

The RustDesk Windows client derives its upload URL from the user's configured
Settings -> Network -> Relay Server (falling back to ID Server) and derives its
HMAC secret deterministically from the user's configured Relay Key (id_ed25519.pub):
    sha256("rustdesk-wp-hmac-v1:" + relay_key.strip()).hexdigest()

Configure via environment variables (priority order):
  1. WALLPAPER_HMAC_SECRET    Optional explicit HMAC secret override
  2. WALLPAPER_RELAY_KEY      Public key string from id_ed25519.pub
  3. WALLPAPER_RELAY_KEY_FILE Path to id_ed25519.pub
                              (default auto-detect: /opt/rustdesk-relay/data/id_ed25519.pub)
  WALLPAPER_STORAGE_DIR       Output directory (default: /var/www/rustdesk-wallpapers)
  WALLPAPER_BIND              Listen address (default: 127.0.0.1:18791)
"""
import hashlib
import hmac
import os
import re
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

STORAGE_DIR = Path(os.environ.get("WALLPAPER_STORAGE_DIR", "/var/www/rustdesk-wallpapers"))
MAX_BYTES = 256 * 1024
SKEW_SECS = 600
KEY_RE = re.compile(r"^[0-9a-f]{64}$")

DEFAULT_KEY_FILES = (
    "/opt/rustdesk-relay/data/id_ed25519.pub",
    "/opt/rustdesk/data/id_ed25519.pub",
    "/opt/rustdesk-server/data/id_ed25519.pub",
    "/opt/rustdesk/id_ed25519.pub",
    "/var/lib/rustdesk-server/id_ed25519.pub",
)


def derive_hmac_secret(relay_key: str) -> str:
    return hashlib.sha256(f"rustdesk-wp-hmac-v1:{relay_key.strip()}".encode("utf-8")).hexdigest()


def load_secret() -> bytes:
    explicit = os.environ.get("WALLPAPER_HMAC_SECRET", "").strip()
    if explicit:
        return explicit.encode("utf-8")

    relay_key = os.environ.get("WALLPAPER_RELAY_KEY", "").strip()
    if relay_key:
        return derive_hmac_secret(relay_key).encode("utf-8")

    key_file_env = os.environ.get("WALLPAPER_RELAY_KEY_FILE", "").strip()
    candidates = [key_file_env] if key_file_env else list(DEFAULT_KEY_FILES)
    for path_str in candidates:
        p = Path(path_str)
        if p.is_file():
            content = p.read_text(encoding="utf-8").strip()
            if content:
                return derive_hmac_secret(content).encode("utf-8")

    raise SystemExit(
        "Failed to resolve HMAC secret: set WALLPAPER_RELAY_KEY_FILE (path to id_ed25519.pub), "
        "WALLPAPER_RELAY_KEY, or WALLPAPER_HMAC_SECRET."
    )


SECRET = load_secret()


class WallpaperHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/upload":
            return self._send(404, b'{"error":"not found"}')
        dev_key = (self.headers.get("X-Device-Key") or "").lower().strip()
        ts_raw = (self.headers.get("X-Timestamp") or "").strip()
        sig = (self.headers.get("X-Wallpaper-Sig") or "").lower().strip()
        if not KEY_RE.match(dev_key) or not ts_raw.isdigit():
            return self._send(400, b'{"error":"invalid headers"}')
        if abs(int(time.time()) - int(ts_raw)) > SKEW_SECS:
            return self._send(401, b'{"error":"timestamp expired"}')
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 256 or length > MAX_BYTES:
            return self._send(413, b'{"error":"invalid size"}')
        body = self.rfile.read(length)
        if body[:2] != b"\xff\xd8":
            return self._send(415, b'{"error":"jpeg only"}')
        body_hash = hashlib.sha256(body).hexdigest()
        # Must match Rust client format: "{device_key}:{timestamp}:{body_sha256}"
        msg = f"{dev_key}:{ts_raw}:{body_hash}".encode("utf-8")
        expected = hmac.new(SECRET, msg, hashlib.sha256).hexdigest()
        if not hmac.compare_digest(expected, sig):
            return self._send(403, b'{"error":"bad signature"}')
        STORAGE_DIR.mkdir(parents=True, exist_ok=True)
        tmp = STORAGE_DIR / f".{dev_key}.jpg.tmp"
        dst = STORAGE_DIR / f"{dev_key}.jpg"
        tmp.write_bytes(body)
        os.replace(tmp, dst)
        return self._send(200, b'{"ok":true}')

    def _send(self, code, payload):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    bind_raw = os.environ.get("WALLPAPER_BIND", "127.0.0.1:18791")
    host, _, port_str = bind_raw.rpartition(":")
    ThreadingHTTPServer((host or "127.0.0.1", int(port_str or "18791")), WallpaperHandler).serve_forever()
