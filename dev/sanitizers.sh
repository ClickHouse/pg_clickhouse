#!/bin/sh
# Test on Postgres built with assertions and AddressSanitizer, and with
# UndefinedBehaviorSanitizer for pg_clickhouse
#
# usage: dev/sanitizers.sh tag MAJOR
#        dev/sanitizers.sh build TAG PREFIX
#        dev/sanitizers.sh env REPORTS
#        dev/sanitizers.sh start PREFIX PGDATA
#        dev/sanitizers.sh check PGDATA REPORTS
#
# tag    prints the latest release tag of a Postgres major version
# build  compiles that tag with its contrib modules and installs it in PREFIX
# env    prints the sanitizer options to export for the server and its tools,
#        and the flag that make adds when it compiles pg_clickhouse
# start  creates a cluster in PGDATA and starts it, with the node tree
#        checks of Postgres 18 and later turned on
# check  fails if an assertion failed, a backend died, or a sanitizer
#        left a report in REPORTS

set -eu

repo=https://github.com/postgres/postgres.git

# Postgres gets AddressSanitizer, and PGXS passes its flags on to
# pg_clickhouse. UndefinedBehaviorSanitizer is for pg_clickhouse alone, through
# COPT: Postgres has undefined behavior of its own that it lives with, such as
# a shift count out of range in int4shl(), and a generated query finds it.
sanitize="-fsanitize=address -fno-omit-frame-pointer"

die() {
    echo "sanitizers: $*" >&2
    exit 1
}

tag() {
    major=$1
    found=$(git ls-remote --tags --refs "$repo" "REL_${major}_*" |
        sed 's|.*refs/tags/||' | grep -E "^REL_${major}_[0-9]+\$" | sort -V | tail -n 1)
    [ -n "$found" ] || die "no release of Postgres $major in $repo"
    echo "$found"
}

# Postgres keeps memory until exit by design and measures stack depth by
# address, so skip leak detection and keep locals on the real stack. Reports
# go to files in the directory if given, to standard error otherwise.
options() {
    asan=detect_leaks=0:detect_stack_use_after_return=0:abort_on_error=1
    ubsan=print_stacktrace=1:halt_on_error=1:abort_on_error=1
    if [ $# -gt 0 ]; then
        asan=$asan:log_path=$1/asan
        ubsan=$ubsan:log_path=$1/ubsan
    fi
    echo "ASAN_OPTIONS=$asan"
    echo "UBSAN_OPTIONS=$ubsan"
    # Read by the Postgres makefiles; halt_on_error above makes it fatal
    echo "COPT=-fsanitize=undefined"
}

build() {
    tag=$1 prefix=$2
    src=$(mktemp -d)
    git clone --quiet --depth 1 --branch "$tag" "$repo" "$src"
    cd "$src"
    # Programs built here also run here, such as zic
    # shellcheck disable=SC2046 # one NAME=VALUE word per line, no spaces
    export $(options)
    unset COPT
    ./configure --quiet --prefix="$prefix" --enable-cassert --enable-debug --with-openssl \
        CFLAGS="-O1 $sanitize" LDFLAGS="$sanitize"
    make -s -j "$(getconf _NPROCESSORS_ONLN)" world-bin
    make -s install-world-bin
}

start() {
    prefix=$1 data=$2
    "$prefix/bin/initdb" -D "$data" -A trust -U "${PGUSER:-postgres}" --encoding=UTF8 --no-sync > /dev/null
    # Copy every parse and plan tree, and write it out and read it back, to
    # catch trees that the plan cache or a parallel worker would get wrong.
    for check in debug_copy_parse_plan_trees debug_write_read_parse_plan_trees \
        debug_raw_expression_coverage_test; do
        if "$prefix/bin/postgres" -D "$data" -C "$check" > /dev/null 2>&1; then
            echo "$check = on" >> "$data/postgresql.conf"
        fi
    done
    "$prefix/bin/pg_ctl" -D "$data" -l "$data/server.log" -w start
}

check() {
    data=$1 reports=$2 failed=0
    # A report can also end up in the server log, with its stack below it
    if grep -E -A 12 'TRAP: |runtime error: |ERROR: AddressSanitizer' \
        "$data/server.log" | head -n 200 | grep .; then
        failed=1
    fi
    if grep -E -A 1 'was terminated by signal' "$data/server.log"; then
        failed=1
    fi
    for report in "$reports"/*; do
        [ -e "$report" ] || continue
        printf '\n==== %s ====\n' "$report"
        cat "$report"
        failed=1
    done
    [ "$failed" -eq 0 ] || die "see the reports above"
}

[ $# -ge 1 ] || die "usage: $0 tag|build|env|start|check ..."
cmd=$1
shift
case "$cmd:$#" in
    tag:1) tag "$1" ;;
    build:2) build "$1" "$2" ;;
    env:1) options "$1" ;;
    start:2) start "$1" "$2" ;;
    check:2) check "$1" "$2" ;;
    *) die "usage: $0 tag|build|env|start|check ..." ;;
esac
