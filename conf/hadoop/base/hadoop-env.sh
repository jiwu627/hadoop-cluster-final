# =====================================================================
# hadoop-env.sh  —— 显式声明 JAVA_HOME 与各守护进程 JVM 参数
# 说明：三节点均为 2C/2.5G 虚拟机，必须显式限堆，否则默认 1G/进程会 OOM
# =====================================================================
export JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export HADOOP_HOME=/opt/hadoop
export HADOOP_CONF_DIR=/opt/hadoop/etc/hadoop
export HADOOP_LOG_DIR=/opt/hadoop/logs
export HADOOP_PID_DIR=/opt/hadoop/pids
export HADOOP_IDENT_STRING=hadoop
export HADOOP_HEAPSIZE_MAX=512

export HADOOP_NAMENODE_OPTS="-Dhadoop.security.logger=INFO,RFAS -Xmx512m"
export HDFS_NAMENODE_OPTS="-Xmx512m"
export HDFS_DATANODE_OPTS="-Xmx384m"
export HDFS_JOURNALNODE_OPTS="-Xmx256m"
export HDFS_ZKFC_OPTS="-Xmx160m"
export YARN_RESOURCEMANAGER_OPTS="-Xmx384m"
export YARN_NODEMANAGER_OPTS="-Xmx256m"
export MAPRED_HISTORYSERVER_OPTS="-Xmx256m"

# ResourceManager 通过 YARN 运行容器时需要拿到 Hadoop 配置与 classpath，
# 由 yarn-site.xml 的 yarn.application.classpath / aux-services 保证，
# 这里确保子进程能继承 HADOOP_HOME。
export HADOOP_MAPRED_HOME=${HADOOP_HOME}
export HADOOP_COMMON_HOME=${HADOOP_HOME}
export HADOOP_HDFS_HOME=${HADOOP_HOME}
export YARN_HOME=${HADOOP_HOME}
