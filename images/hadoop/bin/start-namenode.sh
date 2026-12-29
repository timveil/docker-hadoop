#!/usr/bin/env bash
# Formats HDFS only on the NameNode's first start. The original script formatted on every start,
# which gave HDFS a new cluster ID each restart and made the DataNodes refuse to rejoin.
set -euo pipefail

name_dir=$(hdfs getconf -confKey dfs.namenode.name.dir)
name_dir=${name_dir#file://}

if [[ ! -f $name_dir/current/VERSION ]]; then
  echo "start-namenode: formatting $name_dir"
  hdfs namenode -format -nonInteractive -clusterId "${CLUSTER_NAME:-docker-hadoop}"
fi

exec hdfs namenode
