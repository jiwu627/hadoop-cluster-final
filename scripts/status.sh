#!/usr/bin/env bash
# =====================================================================
# status.sh —— 打印三节点进程矩阵（供截图与验证使用，格式固定）
# 用法：./status.sh
# =====================================================================
. /etc/profile.d/hadoop.sh

printf '%-10s %s\n' "NODE" "DAEMONS"
for h in master slave1 slave2; do
  daemons=$(ssh -o StrictHostKeyChecking=no "$h" 'jps | grep -v Jps | awk "{print \$2}" | sort | paste -sd, -')
  printf '%-10s %s\n' "$h" "$daemons"
done
