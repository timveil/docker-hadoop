#!/usr/bin/env bash
# Creates or upgrades the metastore schema in Postgres, then starts the metastore. This replaces the
# old metastore-db image, which baked a hand-copied schema file into a custom Postgres image.
set -euo pipefail

schematool -dbType postgres -initOrUpgradeSchema
exec hive --service metastore
