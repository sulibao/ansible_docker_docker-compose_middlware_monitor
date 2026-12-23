# ansible_redis_sentinel

本文档说明了如何使用ansible+docker-compose为三台机器快速部署一个单主、双从、三哨兵的redis集群。

## 示例服务器列表

| IP                     | 用途       |
| ---------------------- | ---------- |
| 192.168.2.190（test1） | 初始master |
| 192.168.2.191（test2） | 初始slave1 |
| 192.168.2.192（test3） | 初始slave2 |

## 大致架构逻辑

![](https://i-blog.csdnimg.cn/direct/5046d57775684d5d8a9b6e92e3e6afa6.png)

## 整体部署流程

1. `setup.sh` 在控制节点准备 Docker、Docker Compose、Ansible 容器，并生成部署 SSH 密钥。
2. `ssh-access.yml` 扫描并记录主机指纹，向所有 Redis 节点 root 分发公钥。
3. `docker.yml` 在 `redis_slave` 组节点安装 Docker 和 Docker Compose（`redis_master` 为控制节点，由 `setup.sh` 安装）。
4. `redis.yml`
   - `redis`：配置 `vm.overcommit_memory` 和 `net.core.somaxconn`。
   - `redis_master`：部署 `redis-master` 和 `redis-sentinel` 容器。
   - `redis_slave1`：部署 `redis-slave1` 和 `redis-sentinel` 容器，指向初始 master。
   - `redis_slave2`：部署 `redis-slave2` 和 `redis-sentinel` 容器，指向初始 master。
5. 每台机器运行一个 Redis 实例和一个 Sentinel 实例，均使用 host 网络，Sentinel 监控 `mymaster` 并在故障时自动切换主从。

## 安装前

### 修改变量文件group_vars/all.yml

```yaml
docker_data_dir: /app/docker_data   # docker数据目录
ssh_pass: ""                        # 首次分发公钥使用的root密码，推荐用 SSH_PASS 环境变量传入
manage_firewall: true               # 是否由 setup.sh 关闭控制节点 firewalld

data_dir: /app                      # redis配置和数据目录
redis_port: 6379                    # redis服务端口
redis_sentinel_port: 26379          # sentinel端口
redis_pass: "{{ lookup('env', 'REDIS_PASS') | default('sulibao', true) }}"  # redis认证密码，可用 REDIS_PASS 覆盖
image_redis: "registry.cn-chengdu.aliyuncs.com/su03/redis:7.2.7"            # redis和sentinel的镜像

# 可选：Docker 离线包配置，默认值即可
docker_version: "27.2.0"
docker_package_url_x86: "https://su-package.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://su-package.oss-cn-chengdu.aliyuncs.com/docker/arm64/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""
```

> 生产环境请通过 `REDIS_PASS` 或修改 `redis_pass` 使用更强的密码。

### 修改主机清单

```yaml
[root@test1 redis_data]# cat hosts 
[redis_master]    #初始redis-master的地址
192.168.2.190
[redis_slave1]    #初始redis-slave1的地址
192.168.2.191 
[redis_slave2]    #初始redis-slave2的地址
192.168.2.192
 
[redis_slave:children]
redis_slave1
redis_slave2
 
[redis:children]
redis_master
redis_slave1
redis_slave2
```

### 配置SSH密码

三台服务器的 root 密码需要一致。推荐只在首次执行时通过环境变量传入，避免把密码写入仓库：

```sh
export SSH_PASS='your-password'
bash setup.sh
```

也可以在 `group_vars/all.yml` 中设置 `ssh_pass`。

## 安装

```sh
bash setup.sh
```

脚本会依次准备控制节点 Docker/Ansible 容器、分发 SSH 公钥、为从节点安装 Docker/Compose，并执行 `redis.yml`。

## 常用检查

```bash
# 查看容器状态
docker ps

# 查看 Redis 角色（默认密码 sulibao，可通过 redis_pass 修改）
docker exec -it redis-master redis-cli -a sulibao role

# 查看 Sentinel 状态
docker exec -it redis-sentinel redis-cli -p 26379 sentinel masters
```

## 验证redis-master故障转移

```sh
#初始集群信息，test1是主，test2和test3是从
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
 
 
#模拟主服务器（test1）挂起，出现一个新的主（test2）， test3仍然是从服务器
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
 
#将原来的master （test1）恢复为slave角色。现在，主是test2，而test1和test3是从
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