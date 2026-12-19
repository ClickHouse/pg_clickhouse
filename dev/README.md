# pg_clickhouse Development Tools

This directory contains various scripts and configurations to assist with the
development of pg_clickhouse.

*   `bear.json`: [Bear Configuration](#bear-configuration)
*   `bear.yml`: [Bear Configuration](#bear-configuration)
*   `choci`: [Run Docker ClickHouse Server](#run-docker-clickhouse-server)
*   `configs`: Configuration files for `choci` and `runch`
*   `pg_try_exit.query`: `clang-query` lint run by pre-commit, flags `return`,
    `break`, or `continue` leaving a `PG_TRY` body
*   `README.md`: This file
*   `fuzz.sh`: [Fuzz with SQLsmith](#fuzz-with-sqlsmith)
*   `runch`: [Run Local ClickHouse Server](#run-local-clickhouse-server)
*   `sanitizers.sh`: [Test with Sanitizers](#test-with-sanitizers)
*   [`tpch`]: [TPC-H Benchmark Scripts](./tpch/README.md)
*   `type_table.awk`: [Data Type Table](#data-type-table)

## Run Local ClickHouse Server

Use `runch` to locally run a specific version of the ClickHouse server. For a
complete list of commands, run:

```sh
runch help
```

`runch` relies on [clickhousectl] to start or stop a local ClickHouse server
on the default ports (assuming [clickhousectl] is not currently running any
other servers). Useful for testing against a specific version of ClickHouse.
For example, to test pg_clickhouse against ClickHouse 23.8:

```sh
./dev/runch start 23.8
make installcheck
./dev/runch stop
```

Specify any version supported by [clickhousectl]. Currently defaults to
`26.6`.

## Run Docker ClickHouse Server

Use `choci` to run a specific version of ClickHouse in an OCI (Docker)
container. For a complete list of commands, run:

```sh
./dev/choci help
```

`choci` relies on [docker] to start or stop a ClickHouse server with the
default ports mapped to localhost. Useful for testing against a specific
version of ClickHouse. For example, to test pg_clickhouse against ClickHouse
23.8:

```sh
./dev/choci start 23.8
make installcheck
./dev/choci stop
```

Specify any tag supported by the [Docker image]. Defaults to `latest`.

For ClickHouse 26.3+, `choci start` also seeds an Iceberg warehouse and starts
a Python container serving its REST catalog on port 8181 inside ClickHouse's
network namespace. It waits for both services to accept requests. `choci stop`
removes both containers and their warehouse.

Build and [install](../README.md#compile-from-source) this checkout, then use a
running PostgreSQL instance you can connect to as a superuser. From repo root,
run catalog import tests with:

```sh
./dev/choci start 26.3
make installcheck TESTS=test/sql/import_lake.sql
./dev/choci stop
```

`runch start` does the same for a native server, seeding the warehouse under
its `user_files` directory and serving the catalog with host Python 3.10+.
`runch stop` stops the catalog:

```sh
./dev/runch start 26.3
make installcheck TESTS=test/sql/import_lake.sql
./dev/runch stop
```

## Test TLS Connections

`test/sql/tls.sql` connects to ClickHouse over TLS with both drivers. It needs
a ClickHouse server set up by `.github/ubuntu/tls.sh`, which CI runs before it
starts ClickHouse. The script creates a self-signed certificate, turns on the
TLS ports 8443 and 9440, and adds the certificate to the system trust store of
Ubuntu, because pg_clickhouse verifies the server against the system CAs.

Servers started by `runch` and `choci` are not set up this way, so the test
skips itself there and passes with the output in `test/expected/tls_1.out`.

## Test with Sanitizers

Use `sanitizers.sh` to run the tests on a Postgres built from source with
assertions and [AddressSanitizer]. PGXS compiles pg_clickhouse with the flags
of the Postgres it builds against, so the extension gets the same checks, and
`COPT` adds [UndefinedBehaviorSanitizer] for pg_clickhouse alone: Postgres has
undefined behavior of its own that it lives with. An invalid memory access,
undefined behavior, or a failed `Assert()` then stops the backend at the
faulty line with a report, also where a regular build would return a result.
On Postgres 18 and later the cluster also copies every parse and plan tree,
and writes it out and reads it back, which finds trees that the plan cache or
a parallel worker would get wrong. The `🧼 Sanitizers` CI job runs these
steps:

```sh
dev/sanitizers.sh build "$(dev/sanitizers.sh tag 19)" ~/pgsan
mkdir /tmp/sanitizers
export $(dev/sanitizers.sh env /tmp/sanitizers)
export PG_CONFIG=~/pgsan/bin/pg_config PGUSER=postgres PGPORT=55432
dev/sanitizers.sh start ~/pgsan /tmp/pgsan-data
make install
make installcheck
dev/sanitizers.sh check /tmp/pgsan-data /tmp/sanitizers
```

Building Postgres requires `bison`, `flex`, and the development packages of
`readline`, `zlib`, `openssl`, and `icu`. The tests also need the [re2] and
[vector] extensions installed in `~/pgsan`. The `check` command prints the
sanitizer reports from `/tmp/sanitizers` and from the server log, and the
failed assertions, and fails if it finds any.

## Fuzz with SQLsmith

Use `fuzz.sh` to run queries generated by [SQLsmith] against foreign tables.
`setup` creates database `fuzz` with ClickHouse tables of many types as
foreign tables, local copies of them, and role `fuzzer`, which may only read
them. `run` sends the queries as that role:

```sh
dev/fuzz.sh setup
dev/fuzz.sh run 100000
```

Most generated queries fail with an error, and that is expected. The finding
is a backend that dies. Run it on the [sanitizer build](#test-with-sanitizers)
to also catch memory errors and failed assertions, and read the result with
`dev/sanitizers.sh check`; the server log names the query. `run` prints its
seed, and `dev/fuzz.sh run 100000 SEED` repeats the same queries.

The `🎲 Fuzz` workflow does this weekly on the sanitizer build, and on demand
with a number of queries and a seed of choice. It is not part of the checks
of a pull request, because it finds old bugs at random.

## Data Type Table

Run `make type-table` to regenerate the data type table in
[doc/pg_clickhouse.md](../doc/pg_clickhouse.md):

```sh
make type-table
```

## Bear Configuration

Configuration files for [Bear], used to generate the `compile_commands.json`
file:

```sh
make compile_commands.json
```

This file is used by the `clang-tidy` and `lint` targets to analyze the
pg_clickhouse source code to report issues. The pg_clickhouse project converts
enables all warnings and converts them to errors, but this configuration gives
`clang-tidy` indigestion. We use the Bear configuration to disable all errors
to avoid this issue.

There are currently two files:

*   `bear.yml` works with Bear 4 and later, the current release
*   `bear.json` works with Bear 3, which ships with Debian

The `compile_commands.json` target determines which to use.

  [clickhousectl]: https://clickhouse.com/docs/interfaces/cli "ClickHouse Docs: clickhousectl"
  [Docker image]: https://hub.docker.com/r/clickhouse/clickhouse-server
    "clickhouse/clickhouse-server on DockerHub"
  [Bear]: https://github.com/rizsotto/Bear "Bear generates a compilation database for Clang tooling"
  [AddressSanitizer]: https://github.com/google/sanitizers/wiki/AddressSanitizer
  [UndefinedBehaviorSanitizer]: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
  [SQLsmith]: https://github.com/anse1/sqlsmith "SQLsmith: a random SQL query generator"
  [re2]: https://pgxn.org/dist/re2/ "re2 on PGXN"
  [vector]: https://pgxn.org/dist/vector/ "vector on PGXN"
