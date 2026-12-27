#!/usr/bin/env bash
# One-click coturn STUN/TURN UDP relay setup for RustDesk Low-Latency Enhanced Edition (v1.5.19+)
#
# Automatically derives the deterministic TURN credential from your self-hosted RustDesk
# public key (id_ed25519.pub):
#   username = rdturn
#   password = HMAC-SHA256(key = pub_key.trim(), msg = "rustdesk-turn-v1").hexdigest()[:32]
#
# Clients (>= v1.5.19) automatically compute the identical STUN/TURN endpoint from the
# Relay/ID server and Key configured in Settings -> Network, with zero extra client setup.
set -euo pipefail

PUBKEY_PATH="${1:-}"
PUBLIC_IP="${2:-}"
TURN_PORT="${TURN_PORT:-3478}"
MIN_PORT="${MIN_PORT:-49152}"
MAX_PORT="${MAX_PORT:-65535}"

if [[ -z "$PUBKEY_PATH" ]]; then
  for cand in \
    /opt/rustdesk-relay/data/id_ed25519.pub \
    /opt/rustdesk/data/id_ed25519.pub \
    /root/rustdesk/data/id_ed25519.pub \
    ./data/id_ed25519.pub; do
    if [[ -f "$cand" ]]; then
      PUBKEY_PATH="$cand"
      break
    fi
  done
fi

if [[ -z "$PUBKEY_PATH" || ! -f "$PUBKEY_PATH" ]]; then
  echo "ERROR: Cannot find id_ed25519.pub. Pass its path as the first argument:" >&2
  echo "  sudo bash $0 /path/to/id_ed25519.pub [PUBLIC_IP]" >&2
  exit 1
fi

if [[ -z "$PUBLIC_IP" ]]; then
  PUBLIC_IP="$(curl -4 -fsS --max-time 5 https://api.ipify.org || curl -4 -fsS --max-time 5 https://ifconfig.me || true)"
fi
if [[ -z "$PUBLIC_IP" ]]; then
  echo "ERROR: Failed to auto-detect public IPv4. Pass it as the second argument:" >&2
  echo "  sudo bash $0 \"$PUBKEY_PATH\" <YOUR_PUBLIC_IP>" >&2
  exit 1
fi

PRIVATE_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}')"
if [[ -z "$PRIVATE_IP" ]]; then
  PRIVATE_IP="$PUBLIC_IP"
fi

TURN_PASS="$(python3 - "$PUBKEY_PATH" <<'PY'
import hmac, hashlib, sys
pub = open(sys.argv[1], 'r', encoding='utf-8').read().strip()
if not pub:
    raise SystemExit("empty public key")
print(hmac.new(pub.encode('utf-8'), b'rustdesk-turn-v1', hashlib.sha256).hexdigest()[:32])
PY
)"

echo "[1/4] Installing coturn ..."
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq coturn

if [[ -f /etc/default/coturn ]]; then
  sudo sed -i 's/^#\?TURNSERVER_ENABLED=.*/TURNSERVER_ENABLED=1/' /etc/default/coturn
fi

echo "[2/4] Writing /etc/turnserver.conf ..."
cat <<EOF | sudo tee /etc/turnserver.conf >/dev/null
listening-port=${TURN_PORT}
listening-ip=0.0.0.0
relay-ip=${PRIVATE_IP}
external-ip=${PUBLIC_IP}/${PRIVATE_IP}
min-port=${MIN_PORT}
max-port=${MAX_PORT}
fingerprint
lt-cred-mech
realm=rustdesk-turn
user=rdturn:${TURN_PASS}
no-multicast-peers
no-loopback-peers
no-cli
no-tls
no-dtls
bps-capacity=0
total-quota=0
stale-nonce=600
log-file=/var/log/turnserver.log
simple-log
EOF

echo "[3/4] Enabling and starting coturn ..."
sudo systemctl enable coturn
sudo systemctl restart coturn
sudo systemctl is-active --quiet coturn

echo "[4/4] Configuring UFW (if active) ..."
if command -v ufw >/dev/null 2>&1; then
  sudo ufw allow "${TURN_PORT}/udp" || true
  sudo ufw allow "${TURN_PORT}/tcp" || true
  sudo ufw allow "${MIN_PORT}:${MAX_PORT}/udp" || true
fi

echo "=== coturn TURN/UDP relay is ACTIVE ==="
echo "  Public IP : ${PUBLIC_IP} (private relay-ip: ${PRIVATE_IP})"
echo "  Port      : ${TURN_PORT} (UDP + TCP), relay UDP range ${MIN_PORT}-${MAX_PORT}"
echo "  PubKey    : ${PUBKEY_PATH}"
echo "  IMPORTANT : Make sure your cloud provider security group / firewall allows:"
echo "              - UDP ${TURN_PORT} & TCP ${TURN_PORT}"
echo "              - UDP ${MIN_PORT}-${MAX_PORT}"
