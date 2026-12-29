#!/usr/bin/env bash
# Starts the cluster from local builds and checks every layer: HDFS, YARN with MapReduce, the
# metastore, and Hive queries on Tez over the JDBC driver test tables from the original hs2 image.
#
#   tests/smoke.sh               # 2 datanodes, 2 nodemanagers, torn down at the end
#   KEEP_UP=1 tests/smoke.sh     # leave the cluster running afterwards
set -euo pipefail
cd "$(dirname "$0")/.."

datanodes=${DATANODES:-2}
nodemanagers=${NODEMANAGERS:-2}

finish() {
  local status=$?
  if (( status != 0 )); then
    docker compose ps -a
    docker compose logs --tail=80
  fi
  [[ -n ${KEEP_UP:-} ]] || docker compose down -v --remove-orphans
  exit "$status"
}
trap finish EXIT

step() { printf '\n== %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { [[ $2 == "$3" ]] || fail "$1: expected '$3', got '$2'"; echo "ok: $1 = $2"; }

on() { docker compose exec -T "$@"; }
beeline() {
  # beeline's terminal library needs a TTY unless it is told to use a dumb terminal.
  on -e HADOOP_CLIENT_OPTS=-Dorg.jline.terminal.provider=dumb hiveserver2 \
    beeline -u jdbc:hive2://localhost:10000 --silent=true --showHeader=false --outputformat=tsv2 "$@" 2>/dev/null
}

step "build and start: $datanodes datanodes, $nodemanagers nodemanagers"
docker compose up -d --build --wait --wait-timeout 900 --scale datanode="$datanodes" --scale nodemanager="$nodemanagers"

step "HDFS sees every datanode (issue #6)"
live=$(on namenode hdfs dfsadmin -report -live | sed -n 's/^Live datanodes (\([0-9]*\)).*/\1/p')
expect "live datanodes" "$live" "$datanodes"

step "YARN sees every nodemanager (issue #6)"
running=$(on resourcemanager yarn node -list 2>/dev/null | sed -n 's/^Total Nodes:\([0-9]*\).*/\1/p')
expect "running nodemanagers" "$running" "$nodemanagers"

step "a MapReduce job runs on YARN"
on namenode bash -c 'hdfs dfs -mkdir -p /smoke/in && hdfs dfs -put -f "$HADOOP_CONF_DIR"/*-site.xml /smoke/in/'
on namenode bash -c 'yarn jar "$HADOOP_HOME"/share/hadoop/mapreduce/hadoop-mapreduce-examples-*.jar wordcount /smoke/in /smoke/out' > /dev/null 2>&1 \
  || fail "wordcount job failed"
words=$(on namenode hdfs dfs -cat /smoke/out/part-r-00000 | wc -l | tr -d ' ')
(( words > 0 )) || fail "wordcount produced no output"
echo "ok: wordcount produced $words distinct words"

step "load the JDBC driver test tables"
for sql in images/hive/test-data/*.sql; do
  table=$(basename "$sql" .sql); table=${table//-/_}
  on hiveserver2 bash -c "hdfs dfs -mkdir -p /tmp/$table && hdfs dfs -put -f /opt/test-data/$(basename "$sql" .sql).csv /tmp/$table/"
  # -e rather than -f: with -f, beeline insists on a real terminal even when told to use a dumb one.
  beeline -e "$(cat "$sql")" > /dev/null || fail "creating $table"
done

step "Hive on Tez reads every table (issue #4: aggregates launch real jobs)"
for csv in images/hive/test-data/*.csv; do
  table=$(basename "$csv" .csv); table=${table//-/_}
  expect "rows in $table" "$(beeline -e "SELECT count(*) FROM $table" | tr -d '[:space:]')" "$(grep -c . "$csv")"
done
expect "array element"  "$(beeline -e "SELECT array_col[1] FROM array_test WHERE code = 1100")" "val2"
expect "map value"      "$(beeline -e "SELECT map_col[2] FROM map_test WHERE code = 1101")" "val22"
expect "struct field"   "$(beeline -e "SELECT male_0_4.num FROM struct_test WHERE code = 1100")" "90.0"
expect "latest date"    "$(beeline -e "SELECT max(col_date) FROM date_time_test")" "$(cut -d, -f1 images/hive/test-data/date-time-test.csv | sort | tail -1)"

step "hive and plain beeline work inside the hiveserver2 container (issue #7)"
# No JDBC URL or credentials on purpose: beeline-site.xml and beeline-hs2-connection.xml supply them.
for cli in hive beeline; do
  cli_output=$(on -e HADOOP_CLIENT_OPTS=-Dorg.jline.terminal.provider=dumb hiveserver2 \
    "$cli" --silent=true --showHeader=false --outputformat=tsv2 -e "SHOW TABLES" < /dev/null 2>&1)
  if grep -qE 'Enter (username|password)' <<< "$cli_output"; then fail "$cli prompted for credentials"; fi
  tables=$(grep -E '^[a-z_]+$' <<< "$cli_output" | sort | tr '\n' ' ')
  expect "tables seen by $cli with no URL" "$tables" "array_test data_type_test date_time_test map_test struct_test "
done

step "no SLF4J multiple-binding warnings"
slf4j=$( { docker compose logs metastore hiveserver2; on hiveserver2 hdfs dfs -ls /; } 2>&1 | grep -c 'SLF4J' || true)
expect "SLF4J lines in Hive logs and hdfs commands" "$slf4j" "0"

step "the cluster keeps its data across stop and start"
docker compose stop > /dev/null 2>&1
docker compose up -d --wait --wait-timeout 600 --scale datanode="$datanodes" --scale nodemanager="$nodemanagers" > /dev/null 2>&1
on namenode hdfs dfs -test -e /smoke/out/part-r-00000 || fail "HDFS lost data across stop and start"
expect "rows in map_test after restart" "$(beeline -e "SELECT count(*) FROM map_test" | tr -d '[:space:]')" "$(grep -c . images/hive/test-data/map-test.csv)"

printf '\nAll smoke tests passed.\n'
