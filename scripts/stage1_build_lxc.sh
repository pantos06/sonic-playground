#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# Find project root (works when run from Vagrant sync or local)
if [ -d "/vagrant_sonic/lxc" ]; then
    SCRIPT_DIR="/vagrant_sonic"
elif [ -d "/vagrant/lxc" ]; then
    SCRIPT_DIR="/vagrant"
else
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    if [ ! -d "$SCRIPT_DIR/lxc" ]; then
        SCRIPT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
    fi
fi

echo "==> Using script directory: ${SCRIPT_DIR}"
source "${SCRIPT_DIR}/lib/sonic_common.sh"

#----------------------------------------------------
# Stage 1: Build LXC Containers
#----------------------------------------------------
echo "==> Stage 1: Building LXC containers (Docker/Podman installed, no app deployment)"

apt-get update -y
apt-get install -y \
    lxc lxc-templates uidmap lxcfs \
    ca-certificates curl gnupg lsb-release \
    software-properties-common \
    build-essential cmake g++ git libssl-dev openssl make pkg-config \
    tmux

# Increase inotify limits - required for running multiple LXC containers with systemd+Docker/Podman
# Default (128 instances, 65536 watches) is exhausted with 6+ containers, causing "Too many open files"
echo "==> Increasing inotify limits for multiple LXC containers..."
cat > /etc/sysctl.d/99-lxc-multiple-containers.conf <<'SYSCTL_EOF'
# Allow many LXC containers with systemd + Docker/Podman (each uses inotify)
fs.inotify.max_user_instances = 1024
fs.inotify.max_user_watches = 524288
fs.inotify.max_queued_events = 32768
SYSCTL_EOF
sysctl --system 2>/dev/null || sysctl -p /etc/sysctl.d/99-lxc-multiple-containers.conf 2>/dev/null || true

echo "==> Ensuring LXC service is running..."
systemctl enable lxc || true
systemctl start lxc || true
systemctl enable lxc.service 2>/dev/null || true
systemctl enable lxc-autostart 2>/dev/null || true

# Setup SSH for host
SSH_PUBLIC_KEY="$(ssh_generate_key)"
MAIN_SSH_CONFIG="${SSH_KEY_DIR}/config"
ssh_setup_host_config "${MAIN_SSH_CONFIG}" "${SSH_KEY_PATH}" false

if [ "$(whoami)" = "vagrant" ] && [ -d "/root" ]; then
    echo "==> Setting up SSH key and config for root user..."
    sudo mkdir -p /root/.ssh
    sudo cp "${SSH_KEY_PATH}" /root/.ssh/lxc_containers
    sudo cp "${SSH_PUBLIC_KEY}" /root/.ssh/lxc_containers.pub
    sudo chmod 600 /root/.ssh/lxc_containers
    sudo chmod 644 /root/.ssh/lxc_containers.pub
    ssh_setup_host_config "/root/.ssh/config" "/root/.ssh/lxc_containers" true
fi

# Setup tmux
if [ -d "${SCRIPT_DIR}/custom_tmux" ]; then
    echo "==> Setting up tmux..."
    cp -r "${SCRIPT_DIR}/custom_tmux/.tmux" /home/vagrant 2>/dev/null || true
    ln -sf /home/vagrant/.tmux/.tmux.conf /home/vagrant/.tmux.conf 2>/dev/null || true
    cp /home/vagrant/.tmux/.tmux.conf.local /home/vagrant/.tmux.conf.local 2>/dev/null || true
    cp "${SCRIPT_DIR}/custom_tmux/my_tmux.sh" /tmp/my_tmux.sh 2>/dev/null && \
        sudo cp /tmp/my_tmux.sh /usr/local/bin/my_tmux 2>/dev/null && \
        sudo chmod +x /usr/local/bin/my_tmux 2>/dev/null || true
fi

# Create iotedge (unique - Podman, prepare_iotedge)
create_lxc_container_stage1 "iotedge" "ubuntu" "noble" "amd64" \
    "${SCRIPT_DIR}/lxc/default/enable-container-in-lxc.conf" \
    "${SCRIPT_DIR}/lxc/iotedge/provisioning.sh"

# Create base template once, then clone for identical containers (app, cube, ecran, scvp, sauth)
create_base_template
for c in app cube ecran scvp sauth; do
    clone_template_to_container "$c"
done

# Setup Port Forwarding
SETUP_PORT_FORWARDING_SCRIPT="${SCRIPT_DIR}/setup_port_forwarding.sh"
if [ -f "${SETUP_PORT_FORWARDING_SCRIPT}" ]; then
    echo ""
    echo "==> Setting up port forwarding..."
    chmod +x "${SETUP_PORT_FORWARDING_SCRIPT}"
    bash "${SETUP_PORT_FORWARDING_SCRIPT}" || true
fi

echo ""
echo "==> Stage 1 complete! All containers built and stopped."
echo ""
echo "Next steps:"
echo "  Run Stage 2 to provision application services:"
echo "    sudo /vagrant_sonic/scripts/stage2_provision_container.sh ecran"
echo "    sudo /vagrant_sonic/scripts/stage2_provision_container.sh iotedge"
echo ""
echo "  Run Stage 3 to start all containers:"
echo "    sudo /vagrant_sonic/scripts/stage3_start_all.sh"
echo ""
echo "SSH: ssh <container>  (e.g. ssh ecran)"
