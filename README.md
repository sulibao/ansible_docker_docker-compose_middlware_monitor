# prom_alert_node-exporter

This document is intended to illustrate the rapid deployment of the monitoring system using docker-compose. By following this document, you can complete the installation of the following services:

- Control node: Prometheus + Grafana + Alertmanager + Node-exporter + Blackbox-exporter services

- Single-node Ansible container

- Other nodes: node-exporter

## Overall deployment flow

1. `setup.sh` prepares Docker, Docker Compose, and the Ansible container on the monitoring control node.
2. `targets.yml` runs the `target` role locally on the control node to generate `targets.json` from the `docker_cluster` inventory, which Prometheus uses through `file_sd_configs` to discover node-exporter targets.
3. When `installExporters: true`:
   - `ssh-access.yml` scans host keys and distributes the SSH public key to target nodes.
   - `docker.yml` installs Docker and Docker Compose on `docker_nodes`.
   - `other-exporter.yml` deploys node-exporter containers on `docker_nodes` through the `node-exporter` role.
4. Finally `setup.sh` runs `docker-compose up -d` on the control node to start Prometheus, Alertmanager, Grafana, Pushgateway, Node Exporter, and Blackbox Exporter.

## Pre-installation inspection items

### ./group_vars/all.yml

```yaml
# Docker data directory
docker_data_dir: /app/docker_data
# Directory for the node-exporter compose files on remote nodes
install_dir: /root/deploy
# Whether to install Docker/Compose and node-exporter on docker_nodes
installExporters: false
# Root password is only required when installExporters is true.
# Leave empty and pass it through the SSH_PASS environment variable for the initial run.
ssh_pass: ""
# Whether setup.sh stops and disables firewalld on the control node
manage_firewall: true

# Optional Docker offline package settings (defaults are sufficient)
docker_version: "27.2.0"
docker_package_url_x86: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz"
docker_package_url_arm: "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz"
docker_package_sha256_x86: ""
docker_package_sha256_arm: ""
```

### .env

```bash
registry_url="registry.cn-chengdu.aliyuncs.com/su03"   # image registry
prometheus_image="$registry_url/prometheus:2.46.0-debian-11-r5"  # proemtheus image version
alertmanager_image="$registry_url/alertmanager:0.25.0-debian-11-r171"  # alertmanager image version
grafana_image="$registry_url/grafana:9.3.6"   # grafana image version
grafana_user="xxx"     # grafana username
grafana_password="xxx"   # grafana password
pushgateway_image="$registry_url/pushgateway:v1.6.2"   # pushgateway image version
nodeexporter_image="$registry_url/node-exporter:1.6.1-debian-11-r8"   # node_exporter image version
monitor_host="192.168.2.193"   # The IP address of the host where the monitoring system is deployed
```

### hosts

```bash
[docker_main]   
# This field must be filled in. It represents the main control node for installing the monitoring system. When "installExporters" in setup.sh is set to true, this node will also install Ansible, and Docker, Docker Compose, and Node-Exporter will be installed for the nodes in docker_nodes.
192.168.2.190
[docker_nodes]   
# This indicates the nodes other than the main control nodes of the monitoring system. When this requirement is not met, please leave this field blank or add a comment. Additionally, in the ./group_vars/all.yml file, the installExporters field should be set to false.
;192.168.2.193

[docker_cluster:children]
docker_main
docker_nodes
```

### SSH password configuration (only needed for remote exporters)

When `installExporters: true` and `docker_nodes` contains hosts, the root password must be the same on all target hosts. Pass it through an environment variable only for the initial run so no password is committed:

```bash
SSH_PASS='your-password' bash setup.sh
```

You can also set `ssh_pass` in `group_vars/all.yml`. When `installExporters: false`, no SSH password is required.

### alertmanager.yml

```yaml
global:
  resolve_timeout: 5m
  # The email server address requires specifying the connection port.
  smtp_smarthost: 'smtp.qq.com:465'  
  # email address
  smtp_from: 'xxx'     
  # Email authentication user address, usually the same as smtp_from      
  smtp_auth_username: 'xxx'   
  # Email authorization code  
  smtp_auth_password: 'xxx'       
  smtp_require_tls: false
 
route:
  group_by: ['alertname']
  group_wait: 30s
  group_interval: 5m
  repeat_interval: 12h
  receiver: 'test-alertmanager'
 
receivers:
- name: 'test-alertmanager'
  email_configs:
  # The email address for receiving warning messages
  - to: 'xxx'               
```

### Network connectivity

1.This project mainly involves enabling online installation, relying on the material resources stored on aliyun, to ensure that the network can reach normally.

2.In the case where the public network cannot be connected, please download the resource package in a networked environment in advance and then transfer it to the server for installation. The resources required for the installation are as follows:

```bash
docker installation package：
X86: https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz
Arm: https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz

docker Installation package storage path (must be confirmed to be correct)：
X86: ./packages/docker/x86/docker-27.2.0.tgz
Arm: ./packages/docker/arm64/docker-27.2.0.tgz

The images involved in the monitor:
Refer to the.env variable file
Can be packaged in a networked environment by using `docker/nerdctl pull image` afterwards
In the form of `docker/nerdctl save -o xxx.tar image1 image2 ......`
Transferred to an offline environment and imported using `docker/nerdctl load -i xxx.tar`
```

### Optional operation

#### prometheus.yml

```bash
......
scrape_configs:
  - job_name: 'blackbox'
    metrics_path: /probe
    params:
      module: [http_2xx]
    static_configs:
      - targets:
        - http://xxxxxx
        - http://xxxxxx
      # You can fill in the network address here or keep it as it is. Blackbox will monitor for you whether these addresses are functioning properly.
      # When adding new items later, after filling in the information, please restart the Prometheus container.
```

#### blackbox-config.yml

```bash
modules:
  http_2xx:
    ......
      tls_config:
        insecure_skip_verify: false     
        # This content addresses the issue of whether certificate verification can be omitted when monitoring https URLs. If the answer is false and no other trusted certificates are configured, it may be impossible to monitor https links and SSL certificates.
        # If you are dealing with the need to detect https websites, 1. Please modify this to true and restart the blackbox-exporter container; 2. You can build or manually copy the certificate into the blackbox-exporter container from the blackbox-exporter image. This will not be explained here.
      ......
```

## Install & Use

```bash
bash setup.sh
```

> Make sure `monitor_host`, `grafana_user`, and `grafana_password` in `.env` are replaced with real values, and do not keep placeholder credentials in production.

## Dashboard JSON file

```bash
The dashboard file configures a JSON dashboard based on node-exporter.
Node Exporter Full.json
```

## Access point

```bash
prometheus：http://IP:9090

grafana：http://IP:3000, Log in using the user and password defined in the `.env` file
```