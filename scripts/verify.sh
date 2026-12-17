#!/usr/bin/env bash
# =====================================================================
# verify.sh —— 集群健康检查清单（可反复执行，输出即“验证证据”）
# 用法：./verify.sh [base|ha]
# =====================================================================
set -uo pipefail

MODE=${1:-base}
NODES=${NODES:-"slave1 slave2"}
. /etc/profile.d/hadoop.sh

echo "=========== 1. 进程矩阵 (jps) ==========="
for h in master $NODES; do
  printf "%-8s : %s\n" "$h" "$(ssh -o StrictHostKeyChecking=no $h 'jps | grep -v Jps | awk "{print \$2}" | paste -sd,')"
done

echo
echo "=========== 2. HDFS 概览 (dfsadmin -report) ==========="
hdfs dfsadmin -report 2>/dev/null | grep -E "Live datanodes|Configured Capacity|DFS Used|Under replicated|Missing blocks|Name:" | head -12

echo
echo "=========== 3. YARN 节点 ==========="
yarn node -list 2>/dev/null | grep -E "Total Nodes|Node-Id|RUNNING" | head -6

echo
echo "=========== 4. 三副本文件校验 (fsck) ==========="
TARGET=${FSCHECK_FILE:-/test/test.txt}
if hdfs dfs -test -e "$TARGET" 2>/dev/null; then
  hdfs fsck "$TARGET" -files -blocks -locations | grep -vE "^$"
else
  echo "（$TARGET 还不存在，跳过；可先执行 hdfs dfs -put 上传测试文件）"
fi

echo
echo "=========== 5. Web UI 可达性 ==========="
for u in "http://master:9870" "http://slave1:9870" "http://master:8088"; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$u" || echo "ERR")
  printf "%-26s -> HTTP %s\n" "$u" "$code"
done

if [ "$MODE" = "ha" ]; then
  echo
  echo "=========== 6. NameNode HA 状态 ==========="
  hdfs haadmin -getAllServiceState
fi
