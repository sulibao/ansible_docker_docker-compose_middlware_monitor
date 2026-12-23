# ansible_minio_cluster

本文档用于说明如何使用ansible+docker+docker-compose快速部署一个包含4个副本的minio高可用分布式集群。

## 整体逻辑

1. `setup.sh` 在控制节点准备 Docker、Docker Compose 和 Ansible 容器，生成部署 SSH 密钥。
2. `ssh-access.yml` 扫描并记录目标主机指纹，向所有 MinIO 节点的 root 分发公钥。
3. `docker.yml` 在 `minio_others` 组节点安装 Docker 和 Docker Compose（`minio01` 作为控制节点由 `setup.sh` 安装）。
4. `minio.yml`
   - `hosts`：根据 `minio01 + minio_others` 主机顺序生成 `minio1`、`minio2`、`minio3`、`minio4` 写入 `/etc/hosts`。
   - `minio`：创建数据目录、渲染 `docker-compose.yml`，并通过 `docker-compose up -d` 启动分布式 MinIO。
5. 各节点容器使用 `network_mode: host`，通过 `minio{1...N}:9000` 组成多节点纠删码集群。

## 示例服务器列表

| IP                     | 用途   |
| :--------------------- | ------ |
| 192.168.2.190          | Minio1 |
| 192.168.2.191          | Minio2 |
| 192.168.2.192          | Minio3 |
| 192.168.2.193          | Minio4 |



## 安装前

### 修改变量文件group_vars/all.yml

```yaml
docker_data_dir: /app/docker_data   # docker数据目录
ssh_pass: ""                        # 首次分发公钥使用的root密码，推荐用 SSH_PASS 环境变量传入
manage_firewall: true               # 是否由 setup.sh 关闭控制节点 firewalld

minio_data: /app/minio_data         # minio数据目录
minio_port: 9000                    # minio API端口
minio_console_port: 9001            # minio console端口
image_minio: "registry.cn-chengdu.aliyuncs.com/su03/minio:RELEASE.2024-05-28T17-19-04Z"
minio_ak: "admin"                   # minio root user，生产环境请修改
minio_sk: "admin@2025"              # minio root password，生产环境请修改

# 可选：Docker 离线包配置，默认值即可
docker_version: "27.2.0"
docker_package_url_x86: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""
```

### 修改ansible主机清单

```ini
# 以下为部署minio的4个节点的IP地址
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

### 配置SSH密码

所有目标节点 root 密码需要一致。推荐只在首次执行时通过环境变量传入，避免把密码写入仓库：

```sh
SSH_PASS='your-password' bash setup.sh
```

也可以在 `group_vars/all.yml` 中设置 `ssh_pass`。

## 安装

```sh
bash setup.sh
```

脚本会依次在控制节点准备 Docker/Ansible 容器，分发 SSH 公钥，安装其他节点 Docker/Compose，最后执行 `minio.yml`。

## 常用检查

```bash
# 在任意节点查看容器状态
docker ps
docker logs minio_data-minio-1

# 查看节点别名
getent hosts minio1 minio2 minio3 minio4

# 查看 Compose 配置
cat /app/minio_data/docker-compose.yml
```

## 安装后的验证

- 命令行验证

```sh
docker exec -it minio_data-minio-1 bash   #进入到任何节点，任何minio容器
bash-5.1# mc alias set mycluster http://test1:9000 admin admin@2025   #设置任意节点的别名
mc: Configuration written to `/tmp/.mc/config.json`. Please update your access credentials.
mc: Successfully created `/tmp/.mc/share`.
mc: Initialized share uploads `/tmp/.mc/share/uploads.json` file.
mc: Initialized share downloads `/tmp/.mc/share/downloads.json` file.
Added `mycluster` successfully. 
bash-5.1# mc admin info mycluster    #查看集群状态，如下为正常的4副本在线状态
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

- 页面上传文件验证数据目录已同步（访问方法：http://任意节点IP:9000，admin/admin@2025）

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

