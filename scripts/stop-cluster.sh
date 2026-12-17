#!/usr/bin/env bash
# =====================================================================
# stop-cluster.sh —— 停止集群（顺序与启动相反）
# 用法：./stop-cluster.sh base|ha
# =====================================================================
set -euo pipefail

MODE=${1:-base}
NODES=${NODES:-"slave1 slave2"}
. /etc/profile.d/hadoop.sh

log() { echo "[stop] $*"; }

log "1) 停止 YARN"
stop-yarn.sh || true

log "2) 停止 HDFS"
stop-dfs.sh || true

if [ "$MODE" = "ha" ]; then
  log "3) 停止 JournalNode"
  for h in master $NODES; do
    ssh -o StrictHostKeyChecking=no "$h" "hdfs --daemon stop journalnode" || true
  done
  log "4) 停止 ZooKeeper"
  for h in master $NODES; do
    ssh -o StrictHostKeyChecking=no "$h" "sudo -u hadoop ZOOKEEPER_HOME=/opt/zookeeper /opt/zookeeper/bin/zkServer.sh stop" || true
  done
fi

log "剩余 Java 进程"
for h in master $NODES; do
  echo "---- $h ----"
  ssh -o StrictHostKeyChecking=no "$h" "jps | grep -v Jps || true"
done
