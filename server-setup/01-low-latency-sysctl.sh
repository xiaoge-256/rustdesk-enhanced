#!/usr/bin/env bash
# Linux low-latency network tuning for RustDesk self-hosted relay (Ubuntu/Debian, kernel >= 4.9)
set -euo pipefail

cat <<'EOF' | sudo tee /etc/sysctl.d/99-rustdesk-lowlatency.conf
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.ipv4.tcp_rmem = 4096 262144 16777216
net.ipv4.tcp_wmem = 4096 262144 16777216
net.ipv4.udp_rmem_min = 131072
net.ipv4.udp_wmem_min = 131072
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_fastopen = 3
net.core.netdev_max_backlog = 16384
EOF

sudo sysctl --system
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc net.core.rmem_max net.core.wmem_max

if command -v ufw >/dev/null 2>&1; then
  sudo ufw allow 21115:21119/tcp
  sudo ufw allow 21116/udp
  sudo ufw status
fi
