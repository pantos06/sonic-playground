unforward_port() {
  local LISTEN_PORT="$1"
  local DEST_IP="$2"
  local DEST_PORT="${3:-$1}"

  if [[ -z "$LISTEN_PORT" || -z "$DEST_IP" ]]; then
    echo "Usage: unforward_port <listen_port> <dest_ip> [dest_port]"
    return 1
  fi

  if [[ ${EUID:-0} -ne 0 ]]; then
    echo "Must be run as root (sudo)."
    return 1
  fi

  # Remove DNAT
  iptables -t nat -D PREROUTING -p tcp --dport "$LISTEN_PORT" \
    -j DNAT --to-destination "$DEST_IP:$DEST_PORT" 2>/dev/null || true

  # Remove forward allow
  iptables -D FORWARD -p tcp -d "$DEST_IP" --dport "$DEST_PORT" -j ACCEPT 2>/dev/null || true

  echo "✔ Removed forwarding tcp/$LISTEN_PORT → $DEST_IP:$DEST_PORT"
}
