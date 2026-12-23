# ansible_minio_cluster

This document is intended to explain how to use Ansible, Docker, and Docker Compose to quickly deploy a highly available and distributed Minio cluster with four replicas.

## Overall flow

1. `setup.sh` prepares Docker, Docker Compose, and the Ansible container on the control node and generates the deployment SSH key.
2. `ssh-access.yml` scans and records target host keys, then distributes the public key to root on all MinIO nodes.
3. `docker.yml` installs Docker and Docker Compose on the `minio_others` group (`minio01` is the control node, prepared by `setup.sh`).
4. `minio.yml`
   - `hosts`: builds `minio1`..`minioN` aliases from the `minio01 + minio_others` host order and writes them to `/etc/hosts`.
   - `minio`: creates the data directory, renders `docker-compose.yml`, and starts distributed MinIO with `docker-compose up -d`.
5. Each container uses `network_mode: host` and forms the erasure-coded cluster through `minio{1...N}:9000`.

## Example server list

| IP                     | purpose|
| :--------------------- | ------ |
| 192.168.2.190          | Minio1 |
| 192.168.2.191          | Minio2 |
| 192.168.2.192          | Minio3 |
| 192.168.2.193          | Minio4 |



## Before install

### Modify variables file "./group_vars/all.yml"

```yaml
# Docker data directory
docker_data_dir: /app/docker_data
# Root password used only for initial SSH key distribution.
# Leave empty and pass it through the SSH_PASS environment variable.
ssh_pass: ""
# Whether setup.sh stops and disables firewalld on the control node
manage_firewall: true

# MinIO data directory
minio_data: /app/minio_data
# MinIO API port
minio_port: 9000
# MinIO console port
minio_console_port: 9001
# MinIO image
image_minio: "registry.cn-chengdu.aliyuncs.com/su03/minio:RELEASE.2024-05-28T17-19-04Z"
# MinIO root credentials (change them in production)
minio_ak: "admin"
minio_sk: "admin@2025"

# Optional Docker offline package settings (defaults are sufficient)
docker_version: "27.2.0"
docker_package_url_x86: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""
```

### Modify ansible host list

```ini
# The following are the IP addresses of the 4 nodes for deploying MinIO
[minio01]
192.168.2.190
[minio_others]
192.168.2.191
192.168.2.192
192.168.2.193

[minio:children]
minio01
minio_others
```

### Configure the SSH password

The root password must be the same on all target hosts. Pass it through an environment variable only for the initial run so no password is committed:

```sh
SSH_PASS='your-password' bash setup.sh
```

You can also set `ssh_pass` in `group_vars/all.yml`.

## Install

```sh
bash setup.sh
```

The script prepares Docker/Ansible on the control node, distributes the SSH key, installs Docker/Compose on the other nodes, and finally runs `minio.yml`.

## Useful checks

```bash
# Container status on any node
docker ps
docker logs minio_data-minio-1

# Check node aliases
getent hosts minio1 minio2 minio3 minio4

# Check rendered Compose file
cat /app/minio_data/docker-compose.yml
```

## Verification after Installation

- Command line verification

```bash
# Enter any node, any Minio container
docker exec -it minio_data-minio-1 bash  
# Set the alias of any node 
bash-5.1# mc alias set mycluster http://test1:9000 admin admin@2025   
mc: Configuration written to `/tmp/.mc/config.json`. Please update your access credentials.
mc: Successfully created `/tmp/.mc/share`.
mc: Initialized share uploads `/tmp/.mc/share/uploads.json` file.
mc: Initialized share downloads `/tmp/.mc/share/downloads.json` file.
Added `mycluster` successfully. 

# Check the cluster status. As shown below, it is a normal 4-replica online state.
bash-5.1# mc admin info mycluster    
●  test1:9000
   Uptime: 16 minutes 
   Version: 2024-05-28T17:19:04Z
   Network: 4/4 OK 
   Drives: 1/1 OK 
   Pool: 1

●  test2:9000
   Uptime: 20 minutes 
   Version: 2024-05-28T17:19:04Z
   Network: 4/4 OK 
   Drives: 1/1 OK 
   Pool: 1

●  test3:9000
   Uptime: 54 seconds 
   Version: 2024-05-28T17:19:04Z
   Network: 4/4 OK 
   Drives: 1/1 OK 
   Pool: 1

●  test4:9000
   Uptime: 20 minutes 
   Version: 2024-05-28T17:19:04Z
   Network: 4/4 OK 
   Drives: 1/1 OK 
   Pool: 1

┌──────┬───────────────────────┬─────────────────────┬──────────────┐
│ Pool │ Drives Usage          │ Erasure stripe size │ Erasure sets │
│ 1st  │ 0.5% (total: 200 GiB) │ 4                   │ 1            │
└──────┴───────────────────────┴─────────────────────┴──────────────┘

4 drives online, 0 drives offline, EC:2

```

- The data directory for file upload verification on the page has been synchronized (access method: http://any-node IP:9000, admin/admin@2025)

```
[root@test1 app]# ll minio_data/test/
total 0
drwxr-xr-x 2 root root 21 Apr  7 22:41 制作tomcat镜像.md
[root@test2 app]# ll minio_data/test/
total 0
drwxr-xr-x 2 root root 21 Apr  7 22:41 制作tomcat镜像.md
[root@test3 app]# ll minio_data/test/
total 0
drwxr-xr-x 2 root root 21 Apr  7 22:41 制作tomcat镜像.md
[root@test4 app]# ll minio_data/test/
total 0
drwxr-xr-x 2 root root 21 Apr  7 22:41 制作tomcat镜像.md
```

