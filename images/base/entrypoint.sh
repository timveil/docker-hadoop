#!/usr/bin/env bash
# Writes environment variables into Hadoop and Hive XML config files, then runs the container's command.
#
#   HDFS_CONF_dfs_replication=1   becomes   dfs.replication=1   in hdfs-site.xml
#
# After the prefix: ___ becomes '-', __ becomes '_', and _ becomes '.'
set -euo pipefail

xml_escape() {
  local s=$1
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  printf '%s' "$s"
}

property_name() {
  local n=${1//___/-}
  n=${n//__/$'\x01'}
  n=${n//_/.}
  printf '%s' "${n//$'\x01'/_}"
}

configure() {
  local file=$1 prefix=$2
  local vars=() var
  for var in $(compgen -e); do
    [[ $var == "${prefix}_"* ]] && vars+=("$var")
  done
  (( ${#vars[@]} )) || return 0
  [[ -f $file ]] || { echo "entrypoint: ${prefix}_* is set but $file does not exist" >&2; exit 1; }

  # Always start from the file as the image shipped it, so restarting a container never duplicates properties.
  [[ -f $file.orig ]] || cp "$file" "$file.orig"

  local properties="" name shown
  for var in "${vars[@]}"; do
    name=$(property_name "${var#"${prefix}_"}")
    shown=${!var}
    [[ ${name,,} == *password* ]] && shown='********'
    echo "entrypoint: $(basename "$file"): $name=$shown"
    properties+="  <property><name>${name}</name><value>$(xml_escape "${!var}")</value></property>"$'\n'
    unset "$var"
  done

  local line out=""
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == *"</configuration>"* ]] && out+=$properties
    out+="$line"$'\n'
  done < "$file.orig"
  printf '%s' "$out" > "$file"
}

configure "$HADOOP_CONF_DIR/core-site.xml" CORE_CONF
configure "$HADOOP_CONF_DIR/hdfs-site.xml" HDFS_CONF
configure "$HADOOP_CONF_DIR/yarn-site.xml" YARN_CONF
configure "$HADOOP_CONF_DIR/mapred-site.xml" MAPRED_CONF
configure "$HADOOP_CONF_DIR/httpfs-site.xml" HTTPFS_CONF
configure "$HADOOP_CONF_DIR/kms-site.xml" KMS_CONF
if [[ -n ${HIVE_CONF_DIR:-} ]]; then
  configure "$HIVE_CONF_DIR/hive-site.xml" HIVE_SITE_CONF
fi

exec "$@"
