forward_port() {
  local LISTEN_PORT="$1"
  local DEST_IP="$2"
  local DEST_PORT="${3:-$1}"

  if [[ -z "$LISTEN_PORT" || -z "$DEST_IP" ]]; then
    echo "Usage: forward_port <listen_port> <dest_ip> [dest_port]"
    return 1
  fi

  if [[ ${EUID:-0} -ne 0 ]]; then
    echo "Must be run as root (sudo)."
    return 1
  fi

  # Enable IPv4 forwarding
  sysctl -w net.ipv4.ip_forward=1 >/dev/null

  # DNAT
  iptables -t nat -C PREROUTING -p tcp --dport "$LISTEN_PORT" \
    -j DNAT --to-destination "$DEST_IP:$DEST_PORT" 2>/dev/null \
  || iptables -t nat -A PREROUTING -p tcp --dport "$LISTEN_PORT" \
    -j DNAT --to-destination "$DEST_IP:$DEST_PORT"

  # Forward allow
  iptables -C FORWARD -p tcp -d "$DEST_IP" --dport "$DEST_PORT" -j ACCEPT 2>/dev/null \
  || iptables -A FORWARD -p tcp -d "$DEST_IP" --dport "$DEST_PORT" -j ACCEPT

  # Allow return traffic
  iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null \
  || iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

  echo "✔ Forwarding tcp/$LISTEN_PORT → $DEST_IP:$DEST_PORT"
}
