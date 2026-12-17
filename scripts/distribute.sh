#!/usr/bin/env bash
# =====================================================================
# distribute.sh —— 把 master 上的 Hadoop/ZooKeeper 安装目录、环境变量、
#                  配置文件分发到 slave1 / slave2（参数化：改 NODES 即可扩节点）
# 用法：./distribute.sh
# 幂等：rsync 增量同步，可重复执行
# =====================================================================
set -euo pipefail

NODES=${NODES:-"slave1 slave2"}
REMOTE_USER=${REMOTE_USER:-hadoop}
CONF_SRC=$(cd "$(dirname "$0")/.." && pwd)

log() { echo "[distribute] $*"; }

for h in $NODES; do
  log "===== 同步到 $h ====="

  # 1) profile.d（JAVA_HOME / HADOOP_HOME / PATH）
  scp -q -o StrictHostKeyChecking=no /etc/profile.d/hadoop.sh "$h:/tmp/hadoop.sh"
  ssh -o StrictHostKeyChecking=no "$h" "sudo mv /tmp/hadoop.sh /etc/profile.d/hadoop.sh && sudo chmod 644 /etc/profile.d/hadoop.sh"

  # 2) 安装目录（Hadoop + ZooKeeper），排除 data/logs 目录避免覆盖本地数据
  for d in /opt/hadoop /opt/zookeeper; do
    ssh -o StrictHostKeyChecking=no "$h" "sudo mkdir -p $d && sudo chown -R hadoop:hadoop $d"
    rsync -a --delete --exclude 'data/' --exclude 'logs/' --exclude 'pids/' \
      -e "ssh -o StrictHostKeyChecking=no" "$d/" "$h:$d/"
  done

  # 3) 数据目录
  ssh -o StrictHostKeyChecking=no "$h" "sudo mkdir -p /opt/hadoop/data/{tmp,dfs/name,dfs/data,journal} /opt/hadoop/logs /opt/hadoop/pids /opt/zookeeper/data && sudo chown -R hadoop:hadoop /opt/hadoop /opt/zookeeper"
  log "$h 同步完成"
done

log "全部节点同步完成"
