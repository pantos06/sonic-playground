#!/usr/bin/env bash
set -euo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

# Podman HTTP API port (Docker-compatible)
# 2375 = default insecure Docker API port
PODMAN_API_PORT="${PODMAN_API_PORT:-2375}"

# IP address of lxc-1 on the LXC bridge
# Change if your lxc-1 has a different IP
LXC1_IP="${LXC1_IP:-10.0.3.100}"

# Bind address for the API
# Recommended: bind only to the LXC IP, not 0.0.0.0
BIND_ADDR="${BIND_ADDR:-$LXC1_IP}"

###############################################################################
# INTERNALS
###############################################################################

UNIT_NAME="podman-http-api.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"

###############################################################################
# CHECKS
###############################################################################

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: run this script as root (sudo)."
  exit 1
fi

if ! command -v podman >/dev/null 2>&1; then
  echo "ERROR: podman is not installed on this container (lxc-1)."
  exit 1
fi

###############################################################################
# CREATE SYSTEMD SERVICE
###############################################################################

cat >"${UNIT_FILE}" <<EOF
[Unit]
Description=Podman HTTP API (TCP ${BIND_ADDR}:${PODMAN_API_PORT})
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/podman system service --time=0 tcp:${BIND_ADDR}:${PODMAN_API_PORT}
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF

###############################################################################
# ENABLE + START
###############################################################################

systemctl daemon-reload
systemctl enable --now "${UNIT_NAME}"

###############################################################################
# VERIFY
###############################################################################

echo
echo "✅ Podman HTTP API enabled"
echo "   Address : http://${BIND_ADDR}:${PODMAN_API_PORT}"
echo "   Port    : ${PODMAN_API_PORT}"
echo

echo "Listening sockets:"
ss -lntp | grep ":${PODMAN_API_PORT}" || {
  echo "❌ Podman API is NOT listening on port ${PODMAN_API_PORT}"
  echo "Check logs with:"
  echo "  journalctl -u ${UNIT_NAME} -n 200 --no-pager"
  exit 1
}

###############################################################################
# USAGE INFO
###############################################################################

echo
echo "=== Test from lxc-2 ==="
echo "curl http://${LXC1_IP}:${PODMAN_API_PORT}/version"
echo "curl http://${LXC1_IP}:${PODMAN_API_PORT}/v1.40/version"
echo
echo "=== Service management (lxc-1) ==="
echo "systemctl status ${UNIT_NAME}"
echo "journalctl -u ${UNIT_NAME} -f"
echo
echo "Done."
