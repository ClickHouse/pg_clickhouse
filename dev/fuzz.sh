#!/bin/sh
# Run generated queries against foreign tables
#
# usage: dev/fuzz.sh setup
#        dev/fuzz.sh run QUERIES [SEED]
#
# setup  creates database "fuzz" with the tables of test/fuzz/schema.sql
# run    runs SQLsmith on them as role "fuzzer" and prints the seed to repeat
#        the run with
#
# Needs a running Postgres with pg_clickhouse installed, which the PG*
# environment variables point at, a ClickHouse server on localhost, and
# sqlsmith in PATH. Most generated queries fail with an error, and that is
# fine. The finding is a backend that dies: dev/sanitizers.sh check reads
# that from the server log, and the log has the query that did it.

set -eu

die() {
    echo "fuzz: $*" >&2
    exit 1
}

setup() {
    psql -X -q -d postgres -c "DROP DATABASE IF EXISTS fuzz" \
        -c "DROP ROLE IF EXISTS fuzzer" -c "CREATE DATABASE fuzz"
    psql -X -q -d fuzz -f "$(dirname "$0")/../test/fuzz/schema.sql"
}

run() {
    queries=$1 seed=${2:-$(date +%s)}
    echo "seed: $seed"
    out=$(mktemp)
    status=0
    # libpq takes host and port from the environment
    sqlsmith --target="dbname=fuzz user=fuzzer" --exclude-catalog \
        --max-queries="$queries" --seed="$seed" --verbose > "$out" 2>&1 ||
        status=$?
    # The end of the output has the error counts and the statistics
    tail -n 60 "$out"
    rm -f "$out"
    [ "$status" -eq 0 ] || die "sqlsmith exited with status $status"
}

[ $# -ge 1 ] || die "usage: $0 setup|run ..."
cmd=$1
shift
case "$cmd:$#" in
    setup:0) setup ;;
    run:1) run "$1" ;;
    run:2) run "$1" "$2" ;;
    *) die "usage: $0 setup|run ..." ;;
esac
