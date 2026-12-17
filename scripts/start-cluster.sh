#!/usr/bin/env bash
# =====================================================================
# start-cluster.sh —— 启动集群（按模式区分启动顺序）
#   base : start-dfs.sh -> start-yarn.sh
#   ha   : ZooKeeper -> JournalNode -> start-dfs.sh(NN/ZKFC/DN) -> start-yarn.sh
# 用法：./start-cluster.sh base|ha
# =====================================================================
set -euo pipefail

MODE=${1:-base}
NODES=${NODES:-"slave1 slave2"}
. /etc/profile.d/hadoop.sh

log() { echo "[start] $*"; }

if [ "$MODE" = "ha" ]; then
  log "1) 启动 ZooKeeper（三节点）"
  for h in master $NODES; do
    ssh -o StrictHostKeyChecking=no "$h" "sudo -u hadoop ZOOKEEPER_HOME=/opt/zookeeper /opt/zookeeper/bin/zkServer.sh start" || true
  done
  sleep 3

  log "2) 启动 JournalNode（三节点）"
  for h in master $NODES; do
    ssh -o StrictHostKeyChecking=no "$h" "hdfs --daemon start journalnode"
  done
  sleep 5
fi

log "3) 启动 HDFS"
start-dfs.sh

log "4) 启动 YARN"
start-yarn.sh

log "5) 进程状态"
for h in master $NODES; do
  echo "---- $h ----"
  ssh -o StrictHostKeyChecking=no "$h" "jps | grep -v Jps | sort -k2"
done

if [ "$MODE" = "ha" ]; then
  echo "---- NameNode HA 状态 ----"
  hdfs haadmin -getAllServiceState
fi
