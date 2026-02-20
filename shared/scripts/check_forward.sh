check_forward() {
  # Usage:
  #   check_forward                          # list all DNAT forwards
  #   check_forward <port>                   # match listen OR dest port
  #   check_forward <dest_ip>                # list all forwards to dest_ip
  #   check_forward <port> <dest_ip>         # filter by port + dest_ip (either order)
  #   check_forward <listen_port> <dest_ip> <dest_port>  # exact

  local a="${1:-}" b="${2:-}" c="${3:-}"
  local want_port="" want_ip="" want_lport="" want_dport=""

  is_ip()   { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }
  is_port() { [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 1 <= 10#$1 && 10#$1 <= 65535 )); }

  # choose iptables command (use sudo if not root and sudo works)
  local IPT="iptables"
  if [[ ${EUID:-0} -ne 0 ]]; then
    if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
      IPT="sudo iptables"
    fi
  fi

  # parse args
  if [[ -n "$a" && -z "$b" && -z "$c" ]]; then
    if is_ip "$a"; then
      want_ip="$a"
    elif is_port "$a"; then
      want_port="$a"
    else
      echo "Invalid argument: $a"
      return 1
    fi
  elif [[ -n "$a" && -n "$b" && -z "$c" ]]; then
    # allow either order: (port ip) or (ip port)
    if is_ip "$a" && is_port "$b"; then
      want_ip="$a"; want_port="$b"
    elif is_port "$a" && is_ip "$b"; then
      want_port="$a"; want_ip="$b"
    else
      echo "Usage: check_forward <port> <dest_ip>  (either order)"
      return 1
    fi
  elif [[ -n "$a" && -n "$b" && -n "$c" ]]; then
    if ! is_port "$a" || ! is_ip "$b" || ! is_port "$c"; then
      echo "Usage: check_forward <listen_port> <dest_ip> <dest_port>"
      return 1
    fi
    want_lport="$a"; want_ip="$b"; want_dport="$c"
  elif [[ -z "$a" && -z "$b" && -z "$c" ]]; then
    : # list all
  else
    echo "Usage: check_forward [port|dest_ip] or [port dest_ip] or [listen_port dest_ip dest_port]"
    return 1
  fi

  # collect DNAT rules from PREROUTING
  local lines
  lines="$($IPT -t nat -S PREROUTING 2>/dev/null | grep -E ' -j DNAT ' || true)"

  if [[ -z "$lines" ]]; then
    echo "No DNAT port forwards found in iptables nat/PREROUTING."
    return 0
  fi

  local found=0
  echo "Listen -> Destination"
  echo "---------------------"

  while IFS= read -r line; do
    # Example:
    # -A PREROUTING -p tcp -m tcp --dport 8080 -j DNAT --to-destination 10.0.3.103:8080
    [[ "$line" =~ --dport[[:space:]]+([0-9]{1,5}) ]] || continue
    local lport="${BASH_REMATCH[1]}"

    [[ "$line" =~ --to-destination[[:space:]]+([0-9\.]+)(:([0-9]{1,5}))? ]] || continue
    local dip="${BASH_REMATCH[1]}"
    local dport="${BASH_REMATCH[3]}"
    [[ -z "$dport" ]] && dport="$lport"

    # Filters
    if [[ -n "$want_ip" && "$dip" != "$want_ip" ]]; then
      continue
    fi

    if [[ -n "$want_lport" && -n "$want_dport" ]]; then
      [[ "$lport" == "$want_lport" && "$dport" == "$want_dport" ]] || continue
    elif [[ -n "$want_port" ]]; then
      # match either listen or dest port
      if [[ "$lport" != "$want_port" && "$dport" != "$want_port" ]]; then
        continue
      fi
    fi

    found=1

    local tag=""
    if [[ -n "$want_port" ]]; then
      if [[ "$lport" == "$want_port" && "$dport" == "$want_port" ]]; then
        tag=" (matches listen+dest port)"
      elif [[ "$lport" == "$want_port" ]]; then
        tag=" (matches listen port)"
      elif [[ "$dport" == "$want_port" ]]; then
        tag=" (matches dest port)"
      fi
    fi

    printf "tcp/%s -> %s:%s%s\n" "$lport" "$dip" "$dport" "$tag"
  done <<< "$lines"

  if [[ "$found" -eq 0 ]]; then
    if [[ -n "$want_ip" && -n "$want_port" ]]; then
      echo "No forwards found for dest_ip=$want_ip matching port=$want_port."
    elif [[ -n "$want_ip" ]]; then
      echo "No forwards found for dest_ip=$want_ip."
    elif [[ -n "$want_port" ]]; then
      echo "No forwards found matching port=$want_port (listen or dest)."
    else
      echo "No matching forwards found."
    fi
    return 1
  fi
}

