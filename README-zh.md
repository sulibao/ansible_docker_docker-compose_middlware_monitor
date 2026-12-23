# ansible_keepalived
本文档说明了如何使用ansible+keepalived(DR)+lvs+nfs+httpd快速实现web的负载均衡

## 整体逻辑

1. `setup.sh` 在控制节点准备 Docker 和 Ansible 容器，并生成部署用 SSH 密钥。
2. `ssh-access.yml` 扫描并记录所有目标主机指纹，向目标主机 root 分发公钥。
3. `keepalived.yml`
   - `all_nodes`：安装 `ipvsadm`、`net-tools` 等依赖并关闭 firewalld。
   - `keepalived_cluster`：源码编译安装 keepalived 2.2.8，关闭网卡重定向。
   - `keepalived_master` / `keepalived_slave`：分别生成 MASTER/BACKUP 配置并启动服务。
   - `web_cluster`：配置 ARP 参数、回环别名 `lo:100` 和 VIP 路由，完成 DR 模式真实服务器配置。
4. `nfs.yml`
   - `nfs_server`：安装 nfs-utils，配置共享目录、exports 和 NFS 防火墙规则。
   - `web_cluster`：安装 nfs-utils 并调整 sunrpc 参数。
5. `httpd.yml`：在 `web_cluster` 安装 httpd，从 `nfs_server` 组第一台主机挂载共享目录并启动服务。

## 示例服务器

| IP                     | 用途                             |
| ---------------------- | -------------------------------- |
| 192.168.2.190（test1） | keepalived-master/lvs-config/nfs |
| 192.168.2.191（test2） | keepalived-slave/lvs-config      |
| 192.168.2.192（test3） | httpd                            |
| 192.168.2.193（test4） | httpd                            |

## 安装前

### 修改变量文件"./group_vars/all.yml"

```yaml
vim group_vars/all.yml
 
docker_data_dir: /app/docker_data
# 首次分发公钥使用的 root 密码，留空并通过 SSH_PASS 环境变量传入
ssh_pass: ""
# 是否由 setup.sh 关闭控制节点 firewalld
manage_firewall: true
# 主
keepalived_masterIP: 192.168.2.190
# 从
keepalived_slaveIP: 192.168.2.191
# routerid，主从需要不一致
keepalived_master_routerid: LVS_DEVEL1
keepalived_slave_routerid: LVS_DEVEL2
# 网卡名称，主从按实际情况填写
keepalived_master_interface: ens33
keepalived_slave_interface: ens33
# router组id，主从需要一致
keepalived_virtual_router_id: "51"
# 优先级，主>从
keepalived_master_priority: "100"
keepalived_slave_priority: "80"
# password，主从一致
keepalived_auth_pass: "1111"
# 需要设置的VIP地址和服务端口
keepalived_vip: 192.168.2.100
keepalived_vip_port: "80"
# Web 节点回环别名网卡
keepalived_lo_interface: "lo:100"
keepalived_web01: 192.168.2.192
keepalived_web01_port: "80"
keepalived_web02: 192.168.2.193
keepalived_web02_port: "80"
# nfs共享的目录
nfs_share_dir: /app/share
nfs_ipv6_disabled: true
```

### 修改主机清单

```yaml
[keepalived_master]
192.168.2.190
[keepalived_slave]
192.168.2.191
[keepalived_web01]
192.168.2.192
[keepalived_web02]
192.168.2.193
[nfs_server]
192.168.2.190

[keepalived_cluster:children]
keepalived_master
keepalived_slave

[web_cluster:children]
keepalived_web01
keepalived_web02

[all_nodes:children]
keepalived_master
keepalived_slave
keepalived_web01
keepalived_web02
```

### 配置 SSH 密码

所有目标节点 root 密码需要一致。可以在 `group_vars/all.yml` 中填写 `ssh_pass`，推荐只在首次执行时通过环境变量传入，避免把密码写入仓库：

```sh
SSH_PASS='your-password' bash setup.sh
```

## 安装

```sh
bash setup.sh
```

脚本会依次在控制节点准备 Docker/Ansible 容器，并通过 `keepalived.yml`、`nfs.yml`、`httpd.yml` 完成部署。

## 常用检查

```bash
# 查看 keepalived 配置和状态
systemctl status keepalived
ipvsadm -Ln

# 查看 web 节点 VIP 回环别名和路由
ip addr show | grep 192.168.2.100
ip route show 192.168.2.100/32

# 查看 NFS 导出和挂载
exportfs -v
mount | grep /var/www/html
```

## 验证httpd负载效果

```bash
[root@test2 ~]# for i in {1..10};do curl 192.168.2.100; done
test_web
test_web
test_web
test_web
test_web
test_web
test_web
test_web
test_web
test_web
# 查看两台web的访问日志
[root@test3 httpd]# cat access_log
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
[root@test4 httpd]# cat access_log
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
192.168.2.191 - - [29/May/2025:14:45:35 +0800] "GET / HTTP/1.1" 200 9 "-" "curl/7.29.0"
```



## 检查项

### VIP故障迁移

```
[root@test1 ansible_docker_docker-compose-main]# ip a| grep ens33
2: ens33: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc pfifo_fast state UP group default qlen 1000
    inet 192.168.2.190/24 brd 192.168.2.255 scope global noprefixroute ens33
    inet 192.168.2.100/32 scope global ens33
[root@test2 ~]# ip a | grep ens33
2: ens33: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc pfifo_fast state UP group default qlen 1000
    inet 192.168.2.191/24 brd 192.168.2.255 scope global noprefixroute ens33
    
[root@test1 ansible_docker_docker-compose-main]# systemctl stop keepalived #停止keepalived
[root@test1 ansible_docker_docker-compose-main]# ip a| grep ens33
2: ens33: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc pfifo_fast state UP group default qlen 1000
    inet 192.168.2.190/24 brd 192.168.2.255 scope global noprefixroute ens33
[root@test2 ~]# ip a | grep ens33
2: ens33: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc pfifo_fast state UP group default qlen 1000
    inet 192.168.2.191/24 brd 192.168.2.255 scope global noprefixroute ens33
    inet 192.168.2.100/32 scope global ens33
```

### VIP所在服务器上查看ipvsadm规则是否正常生成

```
[root@test1 ansible_docker_docker-compose-main]# ipvsadm -Ln
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port           Forward Weight ActiveConn InActConn
TCP  192.168.2.100:80 rr
  -> 192.168.2.192:80             Route   1      0          0         
  -> 192.168.2.193:80             Route   1      0          0
```

### WEB服务器上查看是否生成回环网卡连接和到达VIP的路由条目

```
[root@test3 httpd]# ip a|grep lo
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
    inet 192.168.2.100/32 brd 192.168.2.100 scope global lo:100
    inet 192.168.2.192/24 brd 192.168.2.255 scope global noprefixroute ens33
[root@test3 httpd]# route -n
Kernel IP routing table
Destination     Gateway         Genmask         Flags Metric Ref    Use Iface
0.0.0.0         192.168.2.1     0.0.0.0         UG    100    0        0 ens33
192.168.2.0     0.0.0.0         255.255.255.0   U     100    0        0 ens33
192.168.2.100   0.0.0.0         255.255.255.255 UH    0      0        0 lo

[root@test4 httpd]# ip a | grep lo
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
    inet 192.168.2.100/32 brd 192.168.2.100 scope global lo:100
    inet 192.168.2.193/24 brd 192.168.2.255 scope global noprefixroute ens33
[root@test4 httpd]# route -n
Kernel IP routing table
Destination     Gateway         Genmask         Flags Metric Ref    Use Iface
0.0.0.0         192.168.2.1     0.0.0.0         UG    100    0        0 ens33
192.168.2.0     0.0.0.0         255.255.255.0   U     100    0        0 ens33
192.168.2.100   0.0.0.0         255.255.255.255 UH    0      0        0 lo
```

