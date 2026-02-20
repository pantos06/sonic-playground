# Staged LXC Infrastructure

The sonic-playground uses a three-stage approach for building and running LXC containers. Each stage runs independently.

## Overview

| Stage | Trigger | Purpose |
|-------|--------|---------|
| **Stage 1** | `vagrant up` | Build LXC containers with network, SSH, Docker/Podman. Containers are stopped at end. |
| **Stage 2** | Manual | Provision application services per container (ecran services, Podman API). |
| **Stage 3** | Manual | Start all containers together. |

## Stage 1: Build LXC Containers

Runs automatically when you do `vagrant up`.

- Installs LXC on the VM host
- Creates **iotedge** from scratch (unique: Podman, prepare_iotedge)
- Creates **base-default** template once (Docker + SSH + network)
- **Clones** template to app, cube, ecran, scvp, sauth (faster than provisioning each)
- Sets `lxc.start.auto = 0` so containers do not autostart on host reboot

**Result:** All containers exist, are fully provisioned, but are stopped.

**Performance:** The template-based cloning avoids running Docker installation 5 times; only the iotedge container is built from scratch.

## Stage 2: Provision Application Services

Run manually from inside the VM after `vagrant ssh`:

```bash
# Provision ecran (Docker Compose services)
sudo /vagrant_sonic/scripts/stage2_provision_container.sh ecran

# Provision iotedge (Podman HTTP API on port 2375)
sudo /vagrant_sonic/scripts/stage2_provision_container.sh iotedge
```

Other containers (app, cube, scvp, sauth) have no application deployment in Stage 2 but can be provisioned for future services.

## Stage 3: Start All Containers

Run manually when ready to bring up the full stack:

```bash
sudo /vagrant_sonic/scripts/stage3_start_all.sh
```

- Starts all containers
- Runs port forwarding setup
- Prints SSH access info

## Typical Workflow

```bash
# 1. Create VM and build containers (Stage 1)
vagrant up

# 2. SSH into the VM
vagrant ssh

# 3. Provision application services (Stage 2) - as needed
sudo /vagrant_sonic/scripts/stage2_provision_container.sh ecran
sudo /vagrant_sonic/scripts/stage2_provision_container.sh iotedge

# 4. Start all containers (Stage 3)
sudo /vagrant_sonic/scripts/stage3_start_all.sh

# 5. Access containers via SSH
ssh ecran
ssh iotedge
```

## Independent Execution

Each stage is idempotent:

- **Stage 1:** Safe to re-run; skips existing containers, re-provisions if run again
- **Stage 2:** Requires container to exist; safe to re-run (e.g. update ecran services)
- **Stage 3:** Starts only existing containers; skips or warns for missing ones

## Troubleshooting: Containers Not Starting

**Symptom:** Only some LXC containers start, or you see "Too many open files" / inotify errors.

**Cause:** The kernel default `fs.inotify.max_user_instances = 128` is too low when running 6+ LXC containers with systemd and Docker/Podman.

**Fix (already applied in Stage 1):** Stage 1 now sets `/etc/sysctl.d/99-lxc-multiple-containers.conf` with higher limits. If you provisioned before this fix, run manually inside the VM:

```bash
sudo sysctl -w fs.inotify.max_user_instances=1024
sudo sysctl -w fs.inotify.max_user_watches=524288
```

To make permanent: add those lines to `/etc/sysctl.conf` or create `/etc/sysctl.d/99-lxc-multiple-containers.conf`, then reboot or run `sudo sysctl --system`.

**Quick fix:** Run the troubleshooting script: `sudo /vagrant_sonic/scripts/troubleshoot_lxc.sh -y`

**Other causes:** Low VM memory (increase to 10GB+ if needed), or disk space (4GB may be tight).

---

## Container IPs

| Container | IP |
|-----------|-----|
| iotedge | 10.0.3.100 |
| app | 10.0.3.101 |
| cube | 10.0.3.102 |
| ecran | 10.0.3.103 |
| scvp | 10.0.3.104 |
| sauth | 10.0.3.105 |

## File Layout

```
scripts/
├── stage1_build_lxc.sh      # Stage 1 (runs on vagrant up)
├── stage2_provision_container.sh
└── stage3_start_all.sh

lib/
└── sonic_common.sh         # Shared functions
```

The project is synced to `/vagrant_sonic` on the VM so scripts and `lxc/` configs are available.
