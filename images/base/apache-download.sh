#!/usr/bin/env bash
# Downloads a release from the permanent Apache archive, checks it against the published checksum,
# and unpacks it into a directory. archive.apache.org keeps every release forever; the faster
# dlcdn mirrors drop old versions, which would break this frozen build.
#
#   apache-download.sh hive/hive-4.2.1/apache-hive-4.2.1-bin.tar.gz sha256 /opt/hive
set -euo pipefail

path=$1 algorithm=$2 destination=$3
url="https://archive.apache.org/dist/$path"
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

curl -fsSL --retry 5 "$url" -o "$workdir/release.tar.gz"
expected=$(curl -fsSL --retry 5 "$url.$algorithm" | grep -oiE '[0-9a-f]{64,128}' | head -1)
actual=$("${algorithm}sum" "$workdir/release.tar.gz" | cut -d' ' -f1)
if [[ ${expected,,} != "$actual" ]]; then
  echo "apache-download: checksum mismatch for $url" >&2
  exit 1
fi

mkdir -p "$destination"
tar -xzf "$workdir/release.tar.gz" -C "$destination" --strip-components=1
