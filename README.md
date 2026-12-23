# ansible+docker+docker-compose

This document describes how to quickly deploy one or more Docker + Docker Compose environments using an Ansible container.

By following this document, you can install:

- Single or multiple Docker + Docker Compose environments
- A single Ansible container on the control node

## Prerequisites

- The control node runs Linux with systemd and is executed as `root`.
- Supported control/target architectures: `x86_64` and `aarch64`.
- The control node can reach the target hosts over SSH (default port 22).
- Root login over SSH is allowed on target hosts, or you configure SSH keys in advance.
- Required on the control node: `bash`, `docker` (or permission to install it), `systemctl`, `ssh-keygen`, `curl`.
- If `install_other_docker` is enabled, the control node can download the Docker offline package (or the package already exists locally).

## Before install

### 1. Configure variables in `./group_vars/all.yml`

```yaml
# Docker data directory
docker_data_dir: /app/docker_data

# Root SSH password used only for the first SSH key distribution.
# Leave empty to use existing SSH keys, or export SSH_PASS when running setup.sh.
ssh_pass: ""

# Set to true to install Docker and Docker Compose on other_nodes.
install_other_docker: false

# Optional offline package settings
docker_version: "27.2.0"
docker_package_url_x86: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""

# Host security settings. The default keeps the original behavior (modifies the host).
# Set to false if you want to preserve existing firewall/SELinux/swap configuration.
manage_firewall: true
manage_selinux: true
manage_swap: true
```

The following variables can also be overridden with environment variables when running `setup.sh`:

| Environment variable | Description |
| --- | --- |
| `SSH_PASS` | Root password for target hosts (overrides `ssh_pass`) |
| `INSTALL_OTHER_DOCKER` | `true`/`false` |
| `DOCKER_DATA_DIR` | Docker data directory |
| `ANSIBLE_IMAGE` | Ansible container image (pin a version or digest for reproducible deployments) |
| `MANAGE_FIREWALL` / `MANAGE_SELINUX` / `MANAGE_SWAP` | Host security switches |
| `DOCKER_PACKAGE_URL_X86` / `DOCKER_PACKAGE_URL_ARM` | Offline package URLs |
| `DOCKER_PACKAGE_SHA256_X86` / `DOCKER_PACKAGE_SHA256_ARM` | Offline package SHA256 checksums |

> Security note: the default `ssh_pass` is intentionally empty. Do not commit real passwords to the repository. Prefer SSH keys, or export `SSH_PASS` only for the initial execution.

### 2. Modify the Ansible inventory `./hosts`

```ini
[ansible]
# This node runs an Ansible container, and in Ansible, it will deploy Docker and Docker-Compose for other nodes.
192.168.2.190
[other_nodes]
192.168.2.191
192.168.2.192

[ansible_cluster:children]
ansible
other_nodes
```

## Install

```sh
bash setup.sh
```

The script will:

1. Detect the architecture and prepare the local Docker/Compose installation.
2. Install or start Docker and Docker Compose on the control node if needed.
3. Start/reuse the Ansible container (its SSH directory is stored in `./.ansible_ssh/`, not the host's `~/.ssh`).
4. When `install_other_docker: true`, distribute the SSH key and run `docker.yml` on `other_nodes`.

## Verify

Run on the control node:

```bash
docker --version
docker-compose --version
docker ps
```

Run inside the Ansible container:

```bash
docker exec -it ansible_sulibao ansible all -m ping
docker exec -it ansible_sulibao ansible all -m command -a "docker --version"
```

Ansible logs are written to `./log/ansible.log`.

## Troubleshooting

- **Docker cannot start on the control node**: check `systemctl status docker` and `journalctl -u docker`. Existing `/etc/docker/daemon.json` is no longer overwritten when Docker is already installed.
- **SSH password authentication fails**: set `ssh_pass` in `group_vars/all.yml` or run `SSH_PASS='your-password' bash setup.sh`.
- **Cross-architecture targets**: the `docker` role downloads the package for the target architecture on the controller if it is not present under `roles/docker/files/<arch>/`.
- **Re-run behavior**: the script is idempotent; existing SSH keys and valid offline packages are reused.

## Notes

- `roles/docker/files/` and the downloaded package cache under `packages/docker/` are generated files and ignored by git.
- The Docker daemon.json defaults can be overridden with the `docker_*` variables in `roles/docker/defaults/main.yml` or `group_vars/all.yml`.
