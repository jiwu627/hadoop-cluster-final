#!/usr/bin/env bash
# =====================================================================
# ha-init.sh —— 阶段 5：把基础集群升级为 QJM 高可用集群
#   0) 停掉残留的 NN/ZKFC/JN   1) 清理旧元数据
#   2) 启动三台 JournalNode     3) 校验 JN
#   4) master 格式化 nn1        5) 启动 nn1 供 bootstrap
#   6) slave1 bootstrapStandby  7) zkfc -formatZK
#   8) start-dfs.sh（NN + ZKFC + DN）
# 危险操作：第 1 步会删除 /opt/hadoop/data/dfs 与 journal 目录内的数据，
#           仅用于实验环境重建；生产环境不可直接执行。
# 用法：./ha-init.sh
# =====================================================================
set -uo pipefail

NODES=${NODES:-"slave1 slave2"}
. /etc/profile.d/hadoop.sh

log() { echo "[ha-init] $*"; }

log "0) 停止残留的 HDFS 守护进程（NN / ZKFC / JN）"
for h in master $NODES; do
  ssh -o StrictHostKeyChecking=no "$h" ". /etc/profile.d/hadoop.sh; hdfs --daemon stop zkfc >/dev/null 2>&1; hdfs --daemon stop namenode >/dev/null 2>&1; hdfs --daemon stop journalnode >/dev/null 2>&1; true"
done
sleep 3

log "1) 清理旧元数据（单 NN 时代的数据目录 / journal 目录）"
for h in master $NODES; do
  ssh -o StrictHostKeyChecking=no "$h" "sudo rm -rf /opt/hadoop/data/dfs/name/* /opt/hadoop/data/dfs/data/* /opt/hadoop/data/journal/* && sudo chown -R hadoop:hadoop /opt/hadoop/data"
done

log "2) 启动三台 JournalNode"
for h in master $NODES; do
  ssh -o StrictHostKeyChecking=no "$h" ". /etc/profile.d/hadoop.sh; hdfs --daemon start journalnode 2>&1 | tail -1 || true"
done
sleep 6

log "3) 校验 JournalNode 进程"
for h in master $NODES; do
  printf '   %-8s : %s\n' "$h" "$(ssh -o StrictHostKeyChecking=no "$h" 'jps | grep -c JournalNode')"
done

log "4) 在 master 上格式化 nn1（首个写入 JournalNode 的 edits）"
hdfs namenode -format -force -nonInteractive -clusterId mycluster 2>&1 | grep -E "Formatting|successfully formatted|clusterId|Storage directory" | head -6

log "5) 启动 master 的 NameNode（供 nn2 bootstrap 拉取元数据）"
hdfs --daemon start namenode
sleep 10

log "6) 在 slave1 上执行 bootstrapStandby 同步 nn2"
ssh -o StrictHostKeyChecking=no slave1 ". /etc/profile.d/hadoop.sh; hdfs namenode -bootstrapStandby -force" 2>&1 | grep -E "bootstrap|Successfully|Storage directory|Exception" | head -6

log "7) 格式化 ZooKeeper 中的 HA 状态（ZKFC 选举根节点）"
hdfs zkfc -formatZK -force 2>&1 | tail -2

log "8) 启动 HDFS（两台 NN + 两台 ZKFC + 三台 DN）"
start-dfs.sh 2>&1 | grep -vE "WARNING: HADOOP_NAMENODE_OPTS"

sleep 12
log "9) 当前 NameNode HA 状态"
hdfs haadmin -getAllServiceState
