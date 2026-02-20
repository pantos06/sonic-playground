#!/bin/bash
# Shared logic for Sonic LXC infrastructure scripts
# Source this file from stage scripts. Requires SCRIPT_DIR to be set or computed.
#
# Usage from scripts/stage1_build_lxc.sh:
#   SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
#   [[ -d "$SCRIPT_DIR/lxc" ]] || SCRIPT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
#   source "$SCRIPT_DIR/lib/sonic_common.sh"

#----------------------------------------------------
# Configuration
#----------------------------------------------------
# Container IP mapping - single source of truth
declare -A CONTAINER_IPS=(
    ["iotedge"]="10.0.3.100"
    ["app"]="10.0.3.101"
    ["cube"]="10.0.3.102"
    ["ecran"]="10.0.3.103"
    ["scvp"]="10.0.3.104"
    ["sauth"]="10.0.3.105"
    ["base-default"]="10.0.3.199"  # template-only, not used at runtime
)
CONTAINER_GATEWAY="${CONTAINER_GATEWAY:-10.0.3.1}"

# Base template for cloning (avoids re-provisioning 5 identical containers)
BASE_TEMPLATE_NAME="base-default"

# SSH configuration
SSH_KEY_NAME="lxc_containers"
SSH_KEY_DIR="${HOME}/.ssh"
SSH_KEY_PATH="${SSH_KEY_DIR}/${SSH_KEY_NAME}"

#----------------------------------------------------
# Utility Functions
#----------------------------------------------------
find_script_dir() {
    local script_dir=""
    for src in "${BASH_SOURCE[@]}"; do
        [ -n "$src" ] || continue
        local d=""
        d="$(cd "$(dirname "$src")" 2>/dev/null && pwd)" || continue
        while [ -n "$d" ] && [ "$d" != "/" ]; do
            if [ -d "$d/lxc" ]; then
                echo "$d"
                return
            fi
            d="$(dirname "$d")"
        done
    done
    for dir in "$(pwd)" "/vagrant" "/vagrant_scripts/.." "$HOME"; do
        if [ -n "$dir" ] && [ -d "$dir/lxc" ] 2>/dev/null; then
            echo "$(cd "$dir" 2>/dev/null && pwd)"
            return
        fi
    done
    echo "$(pwd)"
}

# Ensure SCRIPT_DIR is set
if [ -z "${SCRIPT_DIR:-}" ]; then
    SCRIPT_DIR="$(find_script_dir)"
fi

#----------------------------------------------------
# SSH Management
#----------------------------------------------------
ssh_generate_key() {
    echo "==> Setting up SSH key for container access..."
    mkdir -p "${SSH_KEY_DIR}"
    chmod 700 "${SSH_KEY_DIR}"

    if [ ! -f "${SSH_KEY_PATH}" ]; then
        echo "==> Generating SSH key pair..."
        ssh-keygen -t rsa -b 4096 -f "${SSH_KEY_PATH}" -N "" -C "lxc-containers-access"
        echo "==> SSH key generated at ${SSH_KEY_PATH}"
    else
        echo "==> SSH key already exists at ${SSH_KEY_PATH}"
    fi

    chmod 600 "${SSH_KEY_PATH}"
    chmod 644 "${SSH_KEY_PATH}.pub" 2>/dev/null || true
    echo "${SSH_KEY_PATH}.pub"
}

ssh_add_config_entry() {
    local config_file="$1"
    local container="$2"
    local container_ip="$3"
    local identity_file="$4"

    cat >> "${config_file}" <<EOF

# LXC container: ${container}
Host ${container}
    HostName ${container_ip}
    User root
    IdentityFile ${identity_file}
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    RequestTTY force

Host ${container_ip}
    User root
    IdentityFile ${identity_file}
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    RequestTTY force
EOF
}

ssh_setup_host_config() {
    local ssh_config_file="$1"
    local identity_file="$2"
    local is_root="${3:-false}"

    echo "==> Adding container entries to SSH config at ${ssh_config_file}..."

    if [ -f "${ssh_config_file}" ]; then
        if [ "$is_root" = "true" ]; then
            sudo cp "${ssh_config_file}" "${ssh_config_file}.bak" 2>/dev/null || true
        else
            cp "${ssh_config_file}" "${ssh_config_file}.bak" 2>/dev/null || true
        fi
    fi

    for container in "${!CONTAINER_IPS[@]}"; do
        [[ "$container" = "$BASE_TEMPLATE_NAME" ]] && continue
        local container_ip="${CONTAINER_IPS[$container]}"
        if [ "$is_root" = "true" ]; then
            sudo sed -i "/^Host ${container}$/,/^$/d" "${ssh_config_file}" 2>/dev/null || true
            sudo sed -i "/^Host ${container_ip}$/,/^$/d" "${ssh_config_file}" 2>/dev/null || true
        else
            sed -i "/^Host ${container}$/,/^$/d" "${ssh_config_file}" 2>/dev/null || true
            sed -i "/^Host ${container_ip}$/,/^$/d" "${ssh_config_file}" 2>/dev/null || true
        fi
    done

    for container in "${!CONTAINER_IPS[@]}"; do
        [[ "$container" = "$BASE_TEMPLATE_NAME" ]] && continue
        local container_ip="${CONTAINER_IPS[$container]}"
        if [ "$is_root" = "true" ]; then
            sudo bash -c "$(declare -f ssh_add_config_entry); ssh_add_config_entry '${ssh_config_file}' '${container}' '${container_ip}' '${identity_file}'"
        else
            ssh_add_config_entry "${ssh_config_file}" "${container}" "${container_ip}" "${identity_file}"
        fi
    done
    # Remove template from iteration above - already skipped by continue in both loops

    if [ "$is_root" = "true" ]; then
        sudo chmod 600 "${ssh_config_file}"
    else
        chmod 600 "${ssh_config_file}"
    fi
    echo "==> SSH config updated at ${ssh_config_file}"
}

ssh_setup_container() {
    local container_name="$1"
    local ssh_public_key="$2"

    echo "==> Deploying SSH key to '${container_name}' container..."

    local key_path=""
    for possible_path in "${ssh_public_key}" "/root/.ssh/lxc_containers.pub" "${HOME}/.ssh/lxc_containers.pub" "${SSH_KEY_DIR}/lxc_containers.pub"; do
        if [ -f "${possible_path}" ]; then
            key_path="${possible_path}"
            break
        fi
    done

    if [ -z "${key_path}" ] || [ ! -f "${key_path}" ]; then
        echo "==> ERROR: SSH public key not found at any of these locations:"
        echo "    ${ssh_public_key}"
        return 1
    fi

    local public_key_content
    public_key_content=$(cat "${key_path}")

    if [ -z "${public_key_content}" ]; then
        echo "==> ERROR: SSH public key file is empty at ${key_path}"
        return 1
    fi

    echo "==> Adding SSH key to container's authorized_keys..."
    lxc-attach -n "${container_name}" -- bash -c "
        mkdir -p /root/.ssh
        chmod 700 /root/.ssh
        if [ ! -f /root/.ssh/authorized_keys ] || ! grep -Fxq '${public_key_content}' /root/.ssh/authorized_keys 2>/dev/null; then
            echo '${public_key_content}' >> /root/.ssh/authorized_keys
        fi
        chmod 600 /root/.ssh/authorized_keys
        chown root:root /root/.ssh/authorized_keys
    " || { echo "==> ERROR: Failed to deploy SSH key to container"; return 1; }

    lxc-attach -n "${container_name}" -- systemctl restart ssh 2>/dev/null || \
    lxc-attach -n "${container_name}" -- systemctl restart sshd 2>/dev/null || \
    lxc-attach -n "${container_name}" -- service ssh restart 2>/dev/null || true
}

#----------------------------------------------------
# Container Config Functions
#----------------------------------------------------
update_lxc_config() {
    local config_file="$1"
    local config_source="$2"

    if [ ! -f "$config_source" ]; then
        echo "==> No configuration file found at ${config_source}, skipping."
        return 1
    fi

    if ! grep -q "lxc.include = /usr/share/lxc/config/nesting.conf" "$config_file" 2>/dev/null; then
        echo "" >> "$config_file"
        cat "$config_source" >> "$config_file"
        return 0
    fi

    while IFS= read -r conf_line; do
        [[ -z "$conf_line" || "$conf_line" =~ ^[[:space:]]*# ]] && continue
        [[ ! "$conf_line" =~ = ]] && continue
        local key="${conf_line%%=*}"
        local value="${conf_line#*=}"
        key="${key%"${key##*[![:space:]]}"}"
        key="${key#"${key%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value#"${value%%[![:space:]]*}"}"
        [[ -z "$key" ]] && continue
        local key_escaped
        key_escaped=$(printf '%s\n' "$key" | sed 's/[[\.*^$()+?{|]/\\&/g')
        if grep -qE "^[[:space:]]*${key_escaped}[[:space:]]*=" "$config_file" 2>/dev/null; then
            local current_line
            current_line=$(grep -E "^[[:space:]]*${key_escaped}[[:space:]]*=" "$config_file" | head -n1)
            local current_val="${current_line#*=}"
            current_val="${current_val%"${current_val##*[![:space:]]}"}"
            current_val="${current_val#"${current_val%%[![:space:]]*}"}"
            if [[ "$current_val" != "$value" ]]; then
                if [[ -z "$value" ]]; then
                    sed -i "0,/^[[:space:]]*${key_escaped}[[:space:]]*=/s|^[[:space:]]*${key_escaped}[[:space:]]*=.*|${key} = |" "$config_file"
                else
                    sed -i "0,/^[[:space:]]*${key_escaped}[[:space:]]*=/s|^[[:space:]]*${key_escaped}[[:space:]]*=.*|${key} = ${value}|" "$config_file"
                fi
            fi
        else
            echo "${key} = ${value}" >> "$config_file"
        fi
    done < "$config_source"
}

setup_container_network() {
    local container_name="$1"
    local config_file="$2"
    local container_ip="${CONTAINER_IPS[$container_name]}"

    [[ -z "$container_ip" ]] && return 0

    echo "==> Configuring static IP ${container_ip} for ${container_name}..."

    if ! grep -q "lxc.net.0.ipv4.address" "$config_file" 2>/dev/null; then
        cat >> "$config_file" <<EOF

# Static IP configuration for ${container_name}
lxc.net.0.ipv4.address = ${container_ip}/24
lxc.net.0.ipv4.gateway = ${CONTAINER_GATEWAY}
EOF
    fi

    export CONTAINER_IP="${container_ip}"
    export CONTAINER_GATEWAY="${CONTAINER_GATEWAY}"
}

setup_container_autostart_value() {
    local container_name="$1"
    local config_file="$2"
    local value="${3:-0}"

    echo "==> Setting lxc.start.auto = ${value} for ${container_name}..."
    if grep -q "lxc.start.auto" "$config_file" 2>/dev/null; then
        sed -i "s/^lxc.start.auto.*/lxc.start.auto = ${value}/" "$config_file" 2>/dev/null || true
    else
        echo "" >> "$config_file"
        echo "lxc.start.auto = ${value}" >> "$config_file"
    fi
}

#----------------------------------------------------
# Template-based cloning (accelerates creation of identical containers)
#----------------------------------------------------
# Create base template once - used to clone app, cube, ecran, scvp, sauth
create_base_template() {
    if [ -d "/var/lib/lxc/${BASE_TEMPLATE_NAME}" ]; then
        echo "==> Base template '${BASE_TEMPLATE_NAME}' already exists."
        return 0
    fi

    echo ""
    echo "==> Creating base template '${BASE_TEMPLATE_NAME}' (Docker + SSH + network)..."
    create_lxc_container_stage1 "${BASE_TEMPLATE_NAME}" "ubuntu" "noble" "amd64" \
        "${SCRIPT_DIR}/lxc/default/enable-container-in-lxc.conf" \
        "${SCRIPT_DIR}/lxc/default/provisioning.sh"
    echo "==> Base template ready for cloning."
}

# Clone template to a new container, update IP/hostname, deploy SSH
clone_template_to_container() {
    local CONTAINER_NAME="$1"
    local CONTAINER_IP="${CONTAINER_IPS[$CONTAINER_NAME]}"

    if [ ! -d "/var/lib/lxc/${BASE_TEMPLATE_NAME}" ]; then
        echo "==> ERROR: Base template not found. Run create_base_template first."
        exit 1
    fi

    if [ -d "/var/lib/lxc/${CONTAINER_NAME}" ]; then
        echo "==> Container '${CONTAINER_NAME}' already exists, skipping clone."
        return 0
    fi

    echo ""
    echo "=========================================="
    echo "Cloning template -> ${CONTAINER_NAME}"
    echo "=========================================="

    # Clone (lxc-copy for LXC 2.x, "lxc copy" for LXC 3.x+)
    if command -v lxc-copy >/dev/null 2>&1; then
        lxc-copy -n "${BASE_TEMPLATE_NAME}" -N "${CONTAINER_NAME}" 2>/dev/null || {
            echo "==> lxc-copy failed, trying 'lxc copy'..."
            lxc copy "${BASE_TEMPLATE_NAME}" "${CONTAINER_NAME}" || exit 1
        }
    elif command -v lxc >/dev/null 2>&1; then
        lxc copy "${BASE_TEMPLATE_NAME}" "${CONTAINER_NAME}" || exit 1
    else
        echo "==> ERROR: lxc-copy or 'lxc copy' required for cloning."
        exit 1
    fi

    local CONFIG_FILE="/var/lib/lxc/${CONTAINER_NAME}/config"
    setup_container_network "${CONTAINER_NAME}" "$CONFIG_FILE"
    setup_container_autostart_value "${CONTAINER_NAME}" "$CONFIG_FILE" "0"

    echo "==> Starting ${CONTAINER_NAME} to update network/hostname..."
    lxc-start -n "${CONTAINER_NAME}" -d
    sleep 8

    # Update netplan and hostname inside clone
    lxc-attach -n "${CONTAINER_NAME}" -- bash -c "
        INTERFACE=\$(ip route | grep default | awk '{print \$5}' | head -n1)
        INTERFACE=\${INTERFACE:-eth0}
        rm -f /etc/netplan/01-base-default-static.yaml
        cat > /etc/netplan/01-${CONTAINER_NAME}-static.yaml <<EOF
network:
  version: 2
  renderer: networkd
  ethernets:
    \${INTERFACE}:
      addresses:
        - ${CONTAINER_IP}/24
      routes:
        - to: default
          via: ${CONTAINER_GATEWAY}
      nameservers:
        addresses:
          - 8.8.8.8
          - 8.8.4.4
EOF
        chmod 600 /etc/netplan/01-${CONTAINER_NAME}-static.yaml
        echo '${CONTAINER_NAME}' > /etc/hostname
        hostnamectl set-hostname '${CONTAINER_NAME}' 2>/dev/null || true
        netplan apply 2>/dev/null || true
    "

    local container_ssh_key=""
    if [ -f "/root/.ssh/lxc_containers.pub" ]; then
        container_ssh_key="/root/.ssh/lxc_containers.pub"
    elif [ -f "${SSH_PUBLIC_KEY}" ]; then
        container_ssh_key="${SSH_PUBLIC_KEY}"
    else
        container_ssh_key="${SSH_KEY_DIR}/${SSH_KEY_NAME}.pub"
    fi
    ssh_setup_container "${CONTAINER_NAME}" "${container_ssh_key}"

    echo "==> Stopping ${CONTAINER_NAME}..."
    lxc-stop -n "${CONTAINER_NAME}" 2>/dev/null || true
    echo "==> Clone '${CONTAINER_NAME}' ready."
}

#----------------------------------------------------
# Stage 2 Application Deployment
#----------------------------------------------------
setup_ecran_services() {
    local container_name="$1"
    local services_source="${SCRIPT_DIR}/lxc/ecran/services"
    local services_target="/root/services"

    if [ ! -d "${services_source}" ]; then
        echo "==> WARNING: Services folder not found at ${services_source}"
        return 1
    fi

    echo "==> Setting up services for ecran container..."
    lxc-attach -n "${container_name}" -- mkdir -p "${services_target}"
    (cd "${services_source}" && tar -czf - .) | \
        lxc-attach -n "${container_name}" -- bash -c "cd ${services_target} && tar -xzf -"
    lxc-attach -n "${container_name}" -- chown -R root:root "${services_target}"
    lxc-attach -n "${container_name}" -- chmod -R 755 "${services_target}"

    lxc-attach -n "${container_name}" -- bash -c "cat > /etc/systemd/system/ecran-services.service <<EOFSERVICE
[Unit]
Description=Ecran Docker Compose Services
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=${services_target}
ExecStart=/bin/bash -c 'if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then docker compose up -d; elif command -v docker-compose >/dev/null 2>&1; then docker-compose up -d; else echo \"ERROR: docker compose not found\"; exit 1; fi'
ExecStop=/bin/bash -c 'if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then docker compose down; elif command -v docker-compose >/dev/null 2>&1; then docker-compose down; fi'
TimeoutStartSec=300
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOFSERVICE
"

    lxc-attach -n "${container_name}" -- systemctl daemon-reload
    lxc-attach -n "${container_name}" -- systemctl enable ecran-services.service || true
    lxc-attach -n "${container_name}" -- systemctl start ecran-services.service || true
    echo "==> Ecran services setup complete"
}

setup_podman_http_api() {
    local container_name="$1"
    local container_ip="${2:-${CONTAINER_IPS[$container_name]}}"

    local api_script="${SCRIPT_DIR}/lxc/iotedge/setup-podman-http-api.sh"
    if [ ! -f "${api_script}" ]; then
        echo "==> WARNING: setup-podman-http-api.sh not found at ${api_script}"
        return 1
    fi

    echo "==> Running setup-podman-http-api.sh on ${container_name}..."
    lxc-attach -n "${container_name}" -- mkdir -p /tmp/iotedge-setup
    lxc-attach -n "${container_name}" -- bash -c "cat > /tmp/iotedge-setup/setup-podman-http-api.sh" < "${api_script}"
    lxc-attach -n "${container_name}" -- chmod +x /tmp/iotedge-setup/setup-podman-http-api.sh

    local env_vars=""
    if [ -n "${container_ip}" ]; then
        env_vars="LXC1_IP=${container_ip} BIND_ADDR=${container_ip}"
    fi

    lxc-attach -n "${container_name}" -- env ${env_vars} bash /tmp/iotedge-setup/setup-podman-http-api.sh || {
        echo "==> NOTE: setup-podman-http-api.sh completed (service may need a moment)"
    }
}

#----------------------------------------------------
# Container Creation (Stage 1 variant)
#----------------------------------------------------
create_lxc_container_stage1() {
    local CONTAINER_NAME="$1"
    local CONTAINER_IMAGE="$2"
    local CONTAINER_RELEASE="$3"
    local CONTAINER_ARCH="$4"
    local LXC_CONFIG_SOURCE="${5:-${SCRIPT_DIR}/lxc/default/enable-container-in-lxc.conf}"
    local CONTAINER_PROVISION_SCRIPT="${6:-${SCRIPT_DIR}/lxc/${CONTAINER_NAME}/provisioning.sh}"

    # Default to lxc/default/provisioning.sh if container-specific doesn't exist
    if [ ! -f "$CONTAINER_PROVISION_SCRIPT" ]; then
        CONTAINER_PROVISION_SCRIPT="${SCRIPT_DIR}/lxc/default/provisioning.sh"
    fi

    local CONFIG_FILE="/var/lib/lxc/${CONTAINER_NAME}/config"

    echo ""
    echo "=========================================="
    echo "Processing container: ${CONTAINER_NAME}"
    echo "=========================================="

    if [ ! -d "/var/lib/lxc/${CONTAINER_NAME}" ]; then
        echo "==> Creating LXC container '${CONTAINER_NAME}'..."
        lxc-create -n "${CONTAINER_NAME}" -t download -- -d "$CONTAINER_IMAGE" -r "$CONTAINER_RELEASE" -a "$CONTAINER_ARCH" || {
            if [ -d "/var/lib/lxc/${CONTAINER_NAME}" ]; then
                echo "==> Container '${CONTAINER_NAME}' was created."
            else
                echo "==> ERROR: Failed to create container '${CONTAINER_NAME}'"
                exit 1
            fi
        }
    else
        echo "==> LXC container '${CONTAINER_NAME}' already exists."
    fi

    update_lxc_config "$CONFIG_FILE" "$LXC_CONFIG_SOURCE"
    setup_container_network "${CONTAINER_NAME}" "$CONFIG_FILE"
    setup_container_autostart_value "${CONTAINER_NAME}" "$CONFIG_FILE" "0"

    echo "==> Starting LXC container '${CONTAINER_NAME}'..."
    if lxc-info -n "${CONTAINER_NAME}" 2>/dev/null | grep -q "RUNNING"; then
        echo "==> Container '${CONTAINER_NAME}' is already running."
    else
        lxc-start -n "${CONTAINER_NAME}" -d
        sleep 10
    fi

    if [ -f "$CONTAINER_PROVISION_SCRIPT" ]; then
        echo "==> Provisioning packages inside '${CONTAINER_NAME}'..."
        if [ -n "${CONTAINER_IP:-}" ]; then
            lxc-attach -n "${CONTAINER_NAME}" -- env CONTAINER_IP="${CONTAINER_IP}" CONTAINER_GATEWAY="${CONTAINER_GATEWAY}" CONTAINER_NAME="${CONTAINER_NAME}" bash < "$CONTAINER_PROVISION_SCRIPT"
        else
            lxc-attach -n "${CONTAINER_NAME}" -- env CONTAINER_NAME="${CONTAINER_NAME}" bash < "$CONTAINER_PROVISION_SCRIPT"
        fi
    fi

    if [ "${CONTAINER_NAME}" = "iotedge" ]; then
        local prepare_script="${SCRIPT_DIR}/lxc/iotedge/prepare_iotedge.sh"
        if [ -f "${prepare_script}" ]; then
            echo "==> Running prepare_iotedge.sh..."
            lxc-attach -n "${CONTAINER_NAME}" -- mkdir -p /tmp/iotedge-setup
            lxc-attach -n "${CONTAINER_NAME}" -- bash -c "cat > /tmp/iotedge-setup/prepare_iotedge.sh" < "${prepare_script}"
            lxc-attach -n "${CONTAINER_NAME}" -- chmod +x /tmp/iotedge-setup/prepare_iotedge.sh
            lxc-attach -n "${CONTAINER_NAME}" -- bash /tmp/iotedge-setup/prepare_iotedge.sh || true
        fi
    fi

    local container_ssh_key=""
    if [ -f "/root/.ssh/lxc_containers.pub" ]; then
        container_ssh_key="/root/.ssh/lxc_containers.pub"
    elif [ -f "${SSH_PUBLIC_KEY}" ]; then
        container_ssh_key="${SSH_PUBLIC_KEY}"
    elif [ -f "${SSH_KEY_DIR}/${SSH_KEY_NAME}.pub" ]; then
        container_ssh_key="${SSH_KEY_DIR}/${SSH_KEY_NAME}.pub"
    else
        container_ssh_key="${SSH_KEY_DIR}/${SSH_KEY_NAME}.pub"
    fi

    ssh_setup_container "${CONTAINER_NAME}" "${container_ssh_key}"

    echo "==> Stopping container '${CONTAINER_NAME}'..."
    lxc-stop -n "${CONTAINER_NAME}" 2>/dev/null || true

    echo "==> Container '${CONTAINER_NAME}' Stage 1 complete!"
}
