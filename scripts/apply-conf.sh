#!/usr/bin/env bash
# =====================================================================
# apply-conf.sh —— 安装配置档案（base / ha）并同步到全部节点
#   base : 单 NameNode（hdfs://master:8020）
#   ha   : QJM 双 NameNode + ZKFC（hdfs://mycluster）
# 用法：./apply-conf.sh base|ha
# =====================================================================
set -euo pipefail

MODE=${1:-base}
NODES=${NODES:-"slave1 slave2"}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/conf/hadoop/$MODE"
DST=/opt/hadoop/etc/hadoop

[ -d "$SRC" ] || { echo "未知配置档案：$MODE"; exit 1; }

log() { echo "[apply-conf] $*"; }

log "安装 $MODE 配置到 $DST"
for f in core-site.xml hdfs-site.xml mapred-site.xml yarn-site.xml hadoop-env.sh workers; do
  install -m 644 "$SRC/$f" "$DST/$f"
done

# 数据目录 + 属主
mkdir -p /opt/hadoop/data/{tmp,dfs/name,dfs/data,journal}
chmod +x "$DST"/*.sh

# 同步整个 conf 目录到 slave（保留 log4j.properties 等原始模板文件，不加 --delete）
for h in $NODES; do
  rsync -a -e "ssh -o StrictHostKeyChecking=no" \
    "$DST/" "$h:$DST/" >/dev/null
  ssh -o StrictHostKeyChecking=no "$h" "sudo mkdir -p /opt/hadoop/data/{tmp,dfs/name,dfs/data,journal} && sudo chown -R hadoop:hadoop /opt/hadoop && chmod +x $DST/*.sh"
  log "已同步配置到 $h"
done

log "当前生效配置：$(grep -o '<value>[^<]*</value>' "$DST/core-site.xml" | head -1)"
