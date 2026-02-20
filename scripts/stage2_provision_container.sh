#!/bin/bash
set -euo pipefail

# Stage 2: Provision a single container with application deployment
# Usage: ./stage2_provision_container.sh <container_name>
# Example: ./stage2_provision_container.sh ecran

CONTAINER_NAME="${1:-}"

VALID_CONTAINERS=("iotedge" "app" "cube" "ecran" "scvp" "sauth")

usage() {
    echo "Usage: $0 <container_name>"
    echo "Valid containers: ${VALID_CONTAINERS[*]}"
    exit 1
}

if [ -z "$CONTAINER_NAME" ]; then
    echo "ERROR: Container name required"
    usage
fi

valid=0
for c in "${VALID_CONTAINERS[@]}"; do
    if [ "$c" = "$CONTAINER_NAME" ]; then
        valid=1
        break
    fi
done

if [ "$valid" -ne 1 ]; then
    echo "ERROR: Invalid container name: $CONTAINER_NAME"
    usage
fi

# Find project root
if [ -d "/vagrant_sonic/lxc" ]; then
    SCRIPT_DIR="/vagrant_sonic"
elif [ -d "/vagrant_sonic/lxc" ]; then
    SCRIPT_DIR="/vagrant_sonic"
elif [ -d "/vagrant_scripts" ] && [ -d "$(cd /vagrant_scripts/.. 2>/dev/null && pwd)/lxc" ]; then
    SCRIPT_DIR="$(cd /vagrant_scripts/.. && pwd)"
elif [ -d "/vagrant/lxc" ]; then
    SCRIPT_DIR="/vagrant"
else
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    [ -d "$SCRIPT_DIR/lxc" ] || SCRIPT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
fi

if [ ! -d "$SCRIPT_DIR/lxc" ]; then
    echo "ERROR: Could not find project root (lxc/ not found)"
    exit 1
fi

# Check container exists
if [ ! -d "/var/lib/lxc/${CONTAINER_NAME}" ]; then
    echo "ERROR: Container '${CONTAINER_NAME}' does not exist. Run Stage 1 first (vagrant up)."
    exit 1
fi

source "${SCRIPT_DIR}/lib/sonic_common.sh"

echo ""
echo "==> Stage 2: Provisioning application services for ${CONTAINER_NAME}"
echo ""

# Start container
if ! lxc-info -n "${CONTAINER_NAME}" 2>/dev/null | grep -q "RUNNING"; then
    echo "==> Starting container ${CONTAINER_NAME}..."
    lxc-start -n "${CONTAINER_NAME}" -d
    sleep 10
fi

# Container-specific application deployment
case "${CONTAINER_NAME}" in
    ecran)
        setup_ecran_services "${CONTAINER_NAME}"
        ;;
    iotedge)
        setup_podman_http_api "${CONTAINER_NAME}" "${CONTAINER_IPS[$CONTAINER_NAME]}"
        ;;
    app|cube|scvp|sauth)
        echo "==> No application deployment for ${CONTAINER_NAME} (optional services)"
        ;;
    *)
        echo "==> Unknown container type: ${CONTAINER_NAME}"
        ;;
esac

echo ""
echo "==> Stage 2 complete for ${CONTAINER_NAME}"
echo "    Container is running. Use Stage 3 to start all containers together."
