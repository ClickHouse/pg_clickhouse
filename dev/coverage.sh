#!/bin/sh
# Line coverage of `make COVERAGE=1` builds, per CI lane and merged
#
# usage: dev/coverage.sh stop
#        dev/coverage.sh collect OUTDIR "SOURCE..."
#        dev/coverage.sh report LCOV OUTDIR "SOURCE..."
#        dev/coverage.sh merge OUTDIR LANESDIR LANE...
#
# Stop runner-owned cluster from pgxn/postgres-action before collecting.

set -eu
export LC_ALL=C

merge_lcov=vendor/pg-clickhouse-c/clickhouse-c/tools/lcov_merge.awk
summarize_lcov=vendor/pg-clickhouse-c/tools/lcov_summary.awk

die() {
    echo "coverage: $*" >&2
    exit 1
}

stop() {
    : "${PGDATA:?set to PostgreSQL data directory}"
    : "${PGLOGFILE:?set to PostgreSQL server log}"
    bindir=$("${PG_CONFIG:-pg_config}" --bindir)
    # Fast shutdown runs libgcov exit handlers in active backends.
    "$bindir/pg_ctl" -D "$PGDATA" -m fast -w stop
    if grep -E '^(libgcov )?profiling( error)?:|was terminated by signal|terminating any other active server processes' "$PGLOGFILE"; then
        die "$PGLOGFILE shows lost or unwritable counters"
    fi
}

# Read .gcno and .gcda with gcov from same GCC release as $CC
gcov_tool() {
    gcov=$(echo "${CC:-gcc}" | sed 's/gcc/gcov/')
    want=$("${CC:-gcc}" -dumpfullversion)
    have=$("$gcov" --version | head -n 1)
    [ "${have##* }" = "$want" ] || die "$gcov reports $have, ${CC:-gcc} is $want"
    echo "$gcov"
}

collect() {
    out=$1
    root=$(pwd -P)
    gcov=$(gcov_tool)
    mkdir -p "$out"
    {
        echo "revision=$(git rev-parse HEAD)"
        echo "lane=${LANE:-local}"
        echo "runs=${RUNS:-unknown}"
        echo "pg=$("${PG_CONFIG:-pg_config}" --version)"
        echo "ch=$(clickhouse-server --version 2>/dev/null || echo unknown)"
        echo "cc=$("${CC:-gcc}" --version | head -n 1)"
        echo "gcov=$("$gcov" --version | head -n 1)"
        echo "sources=$2"
    } > "$out/meta.txt"

    # Relocated counters mirror absolute object paths, GCOV_PREFIX_STRIP unset
    if [ -n "${GCOV_PREFIX:-}" ] && [ -d "$GCOV_PREFIX$root/src" ]; then
        cp -R "$GCOV_PREFIX$root/src/." src/
    fi

    # Count objects without runtime counters as missed.
    lcov --quiet --gcov-tool "$gcov" --capture --initial --directory src --output-file "$out/base.info"
    if [ -n "$(find src -name '*.gcda')" ]; then
        lcov --quiet --gcov-tool "$gcov" --capture --directory src --output-file "$out/run.info"
        lcov --quiet --add-tracefile "$out/base.info" --add-tracefile "$out/run.info" --output-file "$out/all.info"
    else
        echo "coverage: no .gcda counters under src" >&2
        cp "$out/base.info" "$out/all.info"
    fi

    # Drop job-specific root so lanes merge by repository path
    awk -v root="$root/" 'index($0, "SF:" root) == 1 { $0 = "SF:" substr($0, length(root) + 4) } 1' \
        "$out/all.info" > "$out/lcov.info"
    rm -f "$out/base.info" "$out/run.info" "$out/all.info"
    status=0
    report "$out/lcov.info" "$out" "$2" || status=1
    rm -f "$out/src.lcov"

    # Installed module must be this build, with no bitcode for JIT to inline
    lib=$("${PG_CONFIG:-pg_config}" --pkglibdir)
    cmp pg_clickhouse.so "$lib/pg_clickhouse.so" || status=1
    if [ -e "$lib/bitcode/pg_clickhouse.index.bc" ]; then
        echo "coverage: $lib/bitcode has uninstrumented pg_clickhouse" >&2
        status=1
    fi
    return $status
}

report() (
    out=$2
    mkdir -p "$out" || return
    status=0
    awk -F: -v sources="$3" -v max="${MAX_MISSED_LINES:-}" '
        function fail(msg) {
            print "coverage: " msg > "/dev/stderr"
            failed = 1
        }
        /^SF:/ {
            file = substr($0, 4)
            in_src = file ~ /^src\//
            hits = 0
        }
        !in_src { next }
        /^LF:/ { lines[file] = $2; total += $2 }
        /^LH:/ { hits = $2; covered += $2 }
        /^end_of_record$/ {
            if ((getline line < file) < 0) fail(file " not in checkout")
            close(file)
            if (lines[file] > 0 && hits == 0)
                fail(file " has " lines[file] " lines, none hit")
        }
        { print }
        END {
            n = split(sources, s, " ")
            for (i = 1; i <= n; i++)
                if (!lines[s[i]]) fail(s[i] " compiled but missing from report")
            if (!total) fail("empty src/ inventory")
            if (max != "" && total - covered > max + 0)
                fail(total - covered " missed src/ lines exceed ceiling " max)
            exit failed
        }
    ' "$1" > "$out/src.lcov" || status=1

    : > "$out/uncovered.txt" || return
    awk -v min=0 -v missing="$out/uncovered.txt" -f "$summarize_lcov" \
        "$out/src.lcov" > "$out/summary.txt" || status=1
    cat "$out/summary.txt" || return
    return "$status"
)

# Value of KEY in lane metadata FILE
meta() {
    sed -n "s/^$1=//p" "$2"
}

merge() {
    out=$1
    lanes=$2
    shift 2
    [ $# -gt 0 ] || die "no lanes to merge"
    incomplete=
    for lane; do
        if [ ! -f "$lanes/$lane/meta.txt" ] || [ ! -s "$lanes/$lane/lcov.info" ]; then
            echo "coverage: lane $lane lacks meta.txt or lcov.info" >&2
            incomplete=1
        fi
    done
    for dir in "$lanes"/*; do
        [ -e "$dir" ] || continue
        case " $* " in
            *" ${dir##*/} "*) ;;
            *) echo "coverage: unexpected lane ${dir##*/}" >&2 && incomplete=1 ;;
        esac
    done
    [ -z "$incomplete" ] || die "lane coverage incomplete"

    status=0
    head=$(git rev-parse HEAD)
    first=$lanes/$1/meta.txt
    mkdir -p "$out/lanes"
    : > "$out/lanes.txt"
    for lane; do
        m=$lanes/$lane/meta.txt
        [ "$(meta revision "$m")" = "$head" ] || { echo "coverage: lane $lane built another revision" >&2 && status=1; }
        for key in cc gcov sources; do
            [ "$(meta "$key" "$m")" = "$(meta "$key" "$first")" ] || { echo "coverage: lane $lane $key differs from $1" >&2 && status=1; }
        done
        for run in $(meta runs "$m"); do
            [ "${run#*=}" = success ] || { echo "coverage: lane $lane run $run" >&2 && status=1; }
        done
        mkdir -p "$out/lanes/$lane"
        cp "$m" "$lanes/$lane/summary.txt" "$lanes/$lane/uncovered.txt" "$out/lanes/$lane/"
        printf '%-28s %s  %s\n' "$lane" "$(grep '^TOTAL ' "$lanes/$lane/summary.txt")" "$(meta runs "$m")" >> "$out/lanes.txt"
    done

    awk -f "$merge_lcov" "$lanes"/*/lcov.info > "$out/merged.lcov"
    report "$out/merged.lcov" "$out" "$(meta sources "$first")" || status=1

    genhtml --quiet --legend --title "pg_clickhouse $(git rev-parse --short HEAD)" \
        --output-directory "$out/html" "$out/src.lcov" || status=1
    rm -f "$out/src.lcov"
    return $status
}

[ $# -gt 0 ] || die "usage: see $0"
cmd=$1
shift
case $cmd in
    stop | collect | report | merge) "$cmd" "$@" ;;
    *) die "unknown command $cmd" ;;
esac
