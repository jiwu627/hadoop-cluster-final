#!/usr/bin/env bash
# =====================================================================
# phase3-verify.sh —— 阶段 3：HDFS 功能验证（建目录 / 上传 / 读取 / fsck / MapReduce）
# 输出同时写入 evidence/ 目录，便于报告引用
# 用法：./phase3-verify.sh
# =====================================================================
set -uo pipefail
. /etc/profile.d/hadoop.sh
EV=/home/hadoop/evidence
mkdir -p "$EV"

echo "===== 1) NameNode/DataNode 概览 ====="
hdfs dfsadmin -report 2>/dev/null | grep -E "Configured Capacity|DFS Used|Live datanodes|Name:|Hostname|Under replicated|Missing blocks" | tee "$EV/06-dfsadmin-report.log"

echo
echo "===== 2) 创建目录 + 上传测试文件 ====="
cat > /tmp/wordcount-input.txt <<'EOF'
hadoop hdfs mapreduce yarn hdfs
hadoop cluster three nodes journalnode zookeeper
hdfs namenode datanode journalnode zookeeper zkfc
mapreduce yarn resourcemanager nodemanager
hadoop hdfs yarn zookeeper mapreduce
EOF
hdfs dfs -mkdir -p /test
hdfs dfs -put -f /tmp/wordcount-input.txt /test/test.txt
hdfs dfs -ls /test | tee "$EV/08-hdfs-ls.log"

echo
echo "----- cat 校验内容 -----"
hdfs dfs -cat /test/test.txt | tee "$EV/09-hdfs-cat.log"

echo
echo "===== 3) 三副本校验 fsck ====="
hdfs fsck /test/test.txt -files -blocks -locations 2>/dev/null | tee "$EV/10-fsck-3replicas.log"

echo
echo "===== 4) MapReduce WordCount ====="
hdfs dfs -rm -r -f /test/output-wc >/dev/null 2>&1
hadoop jar "$HADOOP_HOME/share/hadoop/mapreduce/hadoop-mapreduce-examples-3.3.6.jar" \
    wordcount /test/test.txt /test/output-wc 2>&1 | tee "$EV/11-mapreduce-wordcount.log" | tail -20

echo
echo "----- 作业输出 -----"
hdfs dfs -cat /test/output-wc/part-r-00000 | tee "$EV/12-wordcount-result.log"
