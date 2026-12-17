#!/usr/bin/env bash
# =====================================================================
# install-binary.sh —— 阶段 2/3：在 master 上下载并安装 Hadoop 3.3.6 与 ZooKeeper 3.8.4
#   安装路径：/opt/hadoop  /opt/zookeeper
#   环境变量：/etc/profile.d/hadoop.sh
# 用法：./install-binary.sh
# 幂等：已存在则跳过下载
# =====================================================================
set -euo pipefail

HADOOP_VER=3.3.6
ZK_VER=3.8.4
CACHE=/opt/software
MIRRORS=(
  "https://mirrors.tuna.tsinghua.edu.cn/apache"
  "https://mirrors.aliyun.com/apache"
  "https://archive.apache.org/dist"
)

log() { echo "[install] $*"; }
sudo mkdir -p "$CACHE"
sudo chown "$(id -un):$(id -gn)" "$CACHE"

fetch_apache() {   # $1=相对路径  $2=输出文件
  local rel="$1" out="$2"
  [ -s "$out" ] && { log "已存在 $out，跳过下载"; return 0; }
  for m in "${MIRRORS[@]}"; do
    log "尝试下载 $m/$rel"
    if curl -fsSL --retry 2 --connect-timeout 10 -o "$out.part" "$m/$rel"; then
      mv "$out.part" "$out"; return 0
    fi
  done
  echo "下载失败：$rel" >&2; return 1
}

# ---------- Hadoop ----------
fetch_apache "hadoop/common/hadoop-${HADOOP_VER}/hadoop-${HADOOP_VER}.tar.gz" "$CACHE/hadoop-${HADOOP_VER}.tar.gz"
if [ ! -d /opt/hadoop ]; then
  sudo tar -xzf "$CACHE/hadoop-${HADOOP_VER}.tar.gz" -C /opt
  sudo ln -sfn "/opt/hadoop-${HADOOP_VER}" /opt/hadoop
  sudo chown -R "$(id -un):$(id -gn)" /opt/hadoop
  log "Hadoop 解压到 /opt/hadoop-${HADOOP_VER}"
fi

# ---------- ZooKeeper ----------
fetch_apache "zookeeper/zookeeper-${ZK_VER}/apache-zookeeper-${ZK_VER}-bin.tar.gz" "$CACHE/apache-zookeeper-${ZK_VER}-bin.tar.gz"
if [ ! -d /opt/zookeeper ]; then
  sudo tar -xzf "$CACHE/apache-zookeeper-${ZK_VER}-bin.tar.gz" -C /opt
  sudo ln -sfn "/opt/apache-zookeeper-${ZK_VER}-bin" /opt/zookeeper
  sudo chown -R "$(id -un):$(id -gn)" /opt/zookeeper
  log "ZooKeeper 解压到 /opt/apache-zookeeper-${ZK_VER}-bin"
fi

# ---------- 环境变量 ----------
sudo tee /etc/profile.d/hadoop.sh >/dev/null <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export HADOOP_HOME=/opt/hadoop
export HADOOP_CONF_DIR=$HADOOP_HOME/etc/hadoop
export ZOOKEEPER_HOME=/opt/zookeeper
export PATH=$PATH:$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$ZOOKEEPER_HOME/bin
EOF

. /etc/profile.d/hadoop.sh
log "hadoop version: $(hadoop version | head -1)"
log "java version:   $(java -version 2>&1 | head -1)"
