#!/usr/bin/env python3
"""Self-hosted zero-dependency wallpaper sync upload endpoint (listens on 127.0.0.1:18791).
Configure via environment variables:
  WALLPAPER_STORAGE_DIR  Output directory (default: /var/www/rustdesk-wallpapers)
  WALLPAPER_HMAC_SECRET  Strong random shared secret matching build-time RUSTDESK_WALLPAPER_HMAC_SECRET
"""
import hashlib, hmac, os, re, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

STORAGE_DIR = Path(os.environ.get("WALLPAPER_STORAGE_DIR", "/var/www/rustdesk-wallpapers"))
SECRET_RAW = os.environ.get("WALLPAPER_HMAC_SECRET", "")
if not SECRET_RAW:
    raise SystemExit("WALLPAPER_HMAC_SECRET environment variable must be set")
SECRET = SECRET_RAW.encode("utf-8")
MAX_BYTES = 256 * 1024
SKEW_SECS = 600
KEY_RE = re.compile(r"^[0-9a-f]{64}$")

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
        msg = f"{dev_key}\n{ts_raw}\n{body_hash}".encode("utf-8")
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
    ThreadingHTTPServer(("127.0.0.1", 18791), WallpaperHandler).serve_forever()
