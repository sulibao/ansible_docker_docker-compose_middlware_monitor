#!/usr/bin/env bash

set -Eeuo pipefail

path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
group_vars_file="$path/group_vars/all.yml"
capath="${CAPATH:-/opt/.certs}"
ansible_log_dir="$path/log"
ansible_ssh_dir="${ANSIBLE_SSH_DIR:-$path/.ansible_ssh}"
ansible_container_name="ansible_sulibao"

function read_yaml_value() {
  local key="$1"
  local file="$2"
  local default_value="${3:-}"
  local value

  value="$(awk -v key="$key" '
    $0 ~ "^" key ":[[:space:]]*" {
      sub("^" key ":[[:space:]]*", "")
      sub(/\r$/, "")
      if (substr($0, 1, 1) == "\"" || substr($0, 1, 1) == "\047") {
        quote = substr($0, 1, 1)
        rest = substr($0, 2)
        pos = index(rest, quote)
        if (pos > 0) {
          print substr(rest, 1, pos - 1)
        } else {
          print rest
        }
        exit
      }
      sub(/[[:space:]]+#.*$/, "")
      sub(/[[:space:]]+$/, "")
      print
      exit
    }
  ' "$file" 2>/dev/null || true)"

  if [ -n "$value" ]; then
    printf '%s' "$value"
  else
    printf '%s' "$default_value"
  fi
}

docker_data="${DOCKER_DATA_DIR:-$(read_yaml_value docker_data_dir "$group_vars_file" "/app/docker_data")}"
ssh_pass="${SSH_PASS:-$(read_yaml_value ssh_pass "$group_vars_file" "")}"
install_exporters="${INSTALL_EXPORTERS:-$(read_yaml_value installExporters "$group_vars_file" "false")}"
docker_version="${DOCKER_VERSION:-$(read_yaml_value docker_version "$group_vars_file" "27.2.0")}"
docker_package_url_x86="${DOCKER_PACKAGE_URL_X86:-$(read_yaml_value docker_package_url_x86 "$group_vars_file" "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/amd/docker-27.2.0.tgz")}"
docker_package_url_arm="${DOCKER_PACKAGE_URL_ARM:-$(read_yaml_value docker_package_url_arm "$group_vars_file" "https://sulibao.oss-cn-chengdu.aliyuncs.com/docker/arm/docker-27.2.0.tgz")}"
docker_package_sha256_x86="${DOCKER_PACKAGE_SHA256_X86:-$(read_yaml_value docker_package_sha256_x86 "$group_vars_file" "")}"
docker_package_sha256_arm="${DOCKER_PACKAGE_SHA256_ARM:-$(read_yaml_value docker_package_sha256_arm "$group_vars_file" "")}"
manage_firewall="${MANAGE_FIREWALL:-$(read_yaml_value manage_firewall "$group_vars_file" "true")}"
ansible_image_url="${ANSIBLE_IMAGE:-registry.cn-chengdu.aliyuncs.com/su03/ansible:latest}"

export docker_data

function is_true() {
  case "${1,,}" in
    true|yes|1|on) return 0 ;;
    *) return 1 ;;
  esac
}

function read_package_url() {
  case "$1" in
    x86) printf '%s' "$docker_package_url_x86" ;;
    arm64) printf '%s' "$docker_package_url_arm" ;;
  esac
}

function read_package_sha256() {
  case "$1" in
    x86) printf '%s' "$docker_package_sha256_x86" ;;
    arm64) printf '%s' "$docker_package_sha256_arm" ;;
  esac
}

function package_cache_file() {
  printf '%s/packages/docker/%s/docker-%s.tgz' "$path" "$1" "$docker_version"
}

function role_package_file() {
  printf '%s/roles/docker/files/%s/docker-%s.tgz' "$path" "$1" "$docker_version"
}

function validate_docker_package() {
  tar -tzf "$1" >/dev/null 2>&1
}

function download_docker_package() {
  local arch="$1"
  local url
  local dest
  local sha

  url="$(read_package_url "$arch")"
  dest="$(package_cache_file "$arch")"

  if [ -f "$dest" ] && ! validate_docker_package "$dest"; then
    echo "The file $dest is invalid, removing it."
    rm -f "$dest"
  fi

  if [ -f "$dest" ]; then
    echo "The file $dest already exists, skip download."
  else
    if ! command -v curl >/dev/null 2>&1; then
      echo "curl is required to download the Docker package." >&2
      return 1
    fi
    mkdir -p "$(dirname "$dest")"
    echo "Downloading $url"
    if ! curl -fL --retry 3 --connect-timeout 15 -C - -o "$dest" "$url"; then
      rm -f "$dest"
      echo "Failed to download the file." >&2
      return 1
    fi
    if ! validate_docker_package "$dest"; then
      rm -f "$dest"
      echo "The downloaded Docker package is invalid." >&2
      return 1
    fi
    echo "The file downloaded successfully."
  fi

  sha="$(read_package_sha256 "$arch")"
  if [ -n "$sha" ]; then
    if ! echo "${sha}  ${dest}" | sha256sum -c -; then
      echo "Checksum verification failed for $dest" >&2
      return 1
    fi
  fi
}

function detect_arch() {
  if [ -f /etc/redhat-release ]; then
    OS="RedHat"
  elif [ -f /etc/kylin-release ]; then
    OS="kylin"
  else
    OS="Unknown"
    echo "Unknow linux distribution."
  fi

  case "$(uname -m)" in
    x86_64|amd64)
      ARCH="x86"
      echo -e "Detected Operating System: ${OS}, Architecture：X86"
      ;;
    aarch64|arm64)
      ARCH="arm64"
      echo -e "Detected Operating System: ${OS}, Architecture: ARM64"
      ;;
    *)
      echo -e "Unsupported architecture detected: $(uname -m)" >&2
      exit 1
      ;;
  esac
}

function get_arch_package() {
  download_docker_package "$ARCH"
}

function stage_package_for_role() {
  local arch="$1"
  local src
  local dest

  src="$(package_cache_file "$arch")"
  dest="$(role_package_file "$arch")"
  if [ ! -f "$src" ]; then
    return 0
  fi

  mkdir -p "$(dirname "$dest")"
  if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
    echo "The file $dest already exists and is up to date, skip copy."
  else
    cp -v -f "$src" "$dest"
  fi
}

function check_docker() {
  echo "Make sure docker is installed and running."
  if ! command -v docker >/dev/null 2>&1; then
    echo "docker not find."
    create_docker_group_and_user
    install_docker
    return
  fi

  echo "docker exists."
  if systemctl is-active --quiet docker; then
    echo "docker is running."
    return
  fi

  if [ ! -f /usr/lib/systemd/system/docker.service ] && [ ! -f /etc/systemd/system/docker.service ]; then
    echo "docker service unit not found, will install docker."
    create_docker_group_and_user
    install_docker
    return
  fi

  echo "docker is not running. Starting docker without overwriting its configuration."
  if ! getent group docker >/dev/null 2>&1; then
    groupadd docker
  fi
  if ! systemctl start docker; then
    echo "Failed to start the existing docker service. Please check: systemctl status docker / journalctl -u docker" >&2
    exit 1
  fi
  echo "docker is running."
}

function check_docker_compose() {
  if ! command -v docker-compose >/dev/null 2>&1; then
    echo "docker-compose not find."
    install_docker_compose
  else
    echo "docker-compose exist."
  fi
}

function create_docker_group_and_user() {
  if ! getent group docker >/dev/null 2>&1; then
    groupadd docker
    echo "docker group created successfully."
  else
    echo "docker group already exists."
  fi
  if ! id -u docker >/dev/null 2>&1; then
    useradd -m -s /bin/bash -g docker docker
    echo "docker user has been created and added to docker group."
  else
    echo "docker user already exists."
  fi
}

function install_docker() {
  echo "Installing docker."
  get_arch_package
  stage_package_for_role "$ARCH"

  local package
  package="$(package_cache_file "$ARCH")"
  tar -xzf "$package" -C /usr/bin/ --strip-components=1
  cp -v -f "$path/packages/docker/docker.service" /usr/lib/systemd/system/
  mkdir -p /etc/docker

  if command -v envsubst >/dev/null 2>&1; then
    envsubst '$docker_data' < "$path/packages/docker/daemon.json" > /etc/docker/daemon.json
  else
    local escaped_docker_data
    escaped_docker_data="$(printf '%s' "$docker_data" | sed 's/[\\&|]/\\&/g')"
    sed "s|\$docker_data|${escaped_docker_data}|g" "$path/packages/docker/daemon.json" > /etc/docker/daemon.json
  fi

  if is_true "$manage_firewall"; then
    systemctl stop firewalld >/dev/null 2>&1 || true
    systemctl disable firewalld >/dev/null 2>&1 || true
  fi

  systemctl daemon-reload
  systemctl enable docker.service
  systemctl restart docker || true

  local max_second=60
  local started=false
  local i
  for i in $(seq 1 "$max_second"); do
    if systemctl is-active --quiet docker; then
      started=true
      break
    fi
    sleep 1
  done

  if [ "$started" != "true" ]; then
    echo "Failed to start the docker server, please check the docker start log." >&2
    exit 1
  fi
  echo "Docker has started successfully and the installation is complete."
}

function install_docker_compose() {
  echo "Installing docker-compose."

  local package
  case "$ARCH" in
    x86)
      package="$path/packages/docker-compose/x86/docker-compose-linux-x86_64"
      ;;
    arm64)
      package="$path/packages/docker-compose/arm64/docker-compose-linux-aarch64"
      ;;
    *)
      echo "Unsupported architecture detected: $ARCH" >&2
      exit 1
      ;;
  esac

  if [ ! -f "$package" ]; then
    echo "docker-compose package not found: $package" >&2
    exit 1
  fi

  cp -v -f "$package" /usr/local/bin/docker-compose
  chmod 0755 /usr/local/bin/docker-compose
}

function container_exists() {
  docker inspect "$ansible_container_name" >/dev/null 2>&1
}

function ensure_ansible() {
  echo -e "Checking the status of the ansible."
  mkdir -p "$ansible_log_dir" "$ansible_ssh_dir"
  chmod 700 "$ansible_ssh_dir"

  if ! container_exists; then
    echo -e "Ansible is not running, will run."
    run_ansible
  else
    local mounted_ssh_dir
    mounted_ssh_dir="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/root/.ssh"}}{{.Source}}{{end}}{{end}}' "$ansible_container_name" 2>/dev/null || true)"
    if [ "$mounted_ssh_dir" != "$ansible_ssh_dir" ]; then
      echo -e "Ansible container configuration changed, recreating."
      docker rm -f "$ansible_container_name" >/dev/null
      run_ansible
    else
      echo -e "Ansible is running, will restart."
      docker restart "$ansible_container_name" >/dev/null
    fi
  fi

  local ready=false
  local i
  for i in $(seq 1 30); do
    if [ "$(docker inspect --format '{{.State.Running}}' "$ansible_container_name" 2>/dev/null || true)" = "true" ]; then
      ready=true
      break
    fi
    sleep 1
  done
  if [ "$ready" != "true" ]; then
    echo "Ansible container failed to start." >&2
    exit 1
  fi
}

function run_ansible() {
  echo -e "Installing Ansible container."
  local -a docker_args=(
    run --name "$ansible_container_name"
    --label managed-by=ansible-docker-setup
    --network=host
    --workdir "$path"
    -d
    -e LANG=C.UTF-8
  )
  if [ -n "$ssh_pass" ]; then
    docker_args+=(-e "ssh_password=$ssh_pass")
  fi
  docker_args+=(
    --restart=always
    -v /etc/localtime:/etc/localtime:ro
    -v "$ansible_ssh_dir:/root/.ssh"
    -v "$path:$path"
    -v "$capath:$capath"
    "$ansible_image_url"
    sleep 31536000
  )

  docker "${docker_args[@]}" >/dev/null
  echo -e "Installed Ansible container."
}

function create_ssh_key() {
  echo -e "Creating sshkey."
  docker exec -i "$ansible_container_name" /bin/sh -c '
    if [ ! -f ~/.ssh/id_rsa_ansible ] || [ ! -f ~/.ssh/id_rsa_ansible.pub ]; then
      rm -f ~/.ssh/id_rsa_ansible ~/.ssh/id_rsa_ansible.pub
      ssh-keygen -t rsa -N "" -C "deploy@ansible" -f ~/.ssh/id_rsa_ansible -q
    fi
  '
  echo -e "\nCreated sshkey."
}

function copy_ssh_key() {
  echo -e "Copying sshkey."
  if [ -z "$ssh_pass" ]; then
    echo "ssh_pass is empty. Set ssh_pass in group_vars/all.yml or export SSH_PASS." >&2
    exit 1
  fi

  mkdir -p "$ansible_log_dir"
  local vars_file
  vars_file="$(mktemp "$ansible_log_dir/ssh-vars.XXXXXX")"
  chmod 600 "$vars_file"
  local escaped_ssh_pass="${ssh_pass//\'/\'\'}"
  printf "ansible_ssh_pass: '%s'\n" "$escaped_ssh_pass" > "$vars_file"
  printf "ansible_password: '%s'\n" "$escaped_ssh_pass" >> "$vars_file"

  local rc=0
  docker exec -i -w "$path" "$ansible_container_name" ansible-playbook ssh-access.yml -e "@$vars_file" || rc=$?
  rm -f "$vars_file"
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  echo -e "\nCopied sshkey."
}

function install_docker_slave() {
  echo -e "Installing docker for other nodes."
  get_arch_package
  stage_package_for_role "$ARCH"

  local other_arch
  for other_arch in x86 arm64; do
    if [ "$other_arch" != "$ARCH" ] && [ -f "$(package_cache_file "$other_arch")" ] && validate_docker_package "$(package_cache_file "$other_arch")"; then
      stage_package_for_role "$other_arch"
    fi
  done

  docker exec -i -w "$path" "$ansible_container_name" ansible-playbook ./docker.yml
  echo -e "\nInstalled docker for other nodes."
}

function exporter_outside() {
  echo -e "Installing outside node_exporter."
  docker exec -i -w "$path" "$ansible_container_name" ansible-playbook ./other-exporter.yml
  echo -e "\nInstalled outside node_exporter."
}

function install_other_exporter() {
  echo -e "Installing exporter for other nodes."
  install_docker_slave
  exporter_outside
}

function ensure_targets() {
  echo -e "Generating prometheus targets."
  docker exec -i -w "$path" "$ansible_container_name" ansible-playbook ./targets.yml
  echo -e "Generated prometheus targets."
}

function install_monitor() {
  echo "Installing monitor with docker-compose."
  ensure_targets
  if [ ! -f "$path/docker-compose.yml" ]; then
    echo "docker-compose.yml file for monitor is not exists, please check the file." >&2
    exit 1
  fi
  (cd "$path" && docker-compose -f docker-compose.yml up -d)
  echo "Installed monitor system."
}

function main() {
  if [ "$(id -u)" -ne 0 ]; then
    echo "This script must be run as root." >&2
    exit 1
  fi

  detect_arch
  check_docker
  check_docker_compose
  ensure_ansible

  if is_true "$install_exporters"; then
    create_ssh_key
    copy_ssh_key
    install_other_exporter
  fi

  install_monitor
}

main "$@"
