#!/bin/bash
# Script to set up port forwarding from LXC containers to the VM
# This allows accessing services running in containers from the host machine
# Port forwarding chain: Host -> VM (via Vagrant) -> LXC Container
#
# Usage:
#   ./setup_port_forwarding.sh
#   Or source it and call: setup_port_forward <container_name> <container_port> [vm_port]
#
# Port mappings are defined in the PORT_MAPPINGS array below

set -euo pipefail

# Container IP mapping
declare -A CONTAINER_IPS=(
    ["iotedge"]="10.0.3.100"
    ["app"]="10.0.3.101"
    ["cube"]="10.0.3.102"
    ["ecran"]="10.0.3.103"
    ["scvp"]="10.0.3.104"
    ["sauth"]="10.0.3.105"
)

# Port forwarding mappings
# Format: "container_name:container_port:vm_port" or "container_name:container_port" (uses same port)
# Examples:
#   "ecran:8080"          -> forwards VM:8080 to ecran:8080
#   "ecran:3000:3000"     -> forwards VM:3000 to ecran:3000
#   "iotedge:5000:5000"   -> forwards VM:5000 to iotedge:5000
PORT_MAPPINGS=(
    # Add your port mappings here
    # "ecran:8080"
    # "iotedge:5000"
    # "scvp:3003:3003"
)

# Check if running as root
need_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo "ERROR: This script must be run as root (use sudo)" >&2
        exit 1
    fi
}

# Check if iptables is available
has_iptables() {
    command -v iptables >/dev/null 2>&1
}

# Check if socat is available
has_socat() {
    command -v socat >/dev/null 2>&1
}

# Install socat if needed
install_socat() {
    if ! has_socat; then
        echo "==> Installing socat for port forwarding..."
        apt-get update -y
        apt-get install -y socat
    fi
}

# Install iptables-persistent to save rules
install_iptables_persistent() {
    if ! command -v netfilter-persistent >/dev/null 2>&1 && ! command -v iptables-save >/dev/null 2>&1; then
        echo "==> Installing iptables-persistent..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y
        apt-get install -y iptables-persistent || apt-get install -y netfilter-persistent || true
    fi
}

# Save iptables rules to make them persistent
save_iptables_rules() {
    echo "  Saving iptables rules to make them persistent..."
    
    # Try different methods to save rules
    if command -v netfilter-persistent >/dev/null 2>&1; then
        netfilter-persistent save || true
        echo "    Rules saved using netfilter-persistent"
    elif command -v iptables-save >/dev/null 2>&1; then
        # Save to the standard location
        if [ -d /etc/iptables ]; then
            iptables-save > /etc/iptables/rules.v4 || true
            echo "    Rules saved to /etc/iptables/rules.v4"
        else
            mkdir -p /etc/iptables
            iptables-save > /etc/iptables/rules.v4 || true
            echo "    Rules saved to /etc/iptables/rules.v4"
        fi
        # Also try netfilter-persistent location
        if [ -d /etc/iptables/rules.d ]; then
            iptables-save > /etc/iptables/rules.d/rules.v4 || true
        fi
    else
        echo "    WARNING: Could not save iptables rules (iptables-persistent not installed)"
        echo "    Install with: apt-get install -y iptables-persistent"
    fi
}

# Setup port forwarding using iptables (preferred method)
setup_iptables_forward() {
    local container_ip="$1"
    local container_port="$2"
    local vm_port="$3"
    
    echo "  Setting up iptables forwarding: VM:${vm_port} -> ${container_ip}:${container_port}"
    
    # Enable IP forwarding
    sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true
    if ! grep -q "net.ipv4.ip_forward=1" /etc/sysctl.conf 2>/dev/null; then
        echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
    fi
    
    # Add iptables rules for port forwarding
    # DNAT: Change destination to container IP:port
    if ! iptables -t nat -C PREROUTING -p tcp --dport "${vm_port}" -j DNAT --to-destination "${container_ip}:${container_port}" 2>/dev/null; then
        iptables -t nat -A PREROUTING -p tcp --dport "${vm_port}" -j DNAT --to-destination "${container_ip}:${container_port}"
        echo "    Added PREROUTING rule"
    fi
    
    # Allow forwarding
    if ! iptables -C FORWARD -d "${container_ip}" -p tcp --dport "${container_port}" -j ACCEPT 2>/dev/null; then
        iptables -A FORWARD -d "${container_ip}" -p tcp --dport "${container_port}" -j ACCEPT
        echo "    Added FORWARD rule"
    fi
    
    # SNAT for return traffic (if needed)
    if ! iptables -t nat -C POSTROUTING -s "${container_ip}" -j MASQUERADE 2>/dev/null; then
        iptables -t nat -A POSTROUTING -s "${container_ip}" -j MASQUERADE
        echo "    Added POSTROUTING MASQUERADE rule"
    fi
    
    # Save rules to make them persistent
    save_iptables_rules
}

# Setup port forwarding using socat (fallback method)
setup_socat_forward() {
    local container_ip="$1"
    local container_port="$2"
    local vm_port="$3"
    
    echo "  Setting up socat forwarding: VM:${vm_port} -> ${container_ip}:${container_port}"
    
    # Create systemd service for persistent forwarding
    local service_name="port-forward-${container_ip//./-}-${container_port}"
    local service_file="/etc/systemd/system/${service_name}.service"
    
    cat > "${service_file}" <<EOF
[Unit]
Description=Port forward ${vm_port} to ${container_ip}:${container_port}
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/socat TCP-LISTEN:${vm_port},fork,reuseaddr TCP:${container_ip}:${container_port}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    systemctl enable "${service_name}"
    systemctl restart "${service_name}"
    
    echo "    Created systemd service: ${service_name}"
}

# Setup port forwarding for a single mapping
setup_port_forward() {
    local mapping="$1"
    local container_name
    local container_port
    local vm_port
    
    # Parse mapping: "container:port" or "container:port:vm_port"
    if [[ "$mapping" == *:*:* ]]; then
        IFS=':' read -r container_name container_port vm_port <<< "$mapping"
    elif [[ "$mapping" == *:* ]]; then
        IFS=':' read -r container_name container_port <<< "$mapping"
        vm_port="${container_port}"
    else
        echo "ERROR: Invalid port mapping format: ${mapping}"
        echo "  Expected format: container_name:container_port or container_name:container_port:vm_port"
        return 1
    fi
    
    # Get container IP
    if [[ -z "${CONTAINER_IPS[$container_name]:-}" ]]; then
        echo "ERROR: Unknown container: ${container_name}"
        echo "  Available containers: ${!CONTAINER_IPS[*]}"
        return 1
    fi
    
    local container_ip="${CONTAINER_IPS[$container_name]}"
    
    echo "==> Setting up port forwarding for ${container_name}:"
    echo "    Container: ${container_ip}:${container_port}"
    echo "    VM: ${vm_port}"
    
    # Try iptables first, fallback to socat
    if has_iptables; then
        setup_iptables_forward "${container_ip}" "${container_port}" "${vm_port}"
    elif has_socat || install_socat; then
        setup_socat_forward "${container_ip}" "${container_port}" "${vm_port}"
    else
        echo "ERROR: Neither iptables nor socat is available for port forwarding"
        return 1
    fi
    
    echo "    Port forwarding configured successfully"
}

# Main function
main() {
    need_root
    
    echo "=========================================="
    echo "Setting up port forwarding for LXC containers"
    echo "=========================================="
    echo ""
    
    if [ ${#PORT_MAPPINGS[@]} -eq 0 ]; then
        echo "No port mappings configured."
        echo "Edit this script and add mappings to PORT_MAPPINGS array."
        echo ""
        echo "Example:"
        echo '  PORT_MAPPINGS=('
        echo '      "ecran:8080"'
        echo '      "iotedge:5000"'
        echo '      "scvp:3003:3003"'
        echo '  )'
        exit 0
    fi
    
    # Install iptables-persistent if using iptables
    if has_iptables; then
        install_iptables_persistent
    elif ! has_socat; then
        install_socat
    fi
    
    # Setup each port mapping
    for mapping in "${PORT_MAPPINGS[@]}"; do
        setup_port_forward "${mapping}"
        echo ""
    done
    
    # Final save of iptables rules if using iptables
    if has_iptables; then
        save_iptables_rules
    fi
    
    echo "=========================================="
    echo "Port forwarding setup complete!"
    echo "=========================================="
    echo ""
    echo "Note: Make sure the corresponding ports are forwarded in Vagrantfile"
    echo "      from VM to host for external access."
    echo ""
    echo "To verify port forwarding:"
    echo "  iptables -t nat -L -n -v  # for iptables method"
    echo "  systemctl status port-forward-*  # for socat method"
}

# If script is executed directly, run main
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi

