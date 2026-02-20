#!/usr/bin/env bash
# Script to prepare an LXC container for IoT Edge deployment
# Sets up group permissions, directories, and systemd socket configurations
# for secure multi-user access to iotedge and podman resources
#
# Usage: sudo ./prepare_iotedge.sh
# Requirements: Must be run as root

set -euo pipefail

# Group and user configuration
# The vendor_iot group will own all iotedge-related directories and sockets
GROUP="vendor_iot"
USER_NAME="vendor_iot"

# Persistent directories that need group ownership and permissions
# These directories persist across reboots and store iotedge configuration/data
PERSIST_DIRS=(
  "/data"
  "/System"
  "/system/iotedge"
  "/data/dcs"                          
  "/system/iotedge/etc"                # IoT Edge configuration directory
  "/var/lib/autoedge"                  # Auto Edge library directory
  "/var/lib/autoedge/deployment"       # Auto Edge deployment directory
)

# Runtime directories created at boot via systemd-tmpfiles
# These are in /run (tmpfs) and recreated on each boot with correct permissions
RUNTIME_DIRS=(
  "/run/iotedge"                       # IoT Edge runtime directory
  "/run/podman"                        # Podman runtime directory
)

# systemd-tmpfiles configuration file
# Defines how runtime directories are created at boot
TMPFILES_CONF="/etc/tmpfiles.d/iotedge.conf"

# Podman socket configuration
# Override podman.socket to use vendor_iot group for socket access
PODMAN_SOCKET_UNIT="podman.socket"
PODMAN_SOCKET_DROPIN_DIR="/etc/systemd/system/${PODMAN_SOCKET_UNIT}.d"
PODMAN_SOCKET_DROPIN_FILE="${PODMAN_SOCKET_DROPIN_DIR}/override.conf"

# Platformd socket unit configuration
# Creates a systemd socket unit for platformd IPC communication
PLATFORMD_SOCKET_UNIT="/etc/systemd/system/platformd.socket"
# Set ENABLE_PLATFORMD_SOCKET=0 to skip platformd socket creation
ENABLE_PLATFORMD_SOCKET="${ENABLE_PLATFORMD_SOCKET:-1}"

#----------------------------------------------------
# Utility Functions
#----------------------------------------------------

# Check if script is running as root
# Most operations require root privileges for creating users/groups and systemd units
need_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Please run as root (sudo)." >&2
    exit 1
  fi
}

# Check if a command exists in PATH
have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# Check if systemd is available and running
# Required for systemd-tmpfiles and socket unit management
have_systemd() {
  have_cmd systemctl && [[ -d /run/systemd/system ]]
}

#----------------------------------------------------
# User and Group Management
#----------------------------------------------------

# Create the vendor_iot group if it doesn't exist
# This group will own all iotedge-related resources
ensure_group() {
  if getent group "${GROUP}" >/dev/null; then
    echo "Group '${GROUP}' already exists."
  else
    echo "Creating group '${GROUP}'..."
    groupadd "${GROUP}"
  fi
}

# Add the vendor_iot user to the vendor_iot group
# Allows the user to access iotedge resources without sudo
ensure_user_in_group() {
  if id "${USER_NAME}" >/dev/null 2>&1; then
    if id -nG "${USER_NAME}" | tr ' ' '\n' | grep -qx "${GROUP}"; then
      echo "User '${USER_NAME}' is already in group '${GROUP}'."
    else
      echo "Adding user '${USER_NAME}' to group '${GROUP}'..."
      usermod -aG "${GROUP}" "${USER_NAME}"
      echo "NOTE: '${USER_NAME}' needs a new login session for group membership to take effect."
    fi
  else
    echo "WARN: user '${USER_NAME}' does not exist (skipping usermod)."
  fi
}

#----------------------------------------------------
# Directory Management
#----------------------------------------------------

# Create persistent directories if they don't exist
# These directories store iotedge configuration and data
ensure_dirs_exist() {
  for d in "${PERSIST_DIRS[@]}"; do
    if [[ -d "$d" ]]; then
      echo "Found directory: $d"
    else
      echo "Creating directory: $d"
      mkdir -p "$d"
    fi
  done
}

# Apply group ownership and permissions to persistent directories
# Permissions structure:
#   - Directories: 2770 (rwxrws---) - setgid bit ensures new files inherit group
#   - Regular files: 0660 (rw-rw----) - readable/writable by owner and group
#   - Executable files: 0770 (rwxrwx---) - preserves execute bit for scripts
apply_group_permissions() {
  echo "Applying group ownership + permissions to persistent trees..."

  # Set group ownership recursively on all persistent directories
  chgrp -R "${GROUP}" "${PERSIST_DIRS[@]}" || true

  # Directories: rwxrws--- (setgid bit ensures new files inherit the group)
  find "${PERSIST_DIRS[@]}" -type d -exec chmod 2770 {} \;

  # Files: rw-rw---- (readable/writable by owner and group only)
  find "${PERSIST_DIRS[@]}" -type f -exec chmod 0660 {} \;

  # Preserve executability: any file that already has any execute bit becomes rwxrwx---
  # This ensures scripts remain executable while maintaining group access
  find "${PERSIST_DIRS[@]}" -type f -perm /111 -exec chmod 0770 {} \;
}

#----------------------------------------------------
# systemd-tmpfiles Configuration
#----------------------------------------------------

# Create systemd-tmpfiles rules for runtime directories
# These directories are in /run (tmpfs) and recreated at each boot with correct permissions
# Format: Type Path Mode User Group Age Argument
write_tmpfiles_rules() {
  echo "Writing tmpfiles rules to ${TMPFILES_CONF} ..."
  cat > "${TMPFILES_CONF}" <<EOF
# iotedge runtime directories (created at boot)
# /run is tmpfs; these ensure correct perms each boot.
# Type Path           Mode  User  Group    Age Argument
d /run/iotedge        2770  root  ${GROUP}  -   -
d /run/podman         2770  root  ${GROUP}  -   -
EOF

  if have_systemd; then
    echo "Applying tmpfiles rules now..."
    systemd-tmpfiles --create "${TMPFILES_CONF}"
  else
    echo "WARN: systemd not detected/running; tmpfiles rules written but not applied."
    # Fallback: manually create directories with correct permissions
    mkdir -p /run/iotedge /run/podman
    chown root:"${GROUP}" /run/iotedge /run/podman || true
    chmod 2770 /run/iotedge /run/podman || true
  fi
}

#----------------------------------------------------
# Podman Socket Configuration
#----------------------------------------------------

# Configure podman.socket to use vendor_iot group for socket access
# This allows users in the vendor_iot group to access podman without sudo
# Uses systemd drop-in file to override default socket configuration
configure_podman_socket() {
  if ! have_systemd; then
    echo "WARN: systemd not running; skipping podman.socket override."
    return 0
  fi

  # Check if podman.socket unit exists
  if systemctl list-unit-files | awk '{print $1}' | grep -qx "${PODMAN_SOCKET_UNIT}"; then
    echo "Configuring ${PODMAN_SOCKET_UNIT} to use group '${GROUP}' and mode 0660..."

    # Create drop-in directory for systemd unit overrides
    mkdir -p "${PODMAN_SOCKET_DROPIN_DIR}"
    # Create override file to set socket group and permissions
    cat > "${PODMAN_SOCKET_DROPIN_FILE}" <<EOF
[Socket]
SocketGroup=${GROUP}
SocketMode=0660
EOF

    # Reload systemd to pick up the new drop-in configuration
    systemctl daemon-reload

    # Restart and enable the socket unit
    # Note: Won't fail if socket isn't available in container environment
    systemctl restart "${PODMAN_SOCKET_UNIT}" || true
    systemctl enable "${PODMAN_SOCKET_UNIT}" >/dev/null 2>&1 || true

    # Verify socket was created with correct permissions
    if [[ -S /run/podman/podman.sock ]]; then
      echo "Podman socket status:"
      ls -l /run/podman/podman.sock || true
    else
      echo "NOTE: /run/podman/podman.sock not present yet (podman may not be running)."
    fi
  else
    echo "NOTE: ${PODMAN_SOCKET_UNIT} not found; skipping podman socket override."
  fi
}

#----------------------------------------------------
# Platformd Socket Unit Configuration
#----------------------------------------------------

# Create a systemd socket unit for platformd IPC communication
# This socket allows platformd to communicate with other services via Unix domain socket
# Set ENABLE_PLATFORMD_SOCKET=0 to skip this configuration
configure_platformd_socket_unit() {
  if [[ "${ENABLE_PLATFORMD_SOCKET}" != "1" ]]; then
    echo "Skipping platformd.socket creation (ENABLE_PLATFORMD_SOCKET=0)."
    return 0
  fi

  if ! have_systemd; then
    echo "WARN: systemd not running; skipping platformd.socket unit creation."
    return 0
  fi

  echo "Creating platformd.socket at /run/iotedge/platformd.sock (group '${GROUP}', mode 0660)..."

  # Create systemd socket unit file
  # Socket is owned by root but accessible by vendor_iot group
  cat > "${PLATFORMD_SOCKET_UNIT}" <<EOF
[Unit]
Description=platformd IPC socket

[Socket]
ListenStream=/run/iotedge/platformd.sock
SocketUser=root
SocketGroup=${GROUP}
SocketMode=0660

[Install]
WantedBy=sockets.target
EOF

  # Reload systemd and enable the socket unit
  systemctl daemon-reload
  systemctl enable --now platformd.socket || true

  # Verify socket was created with correct permissions
  if [[ -S /run/iotedge/platformd.sock ]]; then
    echo "platformd socket status:"
    ls -l /run/iotedge/platformd.sock || true
  else
    echo "NOTE: /run/iotedge/platformd.sock not present yet (socket unit may not be active in container)."
    systemctl status platformd.socket --no-pager || true
  fi
}

#----------------------------------------------------
# Summary and Main Function
#----------------------------------------------------

# Display a summary of what was configured and verification commands
summary() {
  echo
  echo "=== Summary ==="
  echo "Group: ${GROUP}"
  echo "User:  ${USER_NAME} (added if exists)"
  echo "Persistent dirs configured:"
  printf ' - %s\n' "${PERSIST_DIRS[@]}"
  echo "Runtime dirs via tmpfiles:"
  printf ' - %s\n' "${RUNTIME_DIRS[@]}"
  echo
  echo "Verify:"
  echo "  getent group ${GROUP}"
  echo "  id ${USER_NAME}"
  echo "  ls -ld /data/dcs /system/iotedge/etc /var/lib/autoedge"
  echo "  ls -ld /run/iotedge /run/podman"
  echo "  ls -l /run/podman/podman.sock (if podman enabled)"
  echo "  ls -l /run/iotedge/platformd.sock (if platformd.socket enabled)"
}

# Main execution function
# Runs all configuration steps in order
main() {
  need_root
  ensure_group
  ensure_user_in_group
  ensure_dirs_exist
  apply_group_permissions
  write_tmpfiles_rules
  configure_podman_socket
  configure_platformd_socket_unit
  summary
}

# Execute main function with all command-line arguments
main "$@"
