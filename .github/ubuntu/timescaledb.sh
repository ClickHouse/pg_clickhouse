#!/bin/bash

# This script installs the Apache 2 edition of TimescaleDB for the Postgres
# started by pgxn/postgres-action, then restarts Postgres to preload it. Run
# it as the user that owns the cluster, with PG_CONFIG, PGDATA, and PGLOGFILE
# set. It needs sudo to install packages.
#
# Timescale does not publish packages for every Postgres version. Without a
# package this script does nothing, and the timescaledb test skips.

set -e

PG_BIN=$("${PG_CONFIG:-pg_config}" --bindir)
PG_MAJOR=$("${PG_CONFIG:-pg_config}" --version | sed -E 's/^PostgreSQL ([0-9]+).*/\1/')
pkg="timescaledb-2-oss-postgresql-${PG_MAJOR}"
repo_url=https://packagecloud.io/timescale/timescaledb
keyring=/etc/apt/keyrings/timescaledb.gpg

printf "==== TimescaleDB for Postgres %s =====\n\n" "$PG_MAJOR"

# Prevent prompt for password.
export DEBIAN_FRONTEND=noninteractive

# https://www.tigerdata.com/docs/self-hosted/latest/install/installation-linux
sudo mkdir -p "$(dirname "$keyring")"
curl -fsSL --retry 5 --retry-all-errors "$repo_url/gpgkey" | sudo gpg --dearmor --yes -o "$keyring"
# shellcheck source=/dev/null
. /etc/os-release
printf 'deb [signed-by=%s] %s/%s/ %s main\n' "$keyring" "$repo_url" "$ID" "$VERSION_CODENAME" |
    sudo tee /etc/apt/sources.list.d/timescaledb.list >/dev/null
sudo apt-get update

if ! apt-cache show "$pkg" >/dev/null 2>&1; then
    printf "No %s package; skipping TimescaleDB\n" "$pkg"
    exit 0
fi

printf "~~~~ Installing %s ~~~~\n\n" "$pkg"
sudo apt-get install -y --no-install-recommends "$pkg"

printf "~~~~ Restarting Postgres %s ~~~~\n" "$PG_MAJOR"
cat >>"$PGDATA/postgresql.conf" <<CONF
shared_preload_libraries = 'timescaledb'
timescaledb.telemetry_level = off
CONF
"$PG_BIN/pg_ctl" -w -l "$PGLOGFILE" restart || { cat "$PGLOGFILE" && false; }
