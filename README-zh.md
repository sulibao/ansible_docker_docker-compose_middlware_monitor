# ansible+docker+docker-compose

本文档用于说明如何通过 Ansible 容器快速部署一台或多台 Docker + Docker Compose 环境。

按照本文档可完成以下安装：

- 单台/多台 Docker + Docker Compose 环境
- 控制节点上的单个 Ansible 容器

## 前置条件

- 控制节点为使用 systemd 的 Linux，并以 `root` 身份执行脚本。
- 支持的控制节点/目标节点架构：`x86_64`、`aarch64`。
- 控制节点可以通过 SSH（默认 22 端口）访问目标节点。
- 目标节点允许 root 通过 SSH 登录，或提前配置好 SSH 公钥。
- 控制节点需要具备：`bash`、`docker`（或可安装 Docker 的权限）、`systemctl`、`ssh-keygen`、`curl`。
- 开启 `install_other_docker` 时，控制节点需要能下载 Docker 离线包（或本机已有离线包）。

## 安装前

### 1. 修改变量文件 `./group_vars/all.yml`

```yaml
# Docker 的数据目录
docker_data_dir: /app/docker_data

# 首次分发 SSH 公钥时使用的目标主机 root 密码。
# 留空表示使用已有 SSH 密钥；也可以在运行 setup.sh 时通过 SSH_PASS 环境变量提供。
ssh_pass: ""

# 是否在 other_nodes 上安装 Docker 和 Docker Compose
install_other_docker: false

# Docker 离线包配置
docker_version: "27.2.0"
docker_package_url_x86: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""

# 宿主机安全配置开关。默认保持原有行为（会修改宿主机配置）。
# 如果希望保留现有防火墙/SELinux/swap 配置，请改为 false。
manage_firewall: true
manage_selinux: true
manage_swap: true
```

运行 `setup.sh` 时也可以通过以下环境变量覆盖配置：

| 环境变量 | 说明 |
| --- | --- |
| `SSH_PASS` | 目标主机 root 密码（覆盖 `ssh_pass`） |
| `INSTALL_OTHER_DOCKER` | `true`/`false` |
| `DOCKER_DATA_DIR` | Docker 数据目录 |
| `ANSIBLE_IMAGE` | Ansible 容器镜像（建议固定版本或 digest 以保证可复现） |
| `MANAGE_FIREWALL` / `MANAGE_SELINUX` / `MANAGE_SWAP` | 宿主机安全配置开关 |
| `DOCKER_PACKAGE_URL_X86` / `DOCKER_PACKAGE_URL_ARM` | 离线包下载地址 |
| `DOCKER_PACKAGE_SHA256_X86` / `DOCKER_PACKAGE_SHA256_ARM` | 离线包 SHA256 校验值 |

> 安全提示：默认的 `ssh_pass` 已清空，请不要把真实密码提交到仓库。优先使用 SSH 密钥，或仅在首次执行时通过 `SSH_PASS` 环境变量传入密码。

### 2. 修改 Ansible 主机清单 `./hosts`

```ini
[ansible]
# 该节点运行 Ansible 容器，将在 Ansible 中为其他节点部署 Docker + Docker Compose
192.168.2.190
[other_nodes]
192.168.2.191
192.168.2.192

[ansible_cluster:children]
ansible
other_nodes
```

## 安装

```sh
bash setup.sh
```

脚本会执行：

1. 检测架构并准备本机 Docker/Compose 安装。
2. 在控制节点按需安装或启动 Docker、Docker Compose。
3. 创建/复用 Ansible 容器（SSH 目录独立保存在 `./.ansible_ssh/`，不直接挂载宿主机的 `~/.ssh`）。
4. 当 `install_other_docker: true` 时，分发 SSH 公钥并在 `other_nodes` 上执行 `docker.yml`。

## 验证

在控制节点执行：

```bash
docker --version
docker-compose --version
docker ps
```

进入 Ansible 容器验证：

```bash
docker exec -it ansible_sulibao ansible all -m ping
docker exec -it ansible_sulibao ansible all -m command -a "docker --version"
```

Ansible 日志位于 `./log/ansible.log`。

## 常见问题

- **控制节点 Docker 无法启动**：检查 `systemctl status docker`、`journalctl -u docker`。如果 Docker 已安装但未运行，脚本只尝试启动服务，不会覆盖已有 `/etc/docker/daemon.json`。
- **SSH 密码认证失败**：在 `group_vars/all.yml` 中设置 `ssh_pass`，或执行 `SSH_PASS='your-password' bash setup.sh`。
- **跨架构目标节点**：如果 `roles/docker/files/<arch>/` 下没有目标架构的离线包，`docker` role 会在控制节点自动下载对应架构的包。
- **重复执行**：脚本支持幂等执行，已有 SSH 密钥和有效的离线包会被复用。

## 说明

- `roles/docker/files/` 以及 `packages/docker/` 下的离线包缓存属于生成文件，已加入 `.gitignore`。
- `daemon.json` 的默认值可以通过 `roles/docker/defaults/main.yml` 或 `group_vars/all.yml` 中的 `docker_*` 变量覆盖。
