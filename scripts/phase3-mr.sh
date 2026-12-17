#!/usr/bin/env bash
# =====================================================================
# phase3-mr.sh —— 阶段 3：跑一个真实 WordCount 作业，验证 YARN 调度 + Shuffle
# 用法：./phase3-mr.sh
# =====================================================================
set -uo pipefail
. /etc/profile.d/hadoop.sh
EV=/home/hadoop/evidence
mkdir -p "$EV"

hdfs dfs -rm -r -f /test/output-wc >/dev/null 2>&1

hadoop jar "$HADOOP_HOME/share/hadoop/mapreduce/hadoop-mapreduce-examples-3.3.6.jar" \
    wordcount /test/test.txt /test/output-wc > "$EV/11-mapreduce-wordcount.log" 2>&1

echo "===== 作业概要 ====="
grep -E "Running job|map [0-9]|reduce [0-9]|Job .* (completed|failed)|Job counters|Launched" "$EV/11-mapreduce-wordcount.log" | tail -12

echo
echo "===== 作业输出 part-r-00000 ====="
hdfs dfs -cat /test/output-wc/part-r-00000 | tee "$EV/12-wordcount-result.log"

echo
echo "===== YARN 应用列表 ====="
yarn application -list -appStates ALL 2>/dev/null | head -5 | tee "$EV/13-yarn-apps.log"
