# ansible_redis_sentinel

This document explains how to use Ansible and docker-compose to quickly deploy a single-master, dual-slave, and three-sentry Redis cluster on three machines.

## Example server list

| IP                     | Purpose        |
| ---------------------- | -------------- |
| 192.168.2.190（test1） | Initial master |
| 192.168.2.191（test2） | Initial slave1 |
| 192.168.2.192（test3） | Initial slave2 |

## General framework logic

![](https://i-blog.csdnimg.cn/direct/5046d57775684d5d8a9b6e92e3e6afa6.png)

## Overall deployment flow

1. `setup.sh` prepares Docker, Docker Compose, and the Ansible container on the control node and generates the deployment SSH key.
2. `ssh-access.yml` scans and records host keys, then distributes the public key to root on all Redis nodes.
3. `docker.yml` installs Docker and Docker Compose on the `redis_slave` group (`redis_master` is the control node, prepared by `setup.sh`).
4. `redis.yml`
   - `redis`: configures `vm.overcommit_memory` and `net.core.somaxconn`.
   - `redis_master`: deploys the `redis-master` and `redis-sentinel` containers.
   - `redis_slave1`: deploys `redis-slave1` and `redis-sentinel`, pointing to the initial master.
   - `redis_slave2`: deploys `redis-slave2` and `redis-sentinel`, pointing to the initial master.
5. Each node runs one Redis instance and one Sentinel instance on host networking. Sentinel monitors `mymaster` and performs automatic failover.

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

# Redis configuration and data directory
data_dir: /app
# Redis service port
redis_port: 6379
# Sentinel port
redis_sentinel_port: 26379
# Redis auth password, overridable through REDIS_PASS
redis_pass: "{{ lookup('env', 'REDIS_PASS') | default('sulibao', true) }}"
# Redis and Sentinel image
image_redis: "registry.cn-chengdu.aliyuncs.com/su03/redis:7.2.7"

# Optional Docker offline package settings (defaults are sufficient)
docker_version: "27.2.0"
docker_package_url_x86: "https://su-package.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://su-package.oss-cn-chengdu.aliyuncs.com/docker/arm64/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""
```

> In production, use a stronger password via `REDIS_PASS` or by changing `redis_pass`.

### Modify host list

```yaml
[root@test1 redis_data]# cat hosts 
[redis_master]  
# Initial redis-master address 
192.168.2.190
[redis_slave1] 
# Initial redis-slave1 address 
192.168.2.191 
[redis_slave2]
# Initial redis-slave2 address
192.168.2.192
 
[redis_slave:children]
redis_slave1
redis_slave2
 
[redis:children]
redis_master
redis_slave1
redis_slave2
```

### Configure the SSH password

The root password must be the same on all three servers. Pass it through an environment variable only for the initial run so no password is committed:

```sh
export SSH_PASS='your-password'
bash setup.sh
```

You can also set `ssh_pass` in `group_vars/all.yml`.

## Install

```sh
bash setup.sh
```

The script prepares Docker/Ansible on the control node, distributes the SSH key, installs Docker/Compose on slave nodes, and finally runs `redis.yml`.

## Useful checks

```bash
# Container status
docker ps

# Redis role (default password sulibao; change redis_pass if updated)
docker exec -it redis-master redis-cli -a sulibao role

# Sentinel status
docker exec -it redis-sentinel redis-cli -p 26379 sentinel masters
```

## Verify the failover of the redis-master

```sh
# Initial cluster information: test1 is the primary node, while test2 and test3 are secondary nodes.
docker exec -it redis-master bash
root@test1:/data# redis-cli -a sulibao role
Warning: Using a password with '-a' or '-u' option on the command line interface may not be safe.
1) "master"
2) (integer) 35726
3) 1) 1) "192.168.2.191"
      2) "6379"
      3) "35726"
   2) 1) "192.168.2.192"
      2) "6379"
      3) "35585"
 
 
# The primary server (test1) has been suspended, and a new primary server (test2) has been established. Server test3 remains as a secondary server.
[root@test1 redis_data]# docker stop redis-master
redis-master
[root@test2 ~]# docker exec -it redis-slave1 bash
root@test2:/data# redis-cli -a sulibao role
Warning: Using a password with '-a' or '-u' option on the command line interface may not be safe.
1) "master"
2) (integer) 68953
3) 1) 1) "192.168.2.192"
      2) "6379"
      3) "68953"
 
# Restore the original master (test1) to the slave role. Now, the master is test2, while test1 and test3 are slaves.
[root@test1 redis_data]# docker start redis-master
redis-master
root@test2:/data# redis-cli -a sulibao role
Warning: Using a password with '-a' or '-u' option on the command line interface may not be safe.
1) "master"
2) (integer) 87291
3) 1) 1) "192.168.2.192"
      2) "6379"
      3) "87291"
   2) 1) "192.168.2.190"
      2) "6379"
      3) "87291"
```