#!/usr/bin/env bash
# =====================================================================
# phase4-ops.sh —— 阶段 4：基础运维验证
#   ① 故障前三副本基线 ② slave1 停 DataNode ③ 观察 Dead / Under-replicated
#   ④ 恢复 DataNode ⑤ 元数据 fsimage / edits 说明
# 危险操作：停止 DataNode 只影响该节点上的副本，不影响其他节点数据；
#           恢复方式为重新启动进程（不改元数据、不删数据）。
# 用法：./phase4-ops.sh
# =====================================================================
set -uo pipefail
. /etc/profile.d/hadoop.sh
EV=/home/hadoop/evidence
mkdir -p "$EV"
FILE=/test/test.txt

echo "=========== ① 故障前：三副本基线 ==========="
hdfs dfsadmin -report 2>/dev/null | grep -E "^Live datanodes|^Dead datanodes" | tee "$EV/20-before-live-dead.log"
hdfs fsck "$FILE" -files -blocks -locations 2>/dev/null | grep -E "Live_repl|Status:|Average block replication" | tee -a "$EV/20-before-live-dead.log"

echo
echo "=========== ② 在 slave1 上停止 DataNode ==========="
ssh -o StrictHostKeyChecking=no slave1 ". /etc/profile.d/hadoop.sh; hdfs --daemon stop datanode" 2>&1 | tee "$EV/21-stop-datanode-slave1.log"
ssh -o StrictHostKeyChecking=no slave1 "jps | grep -v Jps" | tee -a "$EV/21-stop-datanode-slave1.log"

echo
echo "=========== ③ 等待 NameNode 判定 Dead（约 30s）并观察 ==========="
sleep 40
hdfs dfsadmin -report 2>/dev/null | grep -E "^Live datanodes|^Dead datanodes|^Name: 192|^Hostname" | tee "$EV/22-datanode-dead-report.log"
echo "----- 副本状态 -----"
hdfs fsck "$FILE" -files -blocks -locations 2>/dev/null | grep -E "Live_repl|Under-replicated|Status:|Missing replicas" | tee -a "$EV/22-datanode-dead-report.log"

echo
echo "=========== ④ 恢复 slave1 的 DataNode ==========="
ssh -o StrictHostKeyChecking=no slave1 ". /etc/profile.d/hadoop.sh; hdfs --daemon start datanode" 2>&1 | tee "$EV/23-restart-datanode.log"
sleep 25
hdfs dfsadmin -report 2>/dev/null | grep -E "^Live datanodes|^Dead datanodes" | tee -a "$EV/23-restart-datanode.log"
echo "----- 副本恢复 -----"
hdfs fsck "$FILE" -files -blocks -locations 2>/dev/null | grep -E "Live_repl|Status:|Average block replication|Under-replicated" | tee -a "$EV/23-restart-datanode.log"

echo
echo "=========== ⑤ NameNode 元数据目录（fsimage 全量镜像 / edits 增量日志） ==========="
ls -lh /opt/hadoop/data/dfs/name/current/ | tee "$EV/24-fsimage-edits.log"
