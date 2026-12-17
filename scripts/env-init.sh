#!/usr/bin/env bash
# =====================================================================
# env-init.sh —— 阶段 2：Linux 基础环境（每台节点都执行）
#   1) 切换清华 apt 源        2) 装 OpenJDK 8 / chrony / 工具
#   3) 写 /etc/hosts          4) 配 chrony 时间同步
# 用法：./env-init.sh            （在 master 上执行会带下发给 slave1/slave2 的循环）
#      ./env-init.sh --local     （只处理本机）
# 幂等：可重复执行
# =====================================================================
set -euo pipefail

MIRROR="https://mirrors.tuna.tsinghua.edu.cn"
HOSTS_LINES="192.168.10.10 master
192.168.10.11 slave1
192.168.10.12 slave2"

log() { echo "[env-init] $*"; }

apply_local() {
  local role="$1"   # master | slave

  # ---------- 1) apt 源 ----------
  if ! grep -q "mirrors.tuna.tsinghua.edu.cn" /etc/apt/sources.list; then
    sudo cp -n /etc/apt/sources.list /etc/apt/sources.list.bak || true
    sudo sed -i "s|http://archive.ubuntu.com|${MIRROR}|g; s|http://security.ubuntu.com|${MIRROR}|g" /etc/apt/sources.list
    log "apt 源已切换为清华镜像"
  fi
  sudo apt-get update -qq

  # ---------- 2) 软件包 ----------
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      openjdk-8-jdk chrony net-tools curl rsync vim lsof sshpass >/dev/null
  log "openjdk-8 / chrony / 工具安装完成：$(java -version 2>&1 | head -1)"

  # ---------- 3) /etc/hosts ----------
  if ! grep -q "192.168.10.10 master" /etc/hosts; then
    echo "$HOSTS_LINES" | sudo tee -a /etc/hosts >/dev/null
    log "/etc/hosts 已追加集群解析"
  fi

  # ---------- 4) 时间同步 ----------
  # master 作为内网 NTP 源，slave 指向 master
  if [ "$role" = "master" ]; then
    sudo sed -i '/^server /d;/^pool /d' /etc/chrony/chrony.conf
    sudo tee -a /etc/chrony/chrony.conf >/dev/null <<'EOF'
# 集群内网 NTP 源（master）
server ntp.aliyun.com iburst
allow 192.168.10.0/24
local stratum 10
EOF
  else
    sudo sed -i '/^server /d;/^pool /d' /etc/chrony/chrony.conf
    sudo tee -a /etc/chrony/chrony.conf >/dev/null <<'EOF'
# slave 节点指向集群 master 做时间同步
server 192.168.10.10 iburst
EOF
  fi
  sudo systemctl enable --now chrony >/dev/null 2>&1 || sudo systemctl restart chrony
  sudo systemctl restart chrony

  log "本机完成：$(hostname) $(hostname -I)"
}

case "${1:-all}" in
  --local) apply_local "${2:-slave}" ;;
  *)
    # 在 master 上执行：本机 + 分发到两台 slave
    apply_local master
    for h in slave1 slave2; do
      log "===== 处理 $h ====="
      scp -q -o StrictHostKeyChecking=no "$0" "$h:/tmp/env-init.sh"
      ssh -o StrictHostKeyChecking=no "$h" "bash /tmp/env-init.sh --local slave"
    done
    ;;
esac
