# 基于 QJM + ZooKeeper 的 Hadoop 三节点集群构建、运维与高可用实践

> 课程：大数据技术　　类型：期末综合项目（个人独立完成）　　日期：2026-12-17
> 交付仓库：`hadoop-cluster-final/`（配置 / 脚本 / 截图 / 原始证据 / 本报告）

## 0. 阅读说明（证据口径）

本报告的每条验证均按 **目的 → 命令/配置原文 → 原理与影响 → 验证证据** 四段闭环书写，
截图文件名内嵌"阶段目录 + 步骤号 + 节点"，与正文编号一一对应：

- 终端截图取自三台虚拟机的**物理控制台帧缓冲**（`VBoxManage controlvm <vm> screenshotpng`），
  画面含完整命令、`hadoop@<主机名>` 提示符与真实回显；Web UI 截图取自浏览器实际渲染页面。
- 基础阶段（单 NameNode）跑出的**原始命令输出**完整保存于 `evidence/`（`02`、`06`、`09`、`10`、`11`~`13`、`20`~`24`）。
  为使截图画面完整可读，同一组验证命令在集群升级为 HA 后**又原样复跑了一次**并截取画面，
  因此截图中的块 ID、应用 ID 与 `evidence/` 中的早期记录不完全相同，但结论完全一致（这一点在正文中逐处标注）。
- 仓库内不含任何私钥、密码、Token；`~/.ssh/id_ed25519` 仅以路径形式出现在配置中。

---

## 1. 项目概述

在三台 Ubuntu 22.04 虚拟机上从零构建 Hadoop 3.3.6 集群，完成"搭建 → 功能验证 → 故障运维 → 高可用升级"的完整链路：

1. **基础集群**：1 台 NameNode + 3 台 DataNode + 1 台 ResourceManager/NodeManager 组合，HDFS 三副本、YARN 上跑通 WordCount；
2. **运维验证**：主动宕掉 1 台 DataNode，观察 NameNode 判死、副本不足，再恢复节点回到三副本，并检视 NameNode 元数据目录；
3. **拓展任务（高可用）**：升级为 QJM（3 台 JournalNode 共享 edits）+ ZooKeeper 3 节点仲裁 + 双 NameNode + ZKFC 自动故障切换，
   实测停掉 Active NameNode 后 20 s 内另一台自动接管，客户端通过逻辑名 `hdfs://mycluster` 读写不中断。

## 2. 环境与角色规划

### 2.1 目的

在不增加物理机的前提下，得到一台"能真实触发故障、能真实观察恢复"的最小可用集群，
并满足"三副本"这一硬性指标。

### 2.2 规划原文

| 主机名 | IP | vCPU / 内存 / 磁盘 | 角色 |
| --- | --- | --- | --- |
| master | 192.168.10.10 | 2 / 2560 MB / 20 GB | NameNode(nn1)、ZKFC、JournalNode、DataNode、ResourceManager、NodeManager、ZK |
| slave1 | 192.168.10.11 | 2 / 2560 MB / 20 GB | NameNode(nn2)、ZKFC、JournalNode、DataNode、NodeManager、ZK |
| slave2 | 192.168.10.12 | 2 / 2048 MB / 20 GB | JournalNode、DataNode、NodeManager、ZK |

`conf/hadoop/base/workers`（HA 阶段相同）：

```
master
slave1
slave2
```

### 2.3 原理与影响

- **为什么三台都跑 DataNode**：`dfs.replication=3` 要求同一 block 有 3 份副本，
  若只有 2 个 DataNode，`fsck` 永远显示 `Live_repl=2`、无法达成"三副本健康"。三台兼跑 DN 是最省资源的解法；
  代价是 NameNode 与 DataNode 争抢 CPU/内存，因此必须显式限堆（见 3.1）。
- **为什么内存这么小**：宿主机 16 GB，需同时跑 3 台 VM + 浏览器。每台 2~2.5 GB，配合 2 GB swap，
  并通过 `hadoop-env.sh` 把每个 JVM 堆压到 160~512 MB，保证 7 个 daemon 共存不 OOM。
- **网络选 NAT + 端口转发**：宿主机用 `127.0.0.1:9870/9871/8088` 访问 Web UI，SSH 用 2220/2221/2222，
  集群内部用 192.168.10.0/24 静态地址互访，DHCP 关闭以免 IP 漂移导致 `workers` 失效。

### 2.4 验证证据

- `screenshots/01-env/step01-hostname-ip-master.png`：三台 `hostname` / `hostname -I` 与规划一致。

![图 2-1 三节点 hostname 与 hostname -I 校验（master 控制台）](screenshots/01-env/step01-hostname-ip-master.png)

- `screenshots/01-env/step04-hosts-workers-master.png`：`/etc/hosts` 三行解析与 `workers` 三行一致。

![图 2-2 /etc/hosts 三行解析与 workers 三行列表](screenshots/01-env/step04-hosts-workers-master.png)

---

## 3. 集群构建

### 3.1 系统基础环境

**目的**：三台机器"互认身份、互信登录、时间一致、JDK 就绪、内存不爆"。

**命令原文**（`scripts/env-init.sh` 摘要，`sudo ./scripts/deploy.sh env` 触发）：

```bash
# hosts
cat >> /etc/hosts <<'EOF'
192.168.10.10 master
192.168.10.11 slave1
192.168.10.12 slave2
EOF

# 时间同步（HA/ZK 的前提：时钟漂移会导致 ZK session 误判、edits 比较异常）
apt-get install -y chrony && systemctl enable --now chrony

# JDK8
apt-get install -y openjdk-8-jdk-headless

# swap（2 GB），避免小内存机器被 OOM killer 杀 daemon
fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile

# 免密：master 的公钥分发到三台
ssh-keygen -t ed25519 -N "" -f /home/hadoop/.ssh/id_ed25519
for h in master slave1 slave2; do ssh-copy-id -i ~/.ssh/id_ed25519.pub hadoop@$h; done
```

**原理与影响**：Hadoop 的 `start-dfs.sh`/`start-yarn.sh` 依赖 SSH 免密在各节点拉起 daemon；
chrony 保证三节点时间差在毫秒级，否则 JournalNode 的 `txid` 比较、ZK 的 leader 租约会出问题；
swap 让 2 GB 内存的 VM 在 JVM 峰值时不会直接被杀。若某台时间不同步，典型症状是
`hdfs haadmin` 状态来回抖动、DataNode 频繁 `Dead` 后 `Live`。

**验证证据**：
- `01-env/step02-ssh-nopass-master.png`：master 直连 slave1/slave2 返回主机名，无密码交互。

![图 3-1 master 免密直连 slave1 / slave2（无密码交互）](screenshots/01-env/step02-ssh-nopass-master.png)

- `01-env/step03-time-jdk-version-master.png`：`chronyc sources` 有 `^*` 同步源；`java -version` 1.8.0；`hadoop version` 3.3.6。

![图 3-2 chrony 同步源、JDK 1.8 与 Hadoop 3.3.6 版本](screenshots/01-env/step03-time-jdk-version-master.png)

### 3.2 二进制安装与分发

**目的**：一次安装、三台可用，且路径统一（后续所有配置写死 `/opt/hadoop`）。

**命令原文**（`install-binary.sh` / `distribute.sh`）：

```bash
# 镜像源（Hadoop 用 TUNA，ZooKeeper 用华为云：3.8.4 在 TUNA/阿里云均为 404）
wget https://mirrors.tuna.tsinghua.edu.cn/apache/hadoop/common/hadoop-3.3.6/hadoop-3.3.6.tar.gz
wget https://mirrors.huaweicloud.com/apache/zookeeper/zookeeper-3.8.4/apache-zookeeper-3.8.4-bin.tar.gz

tar -xzf hadoop-3.3.6.tar.gz -C /opt && ln -sfn /opt/hadoop-3.3.6 /opt/hadoop
tar -xzf apache-zookeeper-3.8.4-bin.tar.gz -C /opt && ln -sfn /opt/apache-zookeeper-3.8.4-bin /opt/zookeeper

# 分发（tar over ssh，避免 scp/sftp 版本差异）
for h in $NODES; do tar -C /opt -cf - hadoop-3.3.6 apache-zookeeper-3.8.4-bin | ssh $h 'sudo tar -C /opt -xf -'; done
```

**原理与影响**：用软链 `/opt/hadoop → /opt/hadoop-3.3.6`，升级版本只换链接不动配置；
配置里全部使用绝对路径而非 `$HADOOP_HOME` 变量，是因为 YARN 容器内的环境变量经常为空
（这正是本项目 WordCount 第一次失败的根因，见第 8 节）。

### 3.3 配置文件逐项说明

四类 xml + `hadoop-env.sh` + `workers` 全部在 `conf/hadoop/base/`（HA 版在 `conf/hadoop/ha/`）。

#### (1) `core-site.xml`

| 配置项 | 值 | 作用与配错影响 |
| --- | --- | --- |
| `fs.defaultFS` | 基础：`hdfs://master:8020`；HA：`hdfs://mycluster` | 客户端默认文件系统入口。基础阶段写死单点，NameNode 挂则全站不可用；HA 阶段改为逻辑名，由客户端故障转移代理挑 Active |
| `hadoop.tmp.dir` | `/opt/hadoop/data/tmp` | 本地临时目录。若留在 `/tmp`，重启或 tmp 清理会导致 DataNode 元数据丢失、节点被判定为新节点 |
| `io.file.buffer.size` | 131072 | 顺序读缓冲 128 KB，提升大文件读吞吐 |
| `ha.zookeeper.quorum` | `master:2181,slave1:2181,slave2:2181` | 仅 HA：ZKFC 选举使用的仲裁地址 |

#### (2) `hdfs-site.xml`（基础阶段）

| 配置项 | 值 | 作用与配错影响 |
| --- | --- | --- |
| `dfs.replication` | 3 | 副本数。设 1 则宕机即丢块；设 4 而只有 3 个 DN 则永远 under-replicated |
| `dfs.namenode.name.dir` | `file:///opt/hadoop/data/dfs/name` | fsimage/edits 落盘位置；与 `dfs.datanode.data.dir` 混用会互相干扰 |
| `dfs.datanode.data.dir` | `file:///opt/hadoop/data/dfs/data` | block 数据目录 |
| `dfs.blocksize` | 134217728（128 MB） | 块大小，默认值，显式写出便于阅读 |
| `dfs.namenode.handler.count` | 20 | NameNode RPC 线程数，小集群 20 足够 |
| `dfs.permissions.enabled` | true | 保留 HDFS 权限检查 |
| `dfs.datanode.use.datanode.hostname` / `dfs.client.use.datanode.hostname` | true | **关键**：DataNode 间复制与客户端读都按主机名寻址，避免把 192.168.10.x 误当成容器/转发地址导致 `Connection refused` |
| `dfs.namenode.heartbeat.recheck-interval` | 10000 | **实验性调参**：默认判死时间 = 2×300 s + 10×3 s ≈ 630 s，课堂无法等待；改为 2×10 s + 10×1 s ≈ 30 s |
| `dfs.heartbeat.interval` | 1 | 同上，心跳 1 s |

> 风险声明：把心跳与判死时间缩短，生产环境**严禁**如此设置——网络抖动会被误判为宕机，
> 引发大量无意义的副本复制，反而拖垮集群。本项目仅在实验环境使用，并在 xml 注释中标注。

#### (3) `hdfs-site.xml`（HA 阶段新增，`conf/hadoop/ha/`）

```xml
<property><name>dfs.nameservices</name><value>mycluster</value></property>
<property><name>dfs.ha.namenodes.mycluster</name><value>nn1,nn2</value></property>
<property><name>dfs.namenode.rpc-address.mycluster.nn1</name><value>master:8020</value></property>
<property><name>dfs.namenode.rpc-address.mycluster.nn2</name><value>slave1:8020</value></property>
<property><name>dfs.namenode.shared.edits.dir</name>
  <value>qjournal://master:8485;slave1:8485;slave2:8485/mycluster</value></property>
<property><name>dfs.client.failover.proxy.provider.mycluster</name>
  <value>org.apache.hadoop.hdfs.server.namenode.ha.ConfiguredFailoverProxyProvider</value></property>
<property><name>dfs.ha.automatic-failover.enabled</name><value>true</value></property>
<property><name>dfs.ha.fencing.methods</name><value>sshfence
shell(/bin/true)</value></property>
<property><name>dfs.ha.fencing.ssh.private-key-files</name><value>/home/hadoop/.ssh/id_ed25519</value></property>
```

- **QJM 原理**：两台 NameNode 不复制镜像，而是把 edits 写入 3 台 JournalNode，
  写成功判定为"多数派（2/3）"。Active 写、Standby 持续读取并 replay，因此切换时元数据几乎不落后。
  配错 `shared.edits.dir`（如写 `qjournal://...` 少了 `/mycluster` 后缀）会导致两台 NN 各自独立写本地 edits，切换后元数据分叉。
- **ZKFC 原理**：每台 NameNode 旁挂一个 ZKFC 进程，通过 ZK 抢临时节点（znode）确定谁是 Active；
  抢到者升 Active，同时先对旧 Active 做 **fencing（隔离）**，确保旧节点不会继续对外服务造成脑裂。
- **fencing 配置取舍**：`sshfence` 通过 SSH 到对端 `kill` 旧 NN 进程并检查端口释放，是最贴近生产的方式；
  本项目在其后追加 `shell(/bin/true)` 作为回落。实测中当对端进程已 suicide 退出、端口已释放时，
  `SshFenceByTcpPort` 反而判失败，由 `/bin/true` 完成"隔离声明"。**这是实验环境的妥协**：
  真正生产应使用 STONITH/电源管理或确保 sshfence 可用，不允许无条件返回成功。

#### (4) `mapred-site.xml` / `yarn-site.xml`

| 配置项 | 值 | 说明 |
| --- | --- | --- |
| `mapreduce.framework.name` | yarn | MR 跑在 YARN 上 |
| `mapreduce.map/reduce.memory.mb` | 512 | 容器内存，适配小内存 VM |
| `mapreduce.map/reduce.java.opts` | `-Xmx384m` | 容器 JVM 堆 |
| `yarn.app.mapreduce.am.resource.mb` / `command-opts` | 512 / `-Xmx384m` | AM 资源 |
| `mapreduce.application.classpath` | 绝对 `/opt/hadoop/...` 列表 | **踩坑修复**：否则 AM 容器报 `Could not find or load main class ...MRAppMaster` |
| `yarn.resourcemanager.hostname` / `webapp.address` | master / master:8088 | RM 位置与 Web UI |
| `yarn.nodemanager.aux-services` | `mapreduce_shuffle` | Shuffle 依赖的辅助服务，缺失则 reduce 阶段卡死 |
| `yarn.nodemanager.resource.memory-mb` | 1536 | 单 NM 可分配内存 |
| `yarn.scheduler.maximum-allocation-mb` | 768 | 单容器上限 |
| `yarn.nodemanager.pmem/vmem-check-enabled` | false | 关闭物理/虚拟内存强校验，避免小内存环境容器被误杀 |
| `yarn.application.classpath` | 绝对路径列表 | 同 MR classpath 修复 |

#### (5) `hadoop-env.sh`

```bash
export JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export HADOOP_HEAPSIZE_MAX=512
export HDFS_NAMENODE_OPTS="-Xmx512m"
export HDFS_DATANODE_OPTS="-Xmx384m"
export HDFS_JOURNALNODE_OPTS="-Xmx256m"
export HDFS_ZKFC_OPTS="-Xmx160m"
export YARN_RESOURCEMANAGER_OPTS="-Xmx384m"
export YARN_NODEMANAGER_OPTS="-Xmx256m"
export HADOOP_MAPRED_HOME=${HADOOP_HOME}
```

不显式限堆时每个 daemon 默认约 1 GB，三台 2 GB 的 VM 会在启动第 3~4 个进程时被 OOM killer 杀掉，
表现为 `jps` 里进程"起来又消失"。

#### (6) `zoo.cfg`

```
tickTime=2000
initLimit=10
syncLimit=5
dataDir=/opt/zookeeper/data
clientPort=2181
server.1=master:2888:3888
server.2=slave1:2888:3888
server.3=slave2:2888:3888
```

`myid` 必须是 1/2/3 且与 `server.N` 对应；`myid` 写错会导致该节点反复 `Cannot open channel`、
三节点凑不出 quorum（2 台），ZKFC 无法选举，两台 NameNode 都停在 standby。

---

## 4. 启动与功能验证

### 4.1 NameNode 格式化

**目的**：初始化 NameNode 元数据（fsimage + edits），并固定 clusterID。

**命令原文**：

```bash
hdfs namenode -format -clusterId mycluster
```

**原理与影响**：格式化会创建 `/opt/hadoop/data/dfs/name/current/{VERSION,fsimage_*,edits_*,seen_txid}`，
并把 `clusterID` 写入 VERSION。**重复格式化是本项目最危险的动作之一**：
若 DataNode 的 VERSION 里 clusterID 与新 NameNode 不一致，DataNode 会拒绝启动并报
`Incompatible clusterIDs`，必须清空 DataNode 数据目录重新注册（等于丢数据）。

**验证证据**：`02-hadoop/step01-namenode-format-master.png` 显示
`Storage directory /opt/hadoop/data/dfs/name has been successfully formatted`，并列出 VERSION/fsimage/edits；
原始输出见 `evidence/02-format-namenode.log`（同一动作的首次执行记录）。

![图 4-1 NameNode 格式化成功：clusterId=mycluster，生成 VERSION / fsimage / edits](screenshots/02-hadoop/step01-namenode-format-master.png)

### 4.2 集群启动与进程矩阵

**目的**：确认三节点 daemon 齐全，角色分布与规划一致。

**命令原文**：

```bash
# master
hdfs --daemon start namenode && hdfs --daemon start secondarynamenode
start-dfs.sh && start-yarn.sh          # 或 use scripts/deploy.sh start:base
bash scripts/status.sh                  # 固定格式打印三节点进程矩阵
```

**原理与影响**：`start-dfs.sh` 依据 `workers` 逐台 ssh 拉起 DataNode；`start-yarn.sh` 拉起 NodeManager。
矩阵缺项是定位问题最快的入口：缺 DataNode → 查 `workers`/SSH/端口 9866；缺 NodeManager → 查 `yarn-site.xml`。

**验证证据**：`02-hadoop/step02-jps-three-nodes-master.png`

| 节点 | daemon |
| --- | --- |
| master | ResourceManager、NameNode、NodeManager、QuorumPeerMain、JournalNode、DataNode、DFSZKFailoverController |
| slave1 | NodeManager、JournalNode、QuorumPeerMain、NameNode、DFSZKFailoverController、DataNode |
| slave2 | QuorumPeerMain、JournalNode、DataNode、NodeManager |

（该截图取自 HA 阶段，故含 ZKFC/JournalNode；基础阶段的进程矩阵见 `evidence/05`、`06` 与 4.3 的 Live 列表。）

![图 4-2 三节点 jps 进程矩阵（HA 阶段，含 ZKFC / JournalNode）](screenshots/02-hadoop/step02-jps-three-nodes-master.png)

### 4.3 HDFS 读写与三副本校验

**目的**：证明集群能正常存取数据，且副本数真的是 3。

**命令原文**：

```bash
hdfs dfs -mkdir -p /test
printf 'hadoop hdfs mapreduce yarn\nthree nodes journalnode zookeeper\n' > /tmp/t.txt
hdfs dfs -put -f /tmp/t.txt /test/test.txt
hdfs dfs -ls /test
hdfs dfs -cat /test/test.txt
hdfs fsck /test/test.txt -files -blocks -locations
hdfs dfsadmin -report
```

**原理与影响**：`put` 时客户端向 NameNode 申请 block，NameNode 分配 3 个 DataNode 组成 pipeline，
数据包沿 pipeline 顺序写入；`fsck` 从 NameNode 的 blocksMap 与各 DataNode 的块报告交叉验证副本位置。
若 `dfs.datanode.use.datanode.hostname` 未开启，pipeline 中第二、三个 DN 可能拿到不可达地址，
表现为 `put` 卡在 "Waiting for ack" 直到超时。

**验证证据**：
- `02-hadoop/step03-hdfs-put-cat-master.png`：`ls` 显示文件 61 B、`cat` 内容与写入一致。

![图 4-3 HDFS 写入与读取：put / ls / cat 三段互证](screenshots/02-hadoop/step03-hdfs-put-cat-master.png)

- `02-hadoop/step04-fsck-3replicas-master.png`：

```
/test/test.txt ... replicated: replication=3, 1 block(s):  OK
0. blk_1073741826_1002 len=61 Live_repl=3 [192.168.10.12:9866, 192.168.10.11:9866, 192.168.10.10:9866]
```
- `evidence/10-fsck-3replicas.log`（基础阶段首次验证）：`Status: HEALTHY`、`Average block replication: 3.0`、
  `Number of data-nodes: 3`；`evidence/06-dfsadmin-report.log`：`Configured Capacity 57.61 GB`、`Live datanodes (3)`。

![图 4-4 fsck 校验：单块 Live_repl=3（三副本落地）](screenshots/02-hadoop/step04-fsck-3replicas-master.png)

### 4.4 MapReduce（WordCount）

**目的**：验证 YARN 调度 + 容器启动 + Shuffle 全链路。

**命令原文**：

```bash
hadoop jar /opt/hadoop/share/hadoop/mapreduce/hadoop-mapreduce-examples-3.3.6.jar wordcount /test /output/wc
hdfs dfs -cat /output/wc/part-r-00000
yarn application -list -appStates ALL
```

**原理与影响**：作业提交后 RM 在某个 NM 上起 MRAppMaster（AM），AM 再申请 map/reduce 容器。
本项目第一次运行失败于 **AM 容器缺 classpath**（`Could not find or load main class ...MRAppMaster`），
根因是容器内 `HADOOP_MAPRED_HOME` 为空导致 `mapreduce.application.classpath` 的默认变量无法解析；
修复方式是在两个 xml 中写死绝对路径（见 3.3(4)）。

**验证证据**：
- `02-hadoop/step05-wordcount-submit-master.png`：作业提交过程，最终 `completed successfully`。

![图 4-5 WordCount 作业提交过程，最终 completed successfully](screenshots/02-hadoop/step05-wordcount-submit-master.png)

- `02-hadoop/step06-wordcount-result-master.png`：`part-r-00000` 统计结果（hadoop/hdfs/mapreduce/yarn… 各词计数），
  以及 `application_..._0001 word count MAPREDUCE FINISHED SUCCEEDED 100%`。
- `evidence/11-mapreduce-wordcount.log`（首次成功那次的全量输出）、`evidence/12`（结果）、`evidence/13`（YARN 应用状态）。

![图 4-6 WordCount 统计结果与 YARN 应用状态 FINISHED SUCCEEDED](screenshots/02-hadoop/step06-wordcount-result-master.png)

### 4.5 Web UI

**目的**：从宿主机浏览器侧独立验证"集群真的在跑、且有数据"。

**证据**：
- `02-hadoop/step07-namenode-webui-active-master.png`：`Overview 'master:8020' (active)`、Namespace `mycluster`、
  `Live Nodes 3`、`Configured Capacity 57.61 GB`、Journal Status 显示三台 JournalNode 均 `Written txid`。

![图 4-7 NameNode Web UI 概览：active、Live Nodes 3、Capacity 57.61 GB](screenshots/02-hadoop/step07-namenode-webui-active-master.png)
- `02-hadoop/step08-namenode-webui-datanodes-master.png`：DataNode 列表三行（master/slave1/slave2，`:9866`）。

![图 4-8 NameNode Web UI 的 DataNode 列表（三行，:9866）](screenshots/02-hadoop/step08-namenode-webui-datanodes-master.png)

- `02-hadoop/step09-yarn-webui-cluster-master.png`：YARN Cluster Metrics `Active Nodes 3`。

![图 4-9 YARN Web UI 集群指标：Active Nodes 3](screenshots/02-hadoop/step09-yarn-webui-cluster-master.png)

---

## 5. 运维验证：DataNode 宕机与副本恢复

### 5.1 目的

证明集群能正确感知节点故障、正确报告"副本不足"，并在节点回归后恢复健康——这是运维岗最核心的观察能力。

### 5.2 命令原文（`scripts/phase4-ops.sh`）

```bash
# 基线
hdfs dfsadmin -report | grep -E 'Live datanodes|Dead datanodes'
hdfs fsck /test/test.txt -blocks

# 制造故障：停 slave1 的 DataNode
ssh slave1 '. /etc/profile.d/hadoop.sh; hdfs --daemon stop datanode'

# 观察（判死时间已被调成约 30 s）
sleep 40
hdfs dfsadmin -report | grep -E 'Live datanodes|Dead datanodes|Hostname'
hdfs fsck /test/test.txt -blocks | grep -E 'Live_repl|Status|Under-replicated|Missing replicas'

# 恢复
ssh slave1 '. /etc/profile.d/hadoop.sh; hdfs --daemon start datanode'
sleep 45
hdfs dfsadmin -report | grep -E 'Live datanodes|Dead datanodes'
hdfs fsck /test/test.txt -blocks
```

### 5.3 原理与影响

- DataNode 停止后不再发心跳；NameNode 在 `2×recheck-interval + 10×heartbeat-interval` 后标记为 Dead，
  并把该节点上的副本从 blocksMap 中摘除，block 进入 `under-replicated` 队列，等待 `ReplicationMonitor` 补副本。
- **本项目 3 节点 + 副本 3 的特殊性**：宕掉 1 台后只剩 2 台可用，没有"空闲节点"可以承载第三份副本，
  因此 `Under-replicated` 会一直保持 100%，直到该节点回归。这是**容量决定的预期行为**，不是配置错误；
  若要观察"自动在其他节点重建副本"，需要 ≥4 个 DataNode（3 副本 + 1 冗余）。
- `Status: HEALTHY` 与 `Under-replicated 1 (100%)` 同时出现并不矛盾：前者表示没有"缺失到低于最小副本数(1)"的块，
  后者表示副本数未达目标值。

### 5.4 验证证据

| 阶段 | 关键输出 | 证据 |
| --- | --- | --- |
| 基线 | `Live datanodes (3)`、`Live_repl=3`、`Average block replication: 3.0` | `03-ops/step01-baseline-report-fsck-master.png`、`evidence/20` |
| 停 DN | slave1 上 `jps` 只剩 NodeManager/JournalNode/QuorumPeerMain/NameNode/ZKFC，DataNode 消失 | `03-ops/step02-stop-datanode-slave1.png` |
| 故障态 | `Live datanodes (2)`、`Dead datanodes (1) slave1`、`Live_repl=2`、`Under-replicated blocks: 1 (100.0 %)`、`Missing replicas: 1 (33.3 %)` | `03-ops/step03-datanode-dead-underreplicated-master.png`、`evidence/22` |
| 恢复 | `Live datanodes (3)`、`Under-replicated blocks: 0 (0.0 %)`、`Average block replication: 3.0` | `03-ops/step04-datanode-restart-3replicas-master.png`、`evidence/23` |

![图 5-1 基线：Live datanodes (3) 与 Live_repl=3](screenshots/03-ops/step01-baseline-report-fsck-master.png)

![图 5-2 停掉 slave1 的 DataNode：该节点 jps 中 DataNode 消失](screenshots/03-ops/step02-stop-datanode-slave1.png)

![图 5-3 故障态：Dead datanodes (1)、Live_repl=2、Under-replicated 100%](screenshots/03-ops/step03-datanode-dead-underreplicated-master.png)

![图 5-4 恢复：Live datanodes (3)、副本回到 3、0% under-replicated](screenshots/03-ops/step04-datanode-restart-3replicas-master.png)

### 5.5 NameNode 元数据检视

**目的**：理解 fsimage 与 edits 的分工，为 HA 的 QJM 做铺垫。

**命令原文**：`ls -lh /opt/hadoop/data/dfs/name/current`

**原理与影响**：`fsimage_0000000000000000000` 是某一时刻的完整命名空间快照，
`edits_0000000000000000001-...` 是其后所有写操作日志，`edits_inprogress_*` 是当前正在写的段，
`seen_txid` 记录已持久化的最大事务号（重启时据此判断 edits 是否完整）。
NameNode 重启 = 加载 fsimage + 重放 edits。**edits 损坏或 txid 不连续会导致 NameNode 无法启动**，
这正是 HA 用 3 台 JournalNode 冗余写 edits 的动机。

**验证证据**：`03-ops/step05-fsimage-edits-master.png`、`evidence/24-fsimage-edits.log`。

![图 5-5 NameNode 元数据目录：fsimage / edits / seen_txid](screenshots/03-ops/step05-fsimage-edits-master.png)

---

## 6. 拓展任务：高可用（QJM + ZooKeeper + ZKFC）

### 6.1 目的

消除 NameNode 单点：两台 NameNode 一主一备，主挂后备在秒级自动接管，客户端无感。

### 6.2 升级步骤与命令原文

```bash
# 1) ZooKeeper 三节点（myid 1/2/3）
bash scripts/zk-setup.sh
# 2) 下发 HA 配置（conf/hadoop/ha/* → /opt/hadoop/etc/hadoop/）
sudo ./scripts/deploy.sh conf:ha
# 3) HA 元数据初始化（危险：会清空 dfs/journal 目录）
sudo ./scripts/deploy.sh ha-init
#    内部顺序：停旧 daemon → 清元数据 → 启 3 台 JN → format nn1 →
#              启 nn1 → slave1 bootstrapStandby → zkfc -formatZK → start-dfs.sh
# 4) 故障演练
./scripts/phase5-ha-test.sh
```

### 6.3 原理与影响

- **ZooKeeper**：3 台构成仲裁组，1 leader + 2 follower；ZKFC 在 `/hadoop-ha/mycluster/ActiveStandbyElectorLock`
  上抢临时节点，抢到者成为 Active。ZK 不可用（凑不齐 2 台）时无法选举，两台 NN 都停在 standby，HDFS 整体不可写。
- **JournalNode（QJM）**：edits 写入 3 台 JN，多数派成功即返回；Standby 持续 tail edits 保持内存状态接近 Active，
  因此切换时只需回放极少量 edits。
- **ZKFC 与 fencing**：新 Active 在接管前必须"隔离"旧 Active，防止两台同时写。本项目配置 `sshfence` + `shell(/bin/true)`；
  实测日志显示 `SshFenceByTcpPort(null) was unsuccessful`（对端进程已退出、端口已释放，ssh 连接被拒），
  随后 `ShellCommandFencer(/bin/true)` 返回成功，才执行 `Trying to make NameNode at slave1 ... active`。
  **这一回落是有风险的**：如果旧 NN 只是"网络分区"而非"进程死亡"，无条件 true 会造成脑裂；
  生产必须使用真隔离（电源/STONITH）或确保 sshfence 可用。
- **客户端**：`fs.defaultFS=hdfs://mycluster` 配合 `ConfiguredFailoverProxyProvider`，客户端按 ZK 中的状态自动寻址 Active，
  切换期间重试成功即无感。

### 6.4 验证证据

| 步骤 | 关键输出 | 证据 |
| --- | --- | --- |
| ZK 仲裁 | master=follower、slave1=follower、slave2=leader | `04-ha/step01-zookeeper-quorum-master.png` |
| HA 初始 | `master:8020 standby` / `slave1:8020 active`（首次）；演练前为 `master active / slave1 standby` | `04-ha/step02-ha-state-before-failover-master.png`、`evidence/40` |
| 逻辑名读写 | `put`/`ls`/`cat` 走 `hdfs://mycluster` 成功 | `evidence/41-ha-write.log` |
| 停 Active | 停掉当时 Active 的 `master`，18 s 后 `slave1:8020 active`，`master:8020` 报 Connection refused | `04-ha/step03-active-nn-stopped.png`、`evidence/43` |
| 切换后读数据 | `hdfs dfs -cat hdfs://mycluster/test/test.txt` 内容完整（数据未丢） | `04-ha/step04-new-active-read-data-master.png` |
| fencing / 切换日志 | `Fencing ... unsuccessful` → `Fencing successful by ShellCommandFencer(/bin/true)` → `Trying to make NameNode at slave1 active` → `Successfully transitioned ... to active state` | `04-ha/step05-zkfc-fencing-transition-log-new-active.png`、`evidence/44` |
| 恢复 | 原 Active 重启后为 `standby`，进程矩阵完整（master 7 项、slave1 6 项、slave2 4 项） | `04-ha/step06-nn-restored-standby-slave1.png`、`evidence/45` |
| Standby Web UI | `Overview 'slave1:8020' (standby)` | `04-ha/step07-standby-namenode-webui-slave1.png` |

> 注：两次演练方向不同（第一次由 slave1 先抢到锁成为 Active，停它后 master 接管；第二次停 master，slave1 接管），
> 说明"谁先抢到 ZK 锁谁当 Active"，与主机名顺序无关。

![图 6-1 ZooKeeper 三节点仲裁：1 leader + 2 follower](screenshots/04-ha/step01-zookeeper-quorum-master.png)

![图 6-2 演练前 HA 状态：master active / slave1 standby](screenshots/04-ha/step02-ha-state-before-failover-master.png)

![图 6-3 停掉 Active NameNode：master 报 Connection refused，slave1 接管为 active](screenshots/04-ha/step03-active-nn-stopped.png)

![图 6-4 切换后经 hdfs://mycluster 读取数据，内容完整](screenshots/04-ha/step04-new-active-read-data-master.png)

![图 6-5 ZKFC 日志：sshfence 失败 → ShellCommandFencer(/bin/true) → transitioned to active](screenshots/04-ha/step05-zkfc-fencing-transition-log-new-active.png)

![图 6-6 原 Active 重启后以 standby 加入，进程矩阵完整](screenshots/04-ha/step06-nn-restored-standby-slave1.png)

![图 6-7 Standby NameNode Web UI：Overview 'slave1:8020' (standby)](screenshots/04-ha/step07-standby-namenode-webui-slave1.png)

---

## 7. 问题与解决（真实踩坑）

| # | 问题现象 | 定位过程 | 解决 |
| --- | --- | --- | --- |
| 1 | 云主机上用 Docker 起三节点失败：`iptables nat 表 Permission denied` | `dockerd` 日志定位到缺 NET_ADMIN，容器内无法建 bridge | 放弃容器方案，改用本机 VirtualBox 三台独立 VM（真正独立 IP/主机名） |
| 2 | cloud-init 卡在 `Wait for Network to be Configured` | 串口日志显示 init 阶段无网卡配置 | `user-data` 的 `network:` 只在 config 阶段生效；改为在 seed ISO 中额外提供 `network-config`（netplan v2） |
| 3 | 造 seed ISO 失败：PowerShell 无法 cast IMAPI2 的 IStream | 尝试 COM 写 ISO 失败 | 改用 Python `pycdlib` 生成 ISO9660（volume label 必须 `CIDATA`，文件名大写 `USER_DATA.;1`） |
| 4 | Windows `scp` 报 `subsystem request failed` | 新版 OpenSSH scp 默认 SFTP，旧 sshd 未启用 | 统一用 `scp -O`（legacy），大目录改用 tar 直传 |
| 5 | 免密登录突然要密码 | `/home/hadoop` 属主仍是 root，`.ssh` 被拒 | `sudo chown -R hadoop:hadoop /home/hadoop` |
| 6 | 上传的脚本报 `No such file or directory` | `file` 显示 CRLF 行尾 | 统一 LF + UTF-8 无 BOM 后再上传 |
| 7 | 非交互 ssh 里 `hdfs: command not found` | 非登录 shell 不读 `/etc/profile.d` | 远程命令一律前置 `. /etc/profile.d/hadoop.sh` |
| 8 | WordCount 失败：`Could not find or load main class ...MRAppMaster` | AM 容器日志显示 classpath 为空 | 在 `mapred-site.xml`/`yarn-site.xml` 写死绝对 classpath |
| 9 | 停 DN 后没看到"副本自动补到别处" | 3 节点 + 副本 3，无空闲节点 | 确认属预期行为，报告中如实说明（不编造补齐结果） |
| 10 | ZKFC 报 sshfence 失败 | 对端进程已退出、8020 已释放，ssh 连接被拒 | 配置回落 `shell(/bin/true)`，日志中保留完整证据并声明风险 |

---

## 8. 危险操作、影响与恢复

| 操作 | 直接后果 | 恢复步骤 |
| --- | --- | --- |
| `hdfs namenode -format`（第二次） | 新 clusterID 与原 DataNode 不一致，DN 拒绝启动 | 停集群 → 清空各 DN `dfs/data` → 重新 format → 启动（**数据丢失**） |
| `ha-init.sh` 清理 `dfs/name`、`dfs/data`、`journal` | 基础阶段所有文件与块丢失（`hdfs dfs -ls /` 只剩 `/ha`） | 重新上传数据；或从备份的 `evidence/` 复现验证（本项目选择了重新上传并复跑验证） |
| `hdfs --daemon stop namenode`（Active） | 触发自动切换，写请求短暂失败（客户端重试内可恢复） | 重新 `hdfs --daemon start namenode`，自动以 standby 加入并同步 edits |
| 停 DataNode | 该节点副本不可用，block 进入 under-replicated | 重启 DataNode，心跳恢复后副本回到 3 |
| 修改 `dfs.ha.fencing.methods` 为无条件 true | 存在脑裂风险（旧 NN 未真正死亡时） | 立即恢复为 sshfence/STONITH，并检查是否有双 Active（`haadmin -getAllServiceState`） |

本报告涉及的所有"停机/清库"动作均先在脚本头部注释中写明影响与恢复方式（见 `scripts/ha-init.sh` 头注释），
执行前记录当前状态（`evidence/20`、`40`），执行后再记录一次，形成可回溯的变更证据。

---

## 9. 成果与不足

**已完成**
- 三节点集群从零构建（cloud-init 置备 + 脚本化安装），配置四类 xml + `hadoop-env.sh` + `workers` 全部参数化；
- HDFS 读写、三副本 `fsck`、WordCount on YARN、三处 Web UI 均以截图 + 原始输出双证据留档；
- DataNode 宕机 → Dead/副本不足 → 恢复的完整运维闭环；
- QJM 双 NameNode + ZK + ZKFC 自动故障切换，两个方向各演练一次，20 s 内完成接管且数据可读；
- 全部过程脚本化（`deploy.sh` 子命令），换机器只需改 `NODES`、`workers` 与 IP。

**不足与后续**
- 未做容器化（Docker/K8s）与 Ambari 平台化，属拓展题其余选项，时间上优先保证了 HA 的深度验证；
- 副本自动重建未能在"节点数 > 副本数"条件下验证，后续可加第 4 台 DataNode 验证跨节点重建；
- fencing 使用 `/bin/true` 回落，生产需替换为电源级隔离；
- 单机 3 VM 的性能有限，未做 NameNode 联邦、纠删码、Kerberos 安全模式等进阶内容。

---

## 附录 A　截图索引（25 张）

| 图号 | 文件 | 要点 |
| --- | --- | --- |
| 图 2-1 | `screenshots/01-env/step01-hostname-ip-master.png` | 三节点 hostname 与 hostname -I 校验（master 控制台） |
| 图 2-2 | `screenshots/01-env/step04-hosts-workers-master.png` | /etc/hosts 三行解析与 workers 三行列表 |
| 图 3-1 | `screenshots/01-env/step02-ssh-nopass-master.png` | master 免密直连 slave1 / slave2（无密码交互） |
| 图 3-2 | `screenshots/01-env/step03-time-jdk-version-master.png` | chrony 同步源、JDK 1.8 与 Hadoop 3.3.6 版本 |
| 图 4-1 | `screenshots/02-hadoop/step01-namenode-format-master.png` | NameNode 格式化成功：clusterId=mycluster，生成 VERSION / fsimage / edits |
| 图 4-2 | `screenshots/02-hadoop/step02-jps-three-nodes-master.png` | 三节点 jps 进程矩阵（HA 阶段，含 ZKFC / JournalNode） |
| 图 4-3 | `screenshots/02-hadoop/step03-hdfs-put-cat-master.png` | HDFS 写入与读取：put / ls / cat 三段互证 |
| 图 4-4 | `screenshots/02-hadoop/step04-fsck-3replicas-master.png` | fsck 校验：单块 Live_repl=3（三副本落地） |
| 图 4-5 | `screenshots/02-hadoop/step05-wordcount-submit-master.png` | WordCount 作业提交过程，最终 completed successfully |
| 图 4-6 | `screenshots/02-hadoop/step06-wordcount-result-master.png` | WordCount 统计结果与 YARN 应用状态 FINISHED SUCCEEDED |
| 图 4-7 | `screenshots/02-hadoop/step07-namenode-webui-active-master.png` | NameNode Web UI 概览：active、Live Nodes 3、Capacity 57.61 GB |
| 图 4-8 | `screenshots/02-hadoop/step08-namenode-webui-datanodes-master.png` | NameNode Web UI 的 DataNode 列表（三行，:9866） |
| 图 4-9 | `screenshots/02-hadoop/step09-yarn-webui-cluster-master.png` | YARN Web UI 集群指标：Active Nodes 3 |
| 图 5-1 | `screenshots/03-ops/step01-baseline-report-fsck-master.png` | 基线：Live datanodes (3) 与 Live_repl=3 |
| 图 5-2 | `screenshots/03-ops/step02-stop-datanode-slave1.png` | 停掉 slave1 的 DataNode：该节点 jps 中 DataNode 消失 |
| 图 5-3 | `screenshots/03-ops/step03-datanode-dead-underreplicated-master.png` | 故障态：Dead datanodes (1)、Live_repl=2、Under-replicated 100% |
| 图 5-4 | `screenshots/03-ops/step04-datanode-restart-3replicas-master.png` | 恢复：Live datanodes (3)、副本回到 3、0% under-replicated |
| 图 5-5 | `screenshots/03-ops/step05-fsimage-edits-master.png` | NameNode 元数据目录：fsimage / edits / seen_txid |
| 图 6-1 | `screenshots/04-ha/step01-zookeeper-quorum-master.png` | ZooKeeper 三节点仲裁：1 leader + 2 follower |
| 图 6-2 | `screenshots/04-ha/step02-ha-state-before-failover-master.png` | 演练前 HA 状态：master active / slave1 standby |
| 图 6-3 | `screenshots/04-ha/step03-active-nn-stopped.png` | 停掉 Active NameNode：master 报 Connection refused，slave1 接管为 active |
| 图 6-4 | `screenshots/04-ha/step04-new-active-read-data-master.png` | 切换后经 hdfs://mycluster 读取数据，内容完整 |
| 图 6-5 | `screenshots/04-ha/step05-zkfc-fencing-transition-log-new-active.png` | ZKFC 日志：sshfence 失败 → ShellCommandFencer(/bin/true) → transitioned to active |
| 图 6-6 | `screenshots/04-ha/step06-nn-restored-standby-slave1.png` | 原 Active 重启后以 standby 加入，进程矩阵完整 |
| 图 6-7 | `screenshots/04-ha/step07-standby-namenode-webui-slave1.png` | Standby NameNode Web UI：Overview 'slave1:8020' (standby) |

> 编号规则：`图 <章号>-<序号>`，与 `screenshots/` 下的目录（01-env / 02-hadoop / 03-ops / 04-ha）及文件名中的步骤号一一对应；同级目录内的原始命令输出见 `evidence/`。
