#!/usr/bin/env bash
# =====================================================================
# ha-upgrade.sh —— 阶段 5：从「基础单 NameNode 集群」升级为「QJM 高可用集群」
#   顺序：停基础集群 -> 下发 HA 配置 -> 初始化 HA 元数据 -> 启动 HA -> 启动 YARN
# 危险操作提示：ha-init.sh 会清空 /opt/hadoop/data/dfs 与 journal 目录（HDFS 数据丢失），
#               仅用于实验环境重建；生产升级必须先备份元数据并评估。
# 用法：./ha-upgrade.sh
# =====================================================================
set -uo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
. /etc/profile.d/hadoop.sh

echo "=========== 1) 停止基础集群 ==========="
"$ROOT/stop-cluster.sh" base

echo
echo "=========== 2) 下发 HA 配置 ==========="
"$ROOT/apply-conf.sh" ha

echo
echo "=========== 3) 初始化 HA 元数据（JN / format / bootstrapStandby / formatZK） ==========="
"$ROOT/ha-init.sh" 2>&1 | tee /home/hadoop/evidence/30-ha-init.log

echo
echo "=========== 4) 启动 YARN ==========="
start-yarn.sh

sleep 10
echo
echo "=========== 5) 集群状态 ==========="
"$ROOT/status.sh"
echo
hdfs haadmin -getAllServiceState
