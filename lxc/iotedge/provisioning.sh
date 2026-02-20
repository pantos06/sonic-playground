#!/bin/bash
# Script to provision packages and services inside the iotedge LXC container
# This script is executed inside the container using lxc-attach
# Installs Podman as an alternative container runtime

set -e
export DEBIAN_FRONTEND=noninteractive

CONTAINER_NAME="${1:-iotedge}"

log() { echo "[${CONTAINER_NAME}] $*"; }

#----------------------------------------------------
# Utility Functions
#----------------------------------------------------
update_ssh_config() {
    local key="$1"
    local value="$2"
    local ssh_config="${3:-/etc/ssh/sshd_config}"
    
    if [ ! -f "$ssh_config" ]; then
        return 1
    fi
    
    if ! grep -q "^${key}" "$ssh_config" 2>/dev/null; then
        echo "${key} ${value}" >> "$ssh_config"
    else
        sed -i "s/^#*${key}.*/${key} ${value}/" "$ssh_config" 2>/dev/null || true
    fi
}

manage_service() {
    local service_name="$1"
    local action="${2:-restart}"
    
    if command -v systemctl >/dev/null 2>&1; then
        case "$action" in
            start|restart)
                systemctl "$action" "$service_name" 2>/dev/null || \
                systemctl "$action" "${service_name}d" 2>/dev/null || true
                ;;
            enable)
                systemctl enable "$service_name" 2>/dev/null || \
                systemctl enable "${service_name}d" 2>/dev/null || true
                ;;
        esac
    else
        case "$action" in
            start|restart)
                service "$service_name" "$action" 2>/dev/null || \
                service "${service_name}d" "$action" 2>/dev/null || true
                ;;
            enable)
                update-rc.d "$service_name" enable 2>/dev/null || \
                update-rc.d "${service_name}d" enable 2>/dev/null || true
                ;;
        esac
    fi
}

setup_shell_environment() {
    log "Configuring root shell environment and PTY support..."
    
    # Ensure /dev/pts is mounted (required for PTY allocation)
    if ! mountpoint -q /dev/pts 2>/dev/null; then
        log "Mounting /dev/pts for PTY support..."
        mount -t devpts devpts /dev/pts 2>/dev/null || true
        if ! grep -q "devpts" /etc/fstab 2>/dev/null; then
            echo "devpts /dev/pts devpts defaults 0 0" >> /etc/fstab
        fi
    fi
    
    # Create minimal .bashrc if needed
    if [ ! -f /root/.bashrc ] || ! grep -q "case" /root/.bashrc 2>/dev/null; then
        cat > /root/.bashrc <<'BASHRC_EOF'
# ~/.bashrc: executed by bash(1) for non-login shells.
case $- in
    *i*) ;;
      *) return;;
esac

PS1='${debian_chroot:+($debian_chroot)}\u@\h:\w\$ '
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

if [ -x /usr/bin/dircolors ]; then
    test -r ~/.dircolors && eval "$(dircolors -b ~/.dircolors)" || eval "$(dircolors -b)"
    alias ls='ls --color=auto'
    alias grep='grep --color=auto'
    alias fgrep='fgrep --color=auto'
    alias egrep='egrep --color=auto'
fi
BASHRC_EOF
        chmod 644 /root/.bashrc
    fi
    
    # Create minimal .profile if needed
    if [ ! -f /root/.profile ]; then
        cat > /root/.profile <<'PROFILE_EOF'
# ~/.profile: executed by the command interpreter for login shells.
if [ -d "$HOME/bin" ]; then
    PATH="$HOME/bin:$PATH"
fi
if [ -d "$HOME/.local/bin" ]; then
    PATH="$HOME/.local/bin:$PATH"
fi
PROFILE_EOF
        chmod 644 /root/.profile
    fi
    
    # Ensure root uses bash
    if ! grep -q "^root:" /etc/passwd 2>/dev/null || ! grep "^root:" /etc/passwd | grep -q "/bin/bash"; then
        usermod -s /bin/bash root 2>/dev/null || true
    fi
    
    log "Root shell environment configured. PTY allocation should now work for SSH sessions."
}

#----------------------------------------------------
# Main Provisioning
#----------------------------------------------------
log "Updating apt package lists..."
apt-get update -y

#----------------------------------------------------
# Network Configuration - Static IP
#----------------------------------------------------
# Use CONTAINER_IP from environment if set, otherwise use IOTEDGE_IP defaults
CONTAINER_IP="${CONTAINER_IP:-${IOTEDGE_IP:-10.0.3.100}}"
CONTAINER_GATEWAY="${CONTAINER_GATEWAY:-${IOTEDGE_GATEWAY:-10.0.3.1}}"
CONTAINER_NETMASK="${CONTAINER_NETMASK:-${IOTEDGE_NETMASK:-24}}"
CONTAINER_DNS="${CONTAINER_DNS:-${IOTEDGE_DNS:-8.8.8.8 8.8.4.4}}"

if [ -n "${CONTAINER_IP}" ]; then
    log "Configuring static IP: ${CONTAINER_IP}/${CONTAINER_NETMASK}"
    
    INTERFACE=$(ip route | grep default | awk '{print $5}' | head -n1)
    INTERFACE="${INTERFACE:-eth0}"
    log "Using network interface: ${INTERFACE}"
    
    if [ -d /etc/netplan ]; then
        log "Configuring network using Netplan..."
        cat > /etc/netplan/01-iotedge-static.yaml <<EOF
network:
  version: 2
  renderer: networkd
  ethernets:
    ${INTERFACE}:
      addresses:
        - ${CONTAINER_IP}/${CONTAINER_NETMASK}
      routes:
        - to: default
          via: ${CONTAINER_GATEWAY}
      nameservers:
        addresses:
          - 8.8.8.8
          - 8.8.4.4
EOF
        chmod 600 /etc/netplan/01-iotedge-static.yaml
        netplan apply || true
        log "Netplan configuration applied."
    else
        log "Configuring network using /etc/network/interfaces..."
        cat >> /etc/network/interfaces <<EOF

# Static IP configuration for iotedge container
auto ${INTERFACE}
iface ${INTERFACE} inet static
    address ${CONTAINER_IP}
    netmask 255.255.255.0
    gateway ${CONTAINER_GATEWAY}
    dns-nameservers ${CONTAINER_DNS}
EOF
        ifdown ${INTERFACE} 2>/dev/null || true
        ifup ${INTERFACE} 2>/dev/null || true
    fi
    
    log "Static IP configuration complete."
else
    log "No static IP configured (CONTAINER_IP not set), using DHCP."
fi

#----------------------------------------------------
# Install Podman
#----------------------------------------------------
if ! command -v podman >/dev/null 2>&1; then
    log "Installing Podman..."
    apt-get install -y podman
else
    log "Podman is already installed, skipping installation."
fi

# Install additional Podman dependencies if needed
apt-get install -y \
    slirp4netns \
    fuse-overlayfs \
    crun || true

log "Verifying Podman installation..."
podman --version || true

# Fix XDG_RUNTIME_DIR issue for Podman in containers
export XDG_RUNTIME_DIR=""
unset XDG_RUNTIME_DIR || true

# Optional Podman test (non-blocking)
log "Testing Podman with hello-world container (optional, may fail if network/DNS not ready)..."
sleep 2
if timeout 3 getent hosts docker.io >/dev/null 2>&1 || timeout 3 nslookup docker.io >/dev/null 2>&1; then
    if timeout 15 podman run --rm docker.io/library/hello-world >/dev/null 2>&1; then
        log "Podman hello-world test successful"
    else
        log "Podman hello-world test failed (network/DNS may not be ready - this is OK during provisioning)"
    fi
else
    log "DNS resolution not available yet - skipping Podman hello-world test (this is OK during provisioning)"
fi

#----------------------------------------------------
# Install and Configure SSH Server
#----------------------------------------------------
if ! command -v sshd >/dev/null 2>&1; then
    log "Installing SSH server..."
    apt-get install -y openssh-server
fi

log "Configuring SSH service..."
if [ ! -f /etc/ssh/ssh_host_rsa_key ]; then
    ssh-keygen -A
fi

SSH_CONFIG="/etc/ssh/sshd_config"
if [ -f "$SSH_CONFIG" ]; then
    cp "$SSH_CONFIG" "${SSH_CONFIG}.bak" 2>/dev/null || true
    
    update_ssh_config "PermitRootLogin" "prohibit-password" "$SSH_CONFIG"
    update_ssh_config "PubkeyAuthentication" "yes" "$SSH_CONFIG"
    update_ssh_config "AuthorizedKeysFile" ".ssh/authorized_keys" "$SSH_CONFIG"
    update_ssh_config "UsePAM" "yes" "$SSH_CONFIG"
    update_ssh_config "UsePrivilegeSeparation" "sandbox" "$SSH_CONFIG"
    update_ssh_config "PermitTTY" "yes" "$SSH_CONFIG"
    update_ssh_config "PermitUserEnvironment" "no" "$SSH_CONFIG"
    
    log "SSH configuration updated for key-based root login."
fi

manage_service "ssh" "enable"
manage_service "ssh" "restart"
log "SSH server configured and started."

# Setup shell environment (includes PTY support)
setup_shell_environment

#----------------------------------------------------
# Create vendor_iot group and user
#----------------------------------------------------
if ! getent group vendor_iot >/dev/null 2>&1; then
    log "Creating group vendor_iot..."
    groupadd -g 5393 vendor_iot
else
    log "Group vendor_iot already exists."
fi

if ! id vendor_iot >/dev/null 2>&1; then
    log "Creating user vendor_iot..."
    useradd -m -g vendor_iot vendor_iot
else
    log "User vendor_iot already exists."
fi

log "Container provisioning complete!"
