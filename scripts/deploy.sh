#!/usr/bin/env bash
# =====================================================================
# deploy.sh —— 一键部署入口（参数化、按阶段可单独执行）
#
#   ./deploy.sh env        # 阶段2：三节点基础环境（apt/chrony/hosts/JDK8）
#   ./deploy.sh binary     # 阶段2：master 下载安装 Hadoop 3.3.6 + ZooKeeper 3.8.4
#   ./deploy.sh distribute # 同步安装目录到 slave1/slave2
#   ./deploy.sh conf:base  # 阶段3：下发基础（非 HA）配置
#   ./deploy.sh conf:ha    # 阶段5：下发 HA 配置
#   ./deploy.sh start:base # 启动基础集群
#   ./deploy.sh start:ha   # 启动 HA 集群
#   ./deploy.sh ha-init    # HA 元数据初始化
#   ./deploy.sh verify     # 健康检查
#   ./deploy.sh stop:base  # 停止集群
#
# 变量：NODES="slave1 slave2"（新增节点只需扩这里 + /etc/hosts + 免密）
# =====================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
export NODES=${NODES:-"slave1 slave2"}

case "${1:-help}" in
  env)        "$ROOT/env-init.sh" ;;
  binary)     "$ROOT/install-binary.sh" ;;
  distribute) "$ROOT/distribute.sh" ;;
  conf:base)  "$ROOT/apply-conf.sh" base ;;
  conf:ha)    "$ROOT/apply-conf.sh" ha ;;
  ha-init)    "$ROOT/ha-init.sh" ;;
  start:base) "$ROOT/start-cluster.sh" base ;;
  start:ha)   "$ROOT/start-cluster.sh" ha ;;
  stop:base)  "$ROOT/stop-cluster.sh" base ;;
  stop:ha)    "$ROOT/stop-cluster.sh" ha ;;
  verify)     "$ROOT/verify.sh" "${2:-base}" ;;
  *)
    sed -n '2,26p' "$0"
    ;;
esac
