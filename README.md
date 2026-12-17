# Hadoop 3.3.6 三节点集群：构建、运维与高可用（QJM + ZooKeeper + ZKFC）

本仓库是《大数据技术》期末综合项目的完整交付物：三台虚拟机上从零构建的 Hadoop 集群，
覆盖基础集群搭建、功能验证、DataNode 故障演练，以及基于 QJM 的双 NameNode 自动故障切换（HA）升级。
所有命令、配置、截图与验证输出均来自实际运行的集群，可按本文档复现。

- 项目类型：课程期末综合项目（个人独立完成）
- 集群规模：3 节点（1 主 2 从），每节点 2 vCPU / 2~2.5 GB 内存 / 20 GB 磁盘
- 交付内容：配置原文（`conf/`）、可复用脚本（`scripts/`）、过程截图（`screenshots/`）、原始验证输出（`evidence/`）、技术报告（`report.md`）

---

## 1. 技术栈

| 组件 | 版本 | 说明 |
| --- | --- | --- |
| 虚拟化 | VirtualBox 7.2 | 宿主机 Windows 11，NAT 网络 `HadoopNet` 192.168.10.0/24（DHCP 关闭） |
| 操作系统 | Ubuntu 22.04.5 LTS (server) | cloud image + cloud-init 自动置备，非交互安装 |
| JDK | OpenJDK 1.8.0 | Hadoop 3.3.6 官方推荐 |
| Hadoop | 3.3.6 | HDFS + YARN + MapReduce |
| ZooKeeper | 3.8.4 | HA 选举与状态存储（3 节点仲裁） |
| 时间同步 | chrony | 三节点时间一致（HA 与 ZK 的前提） |

## 2. 节点规划

| 主机名 | IP | 内存 / 磁盘 | 进程角色 |
| --- | --- | --- | --- |
| master | 192.168.10.10 | 2560 MB / 20 GB | NameNode(nn1)、ZKFC、JournalNode、DataNode、ResourceManager、NodeManager、QuorumPeerMain(ZK) |
| slave1 | 192.168.10.11 | 2560 MB / 20 GB | NameNode(nn2)、ZKFC、JournalNode、DataNode、NodeManager、QuorumPeerMain(ZK) |
| slave2 | 192.168.10.12 | 2048 MB / 20 GB | JournalNode、DataNode、NodeManager、QuorumPeerMain(ZK) |

> 设计权衡：`dfs.replication=3` 需要 3 份副本，若只部署 2 个 DataNode 永远无法达成三副本，
> 因此三台机器同时承担 DataNode（`workers` 写入 master/slave1/slave2）。生产环境通常把
> NameNode/ResourceManager 与 DataNode 分离部署，并至少保留 1 台冗余 DataNode。

端口与转发（宿主机访问）：SSH 2220/2221/2222 → 10/11/12:22；9870 → master:9870；9871 → slave1:9870；8088 → master:8088。

## 3. 目录结构

```
hadoop-cluster-final/
├── README.md                 # 本文档：执行顺序、验证清单、常见问题
├── report.md                 # 技术报告（按 目的→命令→原理→证据 四段式）
├── conf/
│   ├── hadoop/base/          # 基础阶段配置（单 NameNode）
│   │   ├── core-site.xml  hdfs-site.xml  mapred-site.xml  yarn-site.xml
│   │   └── hadoop-env.sh  workers
│   ├── hadoop/ha/            # HA 阶段配置（QJM + ZKFC，替换 base 的 core/hdfs）
│   │   └── core-site.xml  hdfs-site.xml  mapred-site.xml  yarn-site.xml  hadoop-env.sh  workers
│   └── zookeeper/zoo.cfg     # ZooKeeper 三节点配置
├── scripts/                  # 可复用脚本（参数化，按阶段执行）
│   ├── deploy.sh             # 一键入口（子命令见下）
│   ├── env-init.sh           # 系统环境：hosts/免密/时间同步/JDK/swap
│   ├── install-binary.sh     # 下载安装 Hadoop 3.3.6 + ZooKeeper 3.8.4
│   ├── distribute.sh         # 安装目录同步到从节点
│   ├── apply-conf.sh         # 下发 base|ha 配置
│   ├── start-cluster.sh      # 启动 base|ha 集群
│   ├── stop-cluster.sh       # 停止集群
│   ├── ha-init.sh            # HA 元数据初始化（formatZK / bootstrapStandby）
│   ├── ha-upgrade.sh         # 基础集群 → HA 的执行封装
│   ├── zk-setup.sh           # ZooKeeper myid 与启动
│   ├── verify.sh             # 健康检查
│   ├── status.sh             # 三节点进程矩阵
│   ├── phase3-verify.sh      # 功能验证（HDFS 读写、fsck）
│   ├── phase3-mr.sh          # MapReduce WordCount
│   ├── phase4-ops.sh         # DataNode 宕机与副本演练
│   └── phase5-ha-test.sh     # NameNode 自动故障切换演练
├── screenshots/              # 过程证据截图（按阶段分目录，文件名含步骤号与节点）
│   ├── 01-env/  02-hadoop/  03-ops/  04-ha/
└── evidence/                 # 原始命令输出（与截图对应的文本证据）
```

## 4. 部署执行顺序

前置条件：三台 Ubuntu 22.04 已配好主机名与静态 IP（`/etc/netplan` 或 cloud-init `network-config`），
可 `ssh hadoop@master` 登录，且 master 已生成 SSH 密钥。

```bash
# 0) 把本仓库放到 master 的 ~/hadoop-cluster-final
scp -r hadoop-cluster-final hadoop@master:~/

# 1) 系统环境（三台）：hosts、免密、chrony、JDK8、swap
sudo ./scripts/deploy.sh env

# 2) 安装二进制（master 下载 → 分发 → 建软链）
./scripts/deploy.sh binary
./scripts/deploy.sh distribute

# 3) 基础集群（单 NameNode）
./scripts/deploy.sh conf:base      # 下发 conf/hadoop/base/*
hdfs namenode -format -clusterId mycluster
./scripts/deploy.sh start:base     # 三节点 daemon 启动

# 4) 功能验证
./scripts/phase3-verify.sh         # HDFS 读写 + fsck 三副本
./scripts/phase3-mr.sh             # WordCount（YARN）

# 5) 运维演练（DataNode 宕机 / 副本不足 / 恢复）
./scripts/phase4-ops.sh

# 6) 升级为 HA（QJM 双 NameNode + ZKFC 自动切换）
./scripts/zk-setup.sh              # ZooKeeper myid + 启动
sudo ./scripts/deploy.sh conf:ha   # 下发 conf/hadoop/ha/*
sudo ./scripts/deploy.sh ha-init   # 清元数据→启 JN→format→bootstrap→formatZK→start-dfs
./scripts/phase5-ha-test.sh        # 停 Active NN，验证自动切主

# 7) 状态查看
./scripts/status.sh
hdfs haadmin -getAllServiceState
```

> ⚠️ `ha-init` 会清空 `/opt/hadoop/data/{dfs,journal}` 下的元数据（基础阶段的数据会丢），
> 这是实验环境重建动作，生产环境不可直接执行。详见 `report.md` 第 7 节。

## 5. 验证清单（对应交付证据）

| 编号 | 验证项 | 期望结果 | 证据 |
| --- | --- | --- | --- |
| V1 | 三节点主机名与 IP | 10/11/12 与主机名一一对应 | `screenshots/01-env/step01-hostname-ip-master.png` |
| V2 | master → slave1/2 免密 | 无需密码直接返回主机名 | `01-env/step02-ssh-nopass-master.png` |
| V3 | 时间同步 / JDK / 版本 | chrony 有 `^*` 源；1.8.0；3.3.6 | `01-env/step03-time-jdk-version-master.png` |
| V4 | hosts 与 workers | 三行主机；workers 含三台 | `01-env/step04-hosts-workers-master.png` |
| V5 | NameNode 格式化 | `Storage directory ... has been successfully formatted` | `02-hadoop/step01-namenode-format-master.png`、`evidence/02-format-namenode.log` |
| V6 | 进程矩阵 | master 7 个 daemon，slave1 6 个，slave2 4 个 | `02-hadoop/step02-jps-three-nodes-master.png` |
| V7 | HDFS 写读 | put 后 ls/cat 内容一致 | `02-hadoop/step03-hdfs-put-cat-master.png` |
| V8 | 三副本 | `Live_repl=3`、`Average block replication: 3.0` | `02-hadoop/step04-fsck-3replicas-master.png`、`evidence/10-fsck-3replicas.log` |
| V9 | MapReduce | job `completed successfully`，`FINISHED/SUCCEEDED` | `02-hadoop/step05-*.png`、`step06-*.png`、`evidence/11,12,13` |
| V10 | Web UI | 9870 Overview（active）、DataNode 列表、8088 集群页 | `02-hadoop/step07/08/09-*.png` |
| V11 | DataNode 宕机 | `Dead datanodes (1)`；`Live_repl=2`；`Under-replicated 100%` | `03-ops/step02/step03-*.png`、`evidence/22` |
| V12 | 副本恢复 | 节点回归后 `Live 3`、`Under-replicated 0`、`3.0` | `03-ops/step04-*.png`、`evidence/23` |
| V13 | 元数据目录 | fsimage / edits / seen_txid / VERSION | `03-ops/step05-fsimage-edits-master.png`、`evidence/24` |
| V14 | ZooKeeper 仲裁 | 1 leader + 2 follower | `04-ha/step01-zookeeper-quorum-master.png` |
| V15 | HA 初始状态 | nn1/nn2 一 active 一 standby | `04-ha/step02-ha-state-before-failover-master.png` |
| V16 | 自动切主 | 停 Active 后另一台 20 s 内变 active | `04-ha/step03/step04-*.png`、`evidence/43` |
| V17 | fencing 与切换日志 | sshfence 失败 → shell(/bin/true) → transition to active | `04-ha/step05-*.png`、`evidence/44` |
| V18 | 恢复与最终矩阵 | 原节点回归为 standby，进程完整 | `04-ha/step06/step07-*.png`、`evidence/45` |

## 6. 常见问题（按发生顺序）

| 现象 | 根因 | 处理 |
| --- | --- | --- |
| cloud-init 卡在 `Wait for Network to be Configured` | `user-data` 里的 `network:` 只在 config 阶段生效，init 阶段无网 | 在 seed ISO 中额外放 `network-config`（netplan v2），并更换 `instance-id` |
| `scp` 报 `subsystem request failed` | Windows OpenSSH 新版 scp 默认走 SFTP，旧版 sshd 未启用 | 使用 `scp -O`（legacy SCP 协议） |
| `/home/hadoop` 属主为 root，免密失效 | cloud-init 建用户后目录属主未跟随 | `sudo chown -R hadoop:hadoop /home/hadoop` |
| 脚本在 Linux 报 `No such file or directory`（明明存在） | Windows 保存的 `.sh` 是 CRLF 行尾，`/bin/bash^M` 不存在 | 上传前统一转 LF + UTF-8 无 BOM |
| 非交互 ssh 下 `hdfs: command not found` | 非登录 shell 不加载 `/etc/profile.d` | 远程命令统一写成 `. /etc/profile.d/hadoop.sh; hdfs ...` |
| WordCount 报 `Could not find or load main class ...MRAppMaster` | 容器内 `HADOOP_MAPRED_HOME` 为空，classpath 未解析 | 在 `mapred-site.xml` 设 `mapreduce.application.classpath`、`yarn-site.xml` 设 `yarn.application.classpath`（绝对路径） |
| 停一个 DataNode 后副本没有“自动补到别的节点” | 3 节点 + 副本 3，宕机后无空闲节点可承载新副本 | 属预期：只有节点回归后才回到 3 副本；要验证“跨节点重建”需 ≥4 个 DataNode |
| ZKFC 日志 `SshFenceByTcpPort ... unsuccessful` | 被 fence 的 NameNode 已退出，8020 端口已释放，sshfence 判定失败 | 配置了回落 `shell(/bin/true)`，隔离成功并完成切换（实验环境可接受） |
| 启动 HA 后 `hdfs dfs -ls /` 只剩 `/ha` | `ha-init` 清空了元数据目录 | 重新上传数据即可，属重建动作的预期结果 |

## 7. 说明与边界

- **安全**：仓库不含任何私钥、密码、Token。`scripts/` 中涉及的 SSH 密钥路径（`~/.ssh/id_ed25519`）仅为路径引用，
  密钥本体不入库；`.gitignore` 已排除 `*.pem`、`id_*`、`*.iso`、`*.vdi`、`logs/`。
- **可复现性**：`conf/` 与 `scripts/` 为参数化版本，节点清单集中在 `NODES` 变量与 `workers` 文件，增删节点只需改这两处。
- **参考来源**：Apache Hadoop 3.3.6 官方文档（HDFS High Availability Using the Quorum Journal Manager）、
  Apache ZooKeeper 3.8.4 官方文档、Hadoop: The Definitive Guide（第 4 版）第 3/10 章；
  二进制下载自清华大学 TUNA 镜像（Hadoop）与华为云镜像（ZooKeeper），未使用他人仓库代码。
