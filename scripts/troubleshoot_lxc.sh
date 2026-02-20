#!/bin/bash
# Diagnose and fix common issues preventing multiple LXC containers from starting
# Run inside the VM: sudo /vagrant_sonic/scripts/troubleshoot_lxc.sh

set -e

echo "==> LXC Multi-Container Troubleshooter"
echo ""

# Check inotify limits (main cause of "can't start many containers")
echo "--- inotify limits (kernel) ---"
echo "  max_user_instances: $(sysctl -n fs.inotify.max_user_instances 2>/dev/null || echo 'N/A') (need 512+ for 6+, 1024 for 12+ containers)"
echo "  max_user_watches:   $(sysctl -n fs.inotify.max_user_watches 2>/dev/null || echo 'N/A')"
echo ""

instances=$(sysctl -n fs.inotify.max_user_instances 2>/dev/null || echo 0)
if [ "$instances" -lt 256 ] 2>/dev/null; then
    echo "==> WARNING: fs.inotify.max_user_instances ($instances) is low."
    echo "    This often causes 'Too many open files' when starting multiple containers."
    echo ""
    if [ "${1:-}" = "-y" ] || [ "${1:-}" = "--yes" ]; then
        apply_fix=1
    else
        read -p "Apply fix? (y/n) " -n 1 -r
        echo
        [[ $REPLY =~ ^[Yy]$ ]] && apply_fix=1
    fi
    if [ -n "${apply_fix:-}" ]; then
        echo "==> Applying inotify limits..."
        cat > /etc/sysctl.d/99-lxc-multiple-containers.conf <<'EOF'
fs.inotify.max_user_instances = 1024
fs.inotify.max_user_watches = 524288
fs.inotify.max_queued_events = 32768
EOF
        sysctl --system 2>/dev/null || sysctl -p /etc/sysctl.d/99-lxc-multiple-containers.conf
        echo "==> Done. Try starting containers again: sudo /vagrant_sonic/scripts/stage3_start_all.sh"
    fi
else
    echo "==> inotify limits look OK."
fi

echo ""
echo "--- Container status ---"
for c in iotedge app cube ecran scvp sauth; do
    if [ -d "/var/lib/lxc/$c" ]; then
        state=$(lxc-info -n "$c" 2>/dev/null | grep "State:" | awk '{print $2}' || echo "?")
        echo "  $c: $state"
    fi
done

echo ""
echo "--- System resources ---"
echo "  Memory: $(free -h | grep Mem | awk '{print $3 "/" $2}')"
echo "  Disk:  $(df -h / | tail -1 | awk '{print $3 "/" $2 " (" $5 " used)"}')"
