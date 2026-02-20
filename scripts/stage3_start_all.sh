#!/bin/bash
set -euo pipefail

# Stage 3: Start all LXC containers together
# Usage: ./stage3_start_all.sh

# Find project root
if [ -d "/vagrant_sonic/lxc" ]; then
    SCRIPT_DIR="/vagrant_sonic"
elif [ -d "/vagrant/lxc" ]; then
    SCRIPT_DIR="/vagrant"
else
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    [ -d "$SCRIPT_DIR/lxc" ] || SCRIPT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
fi

source "${SCRIPT_DIR}/lib/sonic_common.sh"

echo ""
echo "==> Stage 3: Starting all LXC containers"
echo ""

# Optional: enable autostart for production use
# Uncomment to have containers start on host boot:
# for container in "${!CONTAINER_IPS[@]}"; do
#     local config_file="/var/lib/lxc/${container}/config"
#     if [ -f "$config_file" ]; then
#         sed -i 's/^lxc.start.auto.*/lxc.start.auto = 1/' "$config_file" 2>/dev/null || true
#     fi
# done

started=0
skipped=0
missing=0

for container in "${!CONTAINER_IPS[@]}"; do
    [[ "$container" = "$BASE_TEMPLATE_NAME" ]] && continue  # skip template
    if [ ! -d "/var/lib/lxc/${container}" ]; then
        echo "==> WARNING: Container '${container}' does not exist, skipping"
        missing=$((missing + 1))
        continue
    fi

    if lxc-info -n "${container}" 2>/dev/null | grep -q "RUNNING"; then
        echo "==> ${container}: already running"
        skipped=$((skipped + 1))
    else
        echo "==> Starting ${container}..."
        lxc-start -n "${container}" -d
        started=$((started + 1))
        sleep 3
    fi
done

sleep 5

# Wait for containers to be RUNNING
for container in "${!CONTAINER_IPS[@]}"; do
    [[ "$container" = "$BASE_TEMPLATE_NAME" ]] && continue
    if [ -d "/var/lib/lxc/${container}" ]; then
        for i in 1 2 3 4 5; do
            if lxc-info -n "${container}" 2>/dev/null | grep -q "RUNNING"; then
                break
            fi
            sleep 2
        done
    fi
done

# Port forwarding
SETUP_PORT_FORWARDING_SCRIPT="${SCRIPT_DIR}/setup_port_forwarding.sh"
if [ -f "${SETUP_PORT_FORWARDING_SCRIPT}" ]; then
    echo ""
    echo "==> Setting up port forwarding..."
    chmod +x "${SETUP_PORT_FORWARDING_SCRIPT}"
    bash "${SETUP_PORT_FORWARDING_SCRIPT}" || true
fi

echo ""
echo "==> Stage 3 complete!"
echo ""
echo "Running containers:"
for container in "${!CONTAINER_IPS[@]}"; do
    [[ "$container" = "$BASE_TEMPLATE_NAME" ]] && continue
    if [ -d "/var/lib/lxc/${container}" ]; then
        status="$(lxc-info -n "${container}" 2>/dev/null | grep "State:" | awk '{print $2}' || echo "unknown")"
        ip="${CONTAINER_IPS[$container]}"
        echo "  ${container}: ${status} (${ip})"
    fi
done
echo ""
echo "SSH: ssh <container>  (e.g. ssh ecran)"
echo "     or: ssh root@${CONTAINER_IPS[ecran]}"
