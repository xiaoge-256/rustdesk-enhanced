#!/usr/bin/env bash
# RustDesk Relay Ed25519 Key inspection, manual generation, and rotation helper
set -euo pipefail

# 1. Auto-generated key pair (after first `docker compose up -d`)
if [ -f ./data/id_ed25519.pub ]; then
  chmod 600 ./data/id_ed25519 || true
  chmod 644 ./data/id_ed25519.pub || true
  echo "=== Public Key (paste into client Settings -> Network -> ID/Relay Server -> Key) ==="
  cat ./data/id_ed25519.pub
  echo ""
fi

# 2. Manual offline generation (for multi-node sync or manual rotation):
# docker run --rm --entrypoint rustdesk-utils rustdesk/rustdesk-server:latest genkeypair
# printf '%s' '<GENERATED_PUBLIC_KEY>' > ./data/id_ed25519.pub
# printf '%s' '<GENERATED_SECRET_KEY>' > ./data/id_ed25519
# chmod 600 ./data/id_ed25519 && docker compose restart
