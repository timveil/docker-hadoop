#!/usr/bin/env bash
# Puts the Tez runtime in HDFS for YARN containers to download, then starts HiveServer2.
set -euo pipefail

hdfs dfs -mkdir -p /apps/tez /warehouse /tmp/hive
if ! hdfs dfs -test -e /apps/tez/tez.tar.gz; then
  echo "start-hiveserver2: uploading Tez to hdfs:///apps/tez"
  hdfs dfs -put "$TEZ_HOME/share/tez.tar.gz" /apps/tez/
fi

exec hiveserver2
