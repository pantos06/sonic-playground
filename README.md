# Sonic Playground

LXC-based infrastructure for Sonic IoT development. Uses a staged approach:

- **Stage 1** (`vagrant up`): Build LXC containers with Docker/Podman
- **Stage 2** (manual): Provision application services per container
- **Stage 3** (manual): Start all containers

See [STAGES.md](STAGES.md) for details.

## Quick Start

```bash
vagrant up
vagrant ssh
sudo /vagrant_sonic/scripts/stage2_provision_container.sh ecran
sudo /vagrant_sonic/scripts/stage2_provision_container.sh iotedge
sudo /vagrant_sonic/scripts/stage3_start_all.sh
```

## Containers

| Container | IP         | Role              |
|----------|-------------|--------------------|
| iotedge  | 10.0.3.100  | IoT Edge (Podman)  |
| app      | 10.0.3.101  | Application        |
| cube     | 10.0.3.102  | CUBE               |
| ecran    | 10.0.3.103  | Display / UI        |
| scvp     | 10.0.3.104  | Connected Vehicle   |
| sauth    | 10.0.3.105  | Authentication      |

## Requirements

- Vagrant
- VirtualBox (with vagrant-disksize plugin for disk resize)
- 16 GB RAM, 6 CPUs recommended
