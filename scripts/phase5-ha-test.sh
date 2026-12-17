#!/usr/bin/env bash
# =====================================================================
# phase5-ha-test.sh —— 阶段 5：NameNode 自动故障切换验证
#   ① HA 初始状态（Active/Standby）  ② 通过 mycluster 逻辑名读写 HDFS
#   ③ 停掉 Active 的 NameNode        ④ 观察 Standby 自动升为 Active
#   ⑤ 抓 ZKFC/NameNode 日志 failover 关键字  ⑥ 恢复原节点为 Standby
# 危险操作：③ 只是停止进程，元数据与数据仍在 JournalNode/DataNode 上；
#           恢复方式为重新启动该 NameNode（自动以 Standby 身份加入）。
# 用法：./phase5-ha-test.sh
# =====================================================================
set -uo pipefail
. /etc/profile.d/hadoop.sh
EV=/home/hadoop/evidence
mkdir -p "$EV"

echo "=========== ① HA 初始状态 ==========="
hdfs haadmin -getAllServiceState | tee "$EV/40-ha-initial-state.log"
ACTIVE=$(hdfs haadmin -getAllServiceState | awk '$2=="active"{print $1}' | cut -d: -f1)
STANDBY=$(hdfs haadmin -getAllServiceState | awk '$2=="standby"{print $1}' | cut -d: -f1)
echo "当前 Active = $ACTIVE ；Standby = $STANDBY"

echo
echo "=========== ② 通过逻辑名 mycluster 读写 ==========="
hdfs dfs -mkdir -p /ha
printf 'ha cluster test\nline2 hdfs mycluster\nline3 journalnode zkfc\n' > /tmp/ha-test.txt
hdfs dfs -put -f /tmp/ha-test.txt /ha/ha-test.txt
hdfs dfs -ls hdfs://mycluster/ha | tee "$EV/41-ha-write.log"
hdfs dfs -cat hdfs://mycluster/ha/ha-test.txt | tee -a "$EV/41-ha-write.log"

echo
echo "=========== ③ 在 Active 节点($ACTIVE)停止 NameNode ==========="
ssh -o StrictHostKeyChecking=no "$ACTIVE" ". /etc/profile.d/hadoop.sh; hdfs --daemon stop namenode" 2>&1 | tee "$EV/42-stop-active-nn.log"
echo "---- $ACTIVE 剩余进程 ----"
ssh -o StrictHostKeyChecking=no "$ACTIVE" "jps | grep -v Jps" | tee -a "$EV/42-stop-active-nn.log"

echo
echo "=========== ④ 等待 ZKFC 自动切换（15s）后查看状态 ==========="
sleep 15
hdfs haadmin -getAllServiceState | tee "$EV/43-ha-after-failover.log"

echo
echo "---- 切换后仍能读取数据（客户端无感） ----"
hdfs dfs -cat hdfs://mycluster/ha/ha-test.txt | tee -a "$EV/43-ha-after-failover.log"
echo "---- 新 Active 的 Web 端口检查 ----"
NEW_ACTIVE=$(hdfs haadmin -getAllServiceState | awk '$2=="active"{print $1}' | cut -d: -f1)
echo "新 Active = $NEW_ACTIVE"

echo
echo "=========== ⑤ ZKFC / NameNode 日志中的 failover 记录 ==========="
for h in master slave1; do
  echo "---- $h ZKFC 日志 ----"
  ssh -o StrictHostKeyChecking=no "$h" "grep -iE 'failover|Become active|Successfully transitioned|Trying to make|fencing' /opt/hadoop/logs/hadoop-hadoop-zkfc-$h.log 2>/dev/null | tail -8"
done | tee "$EV/44-zkfc-failover-log.log"

echo
echo "=========== ⑥ 恢复原 Active 节点为 Standby ==========="
ssh -o StrictHostKeyChecking=no "$ACTIVE" ". /etc/profile.d/hadoop.sh; hdfs --daemon start namenode; hdfs --daemon start zkfc" 2>&1 | tail -2 | tee "$EV/45-recover-nn.log"
sleep 20
hdfs haadmin -getAllServiceState | tee -a "$EV/45-recover-nn.log"
echo
echo "---- 进程矩阵 ----"
"$(dirname "$0")/status.sh" | tee -a "$EV/45-recover-nn.log"
