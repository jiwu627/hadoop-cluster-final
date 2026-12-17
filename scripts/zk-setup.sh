#!/usr/bin/env bash
# =====================================================================
# zk-setup.sh —— 阶段 5：三节点 ZooKeeper 3.8.4 集群（1 leader + 2 follower）
#   myid 约定：master=1  slave1=2  slave2=3（与 zoo.cfg 的 server.N 对应）
# 用法：./zk-setup.sh            安装并启动
#      ./zk-setup.sh status     只看状态
# =====================================================================
set -uo pipefail
. /etc/profile.d/hadoop.sh
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ZK=/opt/zookeeper
export ZK_SERVER_HEAP=${ZK_SERVER_HEAP:-256}
JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export JAVA_HOME

log() { echo "[zk] $*"; }

install_and_start() {
  local i=1
  for h in master slave1 slave2; do
    log "配置 $h (myid=$i)"
    scp -q -o StrictHostKeyChecking=no "$ROOT/conf/zookeeper/zoo.cfg" "$h:/tmp/zoo.cfg"
    ssh -o StrictHostKeyChecking=no "$h" "
      sudo mkdir -p $ZK/data $ZK/logs && sudo chown -R hadoop:hadoop $ZK
      cp /tmp/zoo.cfg $ZK/conf/zoo.cfg
      echo $i > $ZK/data/myid
      ZOOKEEPER_HOME=$ZK JAVA_HOME=$JAVA_HOME $ZK/bin/zkServer.sh start 2>&1 | tail -1
    "
    i=$((i+1))
  done
  sleep 8
  show_status
}

show_status() {
  for h in master slave1 slave2; do
    printf '%-8s : ' "$h"
    ssh -o StrictHostKeyChecking=no "$h" "ZOOKEEPER_HOME=$ZK JAVA_HOME=$JAVA_HOME $ZK/bin/zkServer.sh status 2>&1 | grep -E 'Mode|not running' | tr -d '\n'"
    echo
  done
}

case "${1:-install}" in
  status) show_status ;;
  *) install_and_start ;;
esac
