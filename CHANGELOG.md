# Changelog

All notable changes to this project will be documented in this file. It uses the
[Keep a Changelog] format, and this project adheres to [Semantic Versioning].

  [Keep a Changelog]: https://keepachangelog.com/en/1.1.0/
  [Semantic Versioning]: https://semver.org/spec/v2.0.0.html
    "Semantic Versioning 2.0.0"

## [v0.11.2] — Unreleased

### ⚡ Improvements

*   Added support for pushing down `GROUPING SETS`, `ROLLUP`, `CUBE`, and
    `GROUPING()` in ClickHouse 26.6 and later. `GROUPING()` aggregates execute
    in Postgres for earlier ClickHouse versions. For array keys and other
    types that cannot be `Nullable`, grouping sets return empty values instead
    of `NULL` when leaving out those keys ([#465]).
*   Run `char_length()`, `character_length()`, `floor()`, `ceil()`, and
    `ceiling()` in ClickHouse. Run `replace()` there on ClickHouse 24.10+
    ([#477]).
*   Run `erf()`, `erfc()`, `cbrt()`, `trunc()`, `sign()`, `position()`,
    `left()`, `right()`, `crc32()`, `to_hex()`, and `to_bin()` in ClickHouse
    ([#479]).
*   Added support for pushing down the JSON/JSONB `#>` and `#>>` path
    operators when the path is a constant `text[]` with no `NULL` or numeric
    elements. Chained JSON paths such as `(data -> 'a') ->> 'b'` now
    evaluate in Postgres instead of failing in ClickHouse. Thanks to @deeox
    for the PR ([#470])!
*   Added support for ClickHouse [DataLakeCatalog] databases to
    `IMPORT FOREIGN SCHEMA`, including Iceberg REST catalogs ([#408]).
*   Added support for the ClickHouse `Int512`, `UInt512`, `Decimal512`, and
    `MultiPoint` data types, `QBit` of `Int8`, and the `QBit` stride argument
    ([#612]).
*   Reduced the CPU time spent on each row fetched from ClickHouse by a factor of
    1.7 to 8, depending on the columns. A scan no longer builds a tuple with
    every column of the foreign table for each row, and it reads the clock
    only for `EXPLAIN (ANALYZE)` ([#507]).
*   The planner now better estimates ClickHouse costs for various query
    patterns. Previously every remote query had nearly the same cost, a sorted
    one the lowest, so Postgres often fetched and sorted the rows of a table
    to group itself instead of pushing down an aggregate. Costs in `EXPLAIN`
    output have changed ([#510]).
*   Added the `tls_server_name` option to `CREATE SERVER` and `ALTER SERVER`
    to set the name sent as TLS Server Name Indication (SNI) and matched
    against the server certificate, so that `host` can be an IP address or a
    DNS name that differs from the name on the certificate, such as a private
    endpoint for a ClickHouse Cloud service. Defaults to the value from
    `host`. Applies to both drivers, and the `secure` option's `auto` mode
    uses TLS whenever `tls_server_name` is set. Both drivers now accept an
    IPv6 address in `host` and `tls_server_name` with or without brackets, as
    in `[::1]` or `::1` ([#462]).
*   Ungrouped `sum()`, `avg()`, `min()`, and `max()` now run in ClickHouse as
    `if(count() = 0, NULL, sum(x))` in place of `sumOrNull(x)`. ClickHouse can
    answer the plain functions from the metadata and statistics of its data
    parts, such as the minimum and maximum of a key column, without reading
    the table, but not their `-OrNull` forms. Results are the same ([#643]).

### 🐞 Bug Fixes

*   Fixed pushdown of `lead()` and `lag()` by omitting window frame clauses.
    ClickHouse rejects these clauses, and Postgres ignores them for these
    functions ([#475]).
*   Fixed ClickHouse errors when casting through `text` to `varchar` or
    `numeric`. These casts previously sent `FixedString` without a length or
    `Decimal` without a precision ([#476]).
*   Fixed errors in ClickHouse queries such as `current_date - date(ts)`.
    Since v0.11.1, casting a timestamp to `date` produces a `Date32` value.
    ClickHouse rejects `-` on `Date32`, so pg_clickhouse now uses `dateDiff()`
    to count days between dates and sends date literals as `Date32` ([#483]).
*   `CREATE SERVER` and `ALTER SERVER` now reject invalid `port`, `driver`,
    and `compression` values, which were previously ignored or failed on
    connect. A server that already stores an invalid value raises an error on
    connect, and will not restore from a dump, until fixed with `ALTER SERVER`.
    Thanks to Kevin Biju for the patch ([#478])!
*   Fixed `EXISTS` subqueries that could return too few rows in ClickHouse.
    For `EXISTS` and `NOT EXISTS`, pg_clickhouse now puts conditions such as
    `lines.num <> orders.id` in the join's `ON` clause. Postgres runs these
    joins locally with ClickHouse versions before 26.3 ([#347]).
*   Postgres now runs `EXISTS` joins locally when a filter cannot run in
    ClickHouse. When Postgres rewrites `LEFT JOIN ... IS NULL` as an anti
    join, pg_clickhouse keeps `WHERE` filters after the join so matching
    rows do not appear unmatched ([#494]).
*   Fixed a crash of the backend when reading a `Map` or an `Array` of
    `Tuple`s that is itself a field of a `Tuple`, such as a `Map` of `Map`s or
    a `Nested` inside a `Nested`, and an invalid memory read when inserting a
    multi-dimensional array into a one-dimensional `Array` column
    ([#612]).
*   Fixed a crash of the backend when planning a `regr_*()` aggregate in a
    subquery of a query on a foreign table ([#566]).
*   Fixed a crash of the backend on Postgres 14, 15, and 16 when an error
    followed the parsing of a `port` option, such as a failed connection to a
    server with that option ([#509]).
*   `clickhouse_query()`, `clickhouse_perform()`, and
    `clickhouse_server_version()` now require the `USAGE` privilege on the
    foreign server they name, in addition to `EXECUTE` on the function. Run
    `GRANT USAGE ON FOREIGN SERVER` for roles that call them on a server they
    do not own ([#608]).
*   Fixed wrong results when a `LATERAL` subquery refers to an outer table in
    an expression that Postgres computes at the scan of a foreign table, for
    example on the nullable side of an outer join. The scan read a column of
    the foreign row in place of the outer value ([#616]).
*   Fixed ClickHouse syntax errors for `EXISTS` and `IN` subqueries that
    contain a join. pg_clickhouse now sends the inner join as a subquery
    ([#626]).
*   Fixed wrong results from clauses that were dropped or misread when pushed
    down. `FETCH FIRST ... WITH TIES`, a `NULL` or negative `LIMIT` or
    `OFFSET`, window frames with `EXCLUDE`, and filters on a window function
    in a subquery, such as `WHERE rn <= 1`, now run in Postgres ([#610]).
*   Fixed a potential symbol conflict with postgres_fdw ([#489]).
*   Fixed the planner cost of a pushed-down `LIMIT`, which was negative. It
    made Postgres re-run a ClickHouse subquery such as
    `x IN (SELECT ... ORDER BY ... LIMIT n)` for every row of the outer query
    ([#506]).
*   Fixed `unexpected eof` errors from the binary driver in queries where
    Postgres left the result of a ClickHouse query unread for more than five
    minutes, for example while building a hash table for a join or holding a
    cursor open. pg_clickhouse now sends `send_timeout 86400` with its
    built-in settings ([#508]).
*   Fixed joins in ClickHouse that returned rows although a `WHERE` condition
    without a column of the joined tables, such as `current_user = 'x'` or a
    boolean parameter, was false. Affects Postgres 17 and later ([#565]).
*   Fixed a crash of the backend when planning a query that groups and sorts
    by a `COALESCE()` with a cast to `text` inside, such as `coalesce(a::text,
    'none')` ([#567]).
*   Fixed ClickHouse errors when pushing down `array_fill()`. ClickHouse now
    receives a single constant, non-null length. Postgres evaluates other
    cases locally ([#623]).
*   Fixed silent `NULL` results when Postgres runs ClickHouse-only aggregates
    such as `uniq()` and `quantile()` locally with no rows or only `NULL`
    inputs. These cases now raise a pushdown error ([#622]).
*   Fixed crash on window function over an aggregate with no `GROUP BY`,
    executing locally instead ([#625]).
*   Fixed an `unexpected expression in subquery output` error for a `FULL JOIN`
    with a filtered input on Postgres 16 and later. Thanks to Shichao Jin for
    the PR ([#629])!
*   Fixed the `http` driver keeping ClickHouse version 0.0.0 for the life of a
    connection after a failed version lookup, which turned off pushdown and
    broke reads of `JSON` columns. A failed lookup is now retried, and a
    `default_format` setting of the ClickHouse user no longer makes the lookup
    fail. Thanks to Rami Abdelrazzaq for the fix ([#630])!
*   Fixed incorrect results when Postgres pushed string functions down to
    ClickHouse. `lower()` and `upper()` now only change ASCII under `C`/`POSIX`
    collations. Functions such as `length()` and `substring()` count characters
    correctly in non-UTF-8 databases. `ltrim()`, `rtrim()`, and `btrim()`
    no longer split UTF-8 characters ([#624]).
*   Fixed `AT TIME ZONE` errors in ClickHouse for offsets and abbreviations
    such as `UTC+3`, `-05:00`, and `PST`. Use fixed offset year-round for
    `CET`, `EET`, `MET`, and `WET`, as in Postgres. Handle conversions in
    Postgres when the time zone can vary by row or has no ClickHouse
    equivalent ([#632]).
*   When ClickHouse closes an idle connection, the `binary` driver now
    reconnects instead of failing with `Broken pipe` ([#631]).
*   Fixed ClickHouse errors when pushing down `concat_ws()`,
    `array_to_string()`, `split_part()`, `string_to_array()`, and
    `string_agg()` with a separator that is not a constant or is `NULL`.
    Postgres now evaluates these locally ([#633]).
*   `INSERT` into a foreign table no longer sends the built-in settings, such
    as `join_use_nulls 1` and `final 1`. ClickHouse applied them to the
    materialized views of the table, which could fail the `INSERT` after
    storing its rows, or change the rows a view stored ([#634]).
*   Fixed date and timestamp arithmetic with a computed interval, such as
    `date + n * interval '1 day'`, which added 86400 days per `n`, and errors
    for intervals with months in expressions such as `n * interval '1 month'`.
    Postgres now evaluates these expressions, as well as comparisons with an
    interval constant that has months or a fraction of a second ([#635]).
*   Fixed the `http` driver cutting each setting off at about 500 bytes, which
    could silently change the results of a query ([#640]).
*   Fixed an invalid `pg_clickhouse.session_settings` value set before the
    library loaded, such as with `ALTER ROLE ... SET`, breaking the session.
    Postgres now warns and uses the default ([#639]).
*   Fixed `pg_clickhouse.session_settings` and the `settings` options refusing
    a space before a comma, or making the comma part of the next name, when
    the value before it is not quoted ([#639]).
*   Fixed `string_agg()` with `FILTER`, which failed with a ClickHouse error
    because the condition was not sent ([#641]).
*   Fixed a `CASE` on a boolean value, such as `CASE col WHEN true`, which
    failed with "unsupported expression type for deparse" ([#642]).
*   `UPDATE` and `DELETE` with a condition that is always false, such as
    `WHERE false` or `WHERE id = NULL`, now change no rows instead of raising an
    error ([#637]).
*   Fixed `EXPLAIN` without `ANALYZE` failing with `user mapping not found` when
    the server has no user mapping ([#638]).
*   Fixed pushdown of `timestamp` and `timestamptz` arrays, such as
    `ts IN (...)`, which failed with a ClickHouse error ([#650]).
*   Fixed `LEFT`, `RIGHT`, and `FULL` joins over another join, which failed
    with a ClickHouse syntax error ([#651]).
*   Fixed queries with window functions and `DISTINCT` or a set-returning
    function, which failed with "WindowFunc found in non-WindowAgg plan
    node" ([#653]).
*   Fixed pushed-down aggregates returning `NaN`, `0`, or `-1` instead of
    `NULL` over no rows, and sample aggregates such as `stddev_samp` returning
    `NaN` over one row ([#654]).
*   Fixed pushed-down `LIKE` and `ILIKE` matching differently when a pattern
    has a backslash before an ordinary character ([#655]).
*   Fixed pushed-down `greatest`, `coalesce`, `CASE`, and `IS DISTINCT FROM`
    failing with a `date`, `timestamp`, `time`, or `uuid` constant, and errors
    from `infinity` values and `date + time` ([#656]).
*   Fixed pushed-down correlated subqueries with `count`, which returned
    `NULL` instead of the value over no rows for rows without matches
    ([#652]).

### 🚀 Distribution

*   Updated the Postgres 19 OCI image to 19.0.

  [v0.11.2]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.11.1...v0.11.2
  [DataLakeCatalog]: https://clickhouse.com/docs/engines/database-engines/datalakecatalog
    "ClickHouse Docs: DataLakeCatalog"
  [#408]: https://github.com/ClickHouse/pg_clickhouse/pull/408
    "ClickHouse/pg_clickhouse#408 Support IMPORT FOREIGN SCHEMA for DataLakeCatalog databases"
  [#465]: https://github.com/ClickHouse/pg_clickhouse/pull/465
    "ClickHouse/pg_clickhouse#465 Support grouping sets"
  [#470]: https://github.com/ClickHouse/pg_clickhouse/pull/470
    "ClickHouse/pg_clickhouse#470 Push down JSON/JSONB #> and #>> path operators"
  [#475]: https://github.com/ClickHouse/pg_clickhouse/pull/475
    "ClickHouse/pg_clickhouse#475 Fix lag/lead with OVER"
  [#476]: https://github.com/ClickHouse/pg_clickhouse/pull/476
    "ClickHouse/pg_clickhouse#476 Fix casts through text to varchar and numeric"
  [#477]: https://github.com/ClickHouse/pg_clickhouse/pull/477
    "ClickHouse/pg_clickhouse#477 Run more text and rounding functions in ClickHouse"
  [#479]: https://github.com/ClickHouse/pg_clickhouse/pull/479
    "ClickHouse/pg_clickhouse#479 Run more math, text, and encoding functions in ClickHouse"
  [#507]: https://github.com/ClickHouse/pg_clickhouse/pull/507
    "ClickHouse/pg_clickhouse#507 Fetch rows without forming a heap tuple or reading the clock"
  [#483]: https://github.com/ClickHouse/pg_clickhouse/pull/483
    "ClickHouse/pg_clickhouse#483 Fix date subtraction in ClickHouse"
  [#478]: https://github.com/ClickHouse/pg_clickhouse/pull/478
    "ClickHouse/pg_clickhouse#478 Validate port, driver, and compression server options"
  [#347]: https://github.com/ClickHouse/pg_clickhouse/pull/347
    "ClickHouse/pg_clickhouse#347 Fix pushdown of EXISTS and NOT EXISTS"
  [#494]: https://github.com/ClickHouse/pg_clickhouse/pull/494
    "ClickHouse/pg_clickhouse#494 Split SEMI and ANTI join pushdown"
  [#612]: https://github.com/ClickHouse/pg_clickhouse/pull/612
    "ClickHouse/pg_clickhouse#612 Update pg-clickhouse-c for the fixes of nested containers"
  [#566]: https://github.com/ClickHouse/pg_clickhouse/pull/566
    "ClickHouse/pg_clickhouse#566 Fix a crash with regr_*() aggregates in a subquery"
  [#509]: https://github.com/ClickHouse/pg_clickhouse/pull/509
    "ClickHouse/pg_clickhouse#509 Restore PostgreSQL error handling after parsing a port"
  [#608]: https://github.com/ClickHouse/pg_clickhouse/pull/608
    "ClickHouse/pg_clickhouse#608 Require USAGE on the foreign server in clickhouse_query() and friends"
  [#616]: https://github.com/ClickHouse/pg_clickhouse/pull/616
    "ClickHouse/pg_clickhouse#616 Parameterize foreign scans that have lateral references"
  [#626]: https://github.com/ClickHouse/pg_clickhouse/pull/626
    "ClickHouse/pg_clickhouse#626 Push down semi joins over a join as a subquery"
  [#610]: https://github.com/ClickHouse/pg_clickhouse/pull/610
    "ClickHouse/pg_clickhouse#610 Keep in Postgres the LIMIT and window clauses that ClickHouse reads differently"
  [#489]: https://github.com/ClickHouse/pg_clickhouse/pull/489
    "ClickHouse/pg_clickhouse#489 Rename is_foreign_param to avoid symbol clash with postgres_fdw (segfault)"
  [#506]: https://github.com/ClickHouse/pg_clickhouse/pull/506
    "ClickHouse/pg_clickhouse#506 Fix the negative cost of the LIMIT pushdown path"
  [#508]: https://github.com/ClickHouse/pg_clickhouse/pull/508
    "ClickHouse/pg_clickhouse#508 Send long send_timeout with the built-in settings"
  [#510]: https://github.com/ClickHouse/pg_clickhouse/pull/510
    "ClickHouse/pg_clickhouse#510 Estimate the cost of a remote query from its rows"
  [#565]: https://github.com/ClickHouse/pg_clickhouse/pull/565
    "ClickHouse/pg_clickhouse#565 Apply conditions without table columns to joins in ClickHouse"
  [#567]: https://github.com/ClickHouse/pg_clickhouse/pull/567
    "ClickHouse/pg_clickhouse#567 Fix a crash when grouping and sorting by COALESCE over a cast to text"
  [#462]: https://github.com/ClickHouse/pg_clickhouse/pull/462
    "ClickHouse/pg_clickhouse#462 Add tls_server_name option for SNI independent of host"
  [#623]: https://github.com/ClickHouse/pg_clickhouse/pull/623
    "ClickHouse/pg_clickhouse#623 Prevent incorrect array_fill pushdown with non-constants or multi-dimensional arrays"
  [#622]: https://github.com/ClickHouse/pg_clickhouse/pull/622
    "ClickHouse/pg_clickhouse#622 Have clickhouse_noop raise error instead of return NULL"
  [#629]: https://github.com/ClickHouse/pg_clickhouse/pull/629
    "ClickHouse/pg_clickhouse#629 Find the columns of a filtered FULL JOIN input by table and column"
  [#625]: https://github.com/ClickHouse/pg_clickhouse/pull/625
    "ClickHouse/pg_clickhouse#625 Don't crash on a window function over an aggregate with no GROUP BY"
  [#630]: https://github.com/ClickHouse/pg_clickhouse/pull/630
    "ClickHouse/pg_clickhouse#630 Don't cache a failed http server version lookup"
  [#624]: https://github.com/ClickHouse/pg_clickhouse/pull/624
    "ClickHouse/pg_clickhouse#624 Account for collation and encoding in string function pushdown"
  [#632]: https://github.com/ClickHouse/pg_clickhouse/pull/632
    "ClickHouse/pg_clickhouse#632 Fix AT TIME ZONE with UTC offsets and abbreviations"
  [#631]: https://github.com/ClickHouse/pg_clickhouse/pull/631
    "ClickHouse/pg_clickhouse#631 Reconnect after ClickHouse closes an idle connection"
  [#633]: https://github.com/ClickHouse/pg_clickhouse/pull/633
    "ClickHouse/pg_clickhouse#633 Fix pushdown where ClickHouse only accepts constants"
  [#634]: https://github.com/ClickHouse/pg_clickhouse/pull/634
    "ClickHouse/pg_clickhouse#634 Don't send the built-in settings with INSERT"
  [#635]: https://github.com/ClickHouse/pg_clickhouse/pull/635
    "ClickHouse/pg_clickhouse#635 Fix date arithmetic with computed intervals"
  [#640]: https://github.com/ClickHouse/pg_clickhouse/pull/640
    "ClickHouse/pg_clickhouse#640 Send long settings in full from the http driver"
  [#639]: https://github.com/ClickHouse/pg_clickhouse/pull/639
    "ClickHouse/pg_clickhouse#639 Fix two session_settings parsing bugs"
  [#641]: https://github.com/ClickHouse/pg_clickhouse/pull/641
    "ClickHouse/pg_clickhouse#641 Send the FILTER condition of string_agg"
  [#642]: https://github.com/ClickHouse/pg_clickhouse/pull/642
    "ClickHouse/pg_clickhouse#642 Fix CASE on a boolean value"
  [#637]: https://github.com/ClickHouse/pg_clickhouse/pull/637
    "ClickHouse/pg_clickhouse#637 Allow UPDATE and DELETE with an always-false condition"
  [#643]: https://github.com/ClickHouse/pg_clickhouse/pull/643
    "ClickHouse/pg_clickhouse#643 Use if(count() = 0, NULL, sum(x)) for ungrouped aggregates"
  [#638]: https://github.com/ClickHouse/pg_clickhouse/pull/638
    "ClickHouse/pg_clickhouse#638 Don't require a user mapping for EXPLAIN"
  [#650]: https://github.com/ClickHouse/pg_clickhouse/pull/650
    "ClickHouse/pg_clickhouse#650 Fix pushdown of timestamp arrays"
  [#651]: https://github.com/ClickHouse/pg_clickhouse/pull/651
    "ClickHouse/pg_clickhouse#651 Send a join on the inner side as a subquery"
  [#653]: https://github.com/ClickHouse/pg_clickhouse/pull/653
    "ClickHouse/pg_clickhouse#653 Don't push down window functions under DISTINCT"
  [#654]: https://github.com/ClickHouse/pg_clickhouse/pull/654
    "ClickHouse/pg_clickhouse#654 Return NULL from aggregates where Postgres does"
  [#655]: https://github.com/ClickHouse/pg_clickhouse/pull/655
    "ClickHouse/pg_clickhouse#655 Fix pushdown of LIKE patterns with backslashes"
  [#656]: https://github.com/ClickHouse/pg_clickhouse/pull/656
    "ClickHouse/pg_clickhouse#656 Give date and uuid constants their type where needed"
  [#652]: https://github.com/ClickHouse/pg_clickhouse/pull/652
    "ClickHouse/pg_clickhouse#652 Fix pushed-down correlated subqueries with count"

## [v0.11.1] — 2026-11-09

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.11 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### 🚨 Compatibility

*   Changed the default driver from "http" to "binary". Use
    `OPTIONS(driver 'http')` to restore use of the HTTP driver if needed.
*   Changed `pg_clickhouse.session_settings` to override built-in settings by
    key rather than replace them. It now defaults to an empty string, and
    pg_clickhouse always sends `join_use_nulls 1, group_by_use_nulls 1, final
    1, transform_null_in 0` unless overridden. Setting it to an empty string
    no longer drops these settings ([#412]).

### ⚡ Improvements

*   Added pushdown for more regression aggregate functions on ClickHouse 26.9+:
    *   [regr_avgx]
    *   [regr_avgy]
    *   [regr_count]
    *   [regr_intercept]
    *   [regr_r2]
    *   [regr_slope]
    *   [regr_sxx]
    *   [regr_sxy]
    *   [regr_syy]
*   Added pushdown support for [pgvector] `vector` columns stored in
    ClickHouse as `Array(Float32)`, `Array(Float64)`, and `Array(BFloat16)`
    columns. `vector` constants and parameters push down as `Array(Float32)`,
    and the pgvector `=` and `<>` operators also push down ([#410]).
*   Added pushdown of the [pgvector] distance operators `<->`, `<=>`, `<#>`,
    and `<+>`, as well as the `l2_distance`, `cosine_distance`,
    `inner_product`, `l1_distance`, and `vector_dims` functions, to allow
    nearest-neighbor queries sort and limit in ClickHouse. `<#>` sorts as
    `dotProduct(...) DESC`, the form ClickHouse vector similarity indexes
    serve, and requires ClickHouse 23.8 or later ([#411]).
*   Added the `settings` option for foreign servers and foreign tables to send
    [ClickHouse settings] with foreign table queries and inserts. Uses
    [`pg_clickhouse.session_settings` syntax]. Table settings override server
    settings, and `pg_clickhouse.session_settings` overrides both for matching
    keys. Includes a warning for certain settings unsupported by older servers
    (currently vector search settings) ([#412]).
*   Added pushdown the math operators `^`, `|/`, `||/`, `@`, `&`, `|`, `#`,
    `~`, `<<`, and `>>` ([#443]).
*   Added vector index reporting for pgvector nearest neighbor searches.
    `EXPLAIN` shows the ClickHouse vector similarity index a search can use,
    or why ClickHouse will compare every row instead. Planner warnings report
    `ORDER BY` or `LIMIT` clauses that prevent index use. Set
    `pg_clickhouse.vector_planner_warnings` to false to silence them ([#414]).
*   Added pushdown of `jsonb` subscripts with constant text keys, such as
    `data['a']['b']`, as ClickHouse JSON sub-column dot notation. Numeric text
    subscripts evaluate locally to preserve array indexing ([#456]).
*   Added `UPDATE` and `DELETE` on foreign tables backed by MergeTree family
    tables, run as a single ClickHouse lightweight `UPDATE` or `DELETE`
    statement. Statements that cannot run entirely in ClickHouse, such as those
    with `RETURNING`, joins, or conditions that require Postgres, raise an
    error. `UPDATE` requires ClickHouse 25.7+ ([#458]).
*   Added support for `TRUNCATE` on foreign tables. Sends one ClickHouse
    `TRUNCATE TABLE` statement per table ([#463]).

### 🚀 Distribution

*   Added Postgres 19rc1 OCI image.
*   Added [CloudNativePG] extension images.

### 📚 Documentation

*   Expanded the [Tuple] section of the documentation to describe and provide
    examples for mapping to arrays of field values, and to link to the section
    that covers using composite types ([#460]).
*   Added a link to the [Manual Type Mappings] section to the [Map]
    documentation and clarified support for inserting composite values
    ([#460]).
*   Updated the [Manual Type Mappings] section of the docs to describe and
    provide an example of inserting composite types mapped to [Map], [Tuple],
    and [Nested] columns ([#460]).

### 🐞 Bug Fixes

*   Fixed unconstrained numeric casts and parameters to use `Decimal(76, 38)`,
    widening `Float32` before casting to preserve fractional values ([#402]).
*   Fixed precision loss in `float4` and `float8` query parameter literals
    sent to ClickHouse. They were formatted with six decimal places, so
    ClickHouse parsed a different value, such as zero for `1e-10`. They now
    use the shortest text that parses back to the same value. Column values
    were not affected ([#403]).
*   Fixed ClickHouse type mappings for pushed-down casts and parameters, where
    previously invalid casts would cause remote query failures ([#401]).
*   Fixed time zone handling in pushed down date/time functions and casts by
    using PostgreSQL's `TimeZone`, including fixed UTC offsets such as
    `SET TIME ZONE 5`. `AT TIME ZONE` and epoch extraction now correctly
    handle `timestamp` values without a time zone, matching PostgreSQL
    results. Connections to ClickHouse 23.6+ now also set `session_timezone`
    to match the PostgreSQL `TimeZone` ([#413]).
*   Fixed a GCC 15 build failure caused by a `-Wclobbered` error in the binary
    driver connection setup ([#395]).
*   Added checks to prevent the pushdown of custom functions or
    pg_clickhouse's own local functions ([#397]).
*   Added checks to prevent pushdown of types and operators from extensions
    without known ClickHouse equivalents, such as [citext] and [intarray]
    operators, which previously caused ClickHouse syntax errors ([#405]).
*   Fixed datetime arithmetic interval parameters, such as `ts + $1`, which
    failed once prepared statements switched to generic plans. Other
    expressions using interval parameters now evaluate locally ([#406]).
*   Fixed backend crashes, heap corruption, and hangs when a connection closed
    while a scan or binary `INSERT` still used it, for example after a
    PL/pgSQL block caught an error from a binary `INSERT` or from the middle
    of a scan, and after `ALTER SERVER` or `ALTER USER MAPPING` while a cursor
    was open ([#415]).
*   Removed pushdown for aggregates with `ORDER BY`, such as `array_agg(x
    ORDER BY y)`; previously they dropped the `ORDER BY`. They now run in
    Postgres ([#416]).
*   Fixed `INSERT INTO foreign_table SELECT ... FROM foreign_table` with the
    binary driver when both tables belong to the same server, which failed
    with "Unexpected packet Query received from client" ([#417]).
*   Fixed failure to close connections for dropped user mappings or servers,
    which stayed open with their sockets and memory until the session ended
    ([#430]).
*   Fixed memory growth in PL/pgSQL loops and procedures that run many
    `INSERT`s into foreign tables. Each `INSERT` kept its writer and buffers,
    up to the size of its largest batch, until the outermost statement ended
    ([#431]).
*   Fixed leaks and a crash when a PL/pgSQL block caught an error raised by a
    ClickHouse query. A foreign scan's cursor and response remained in memory
    until the outermost statement ended, and the connection remained until the
    transaction ended, so that later queries each opened a connection of their
    own. Catching two errors from `clickhouse_query()` in one transaction
    crashed the backend ([#432]).
*   Eliminated entries for dropped function, type, and operator definitions
    from the push-down cache ([#434]).
*   Fixed the HTTP driver's reporting of exceptions that ClickHouse raises
    after it starts sending results, which appeared as garbled errors such as
    "unknown type: f". It now properly reports the ClickHouse exception
    ([#436]).
*   Fixed a heap overflow in pushed-down joins that fetch no columns, such as
    a partition-wise `COUNT(*)` self-join of foreign partitions. Each row
    wrote one byte past the end of a zero-length array ([#438]).
*   Fixed remote queries that truncated `column_name` values longer than 63
    bytes. `IMPORT FOREIGN SCHEMA` now preserves full column names in
    `column_name` options when PostgreSQL truncates local names. It also
    matches `LIMIT TO` and `EXCEPT` against truncated table names ([#446]).
*   Fixed `CollapsingMergeTree` sign column validation and quoting, which
    allowed SQL expressions in malformed quoted names and failed to escape
    backslashes in unquoted names. `IMPORT FOREIGN SCHEMA` now preserves sign
    column names containing closing parentheses ([#450]).
*   Fixed aggregates such as `sum`, `avg`, and `min` to return `NULL` for
    empty input, matching PostgreSQL. This also applies when no rows pass an
    aggregate's `FILTER` clause ([#451]).
*   Fixed `round()` and other expressions over an unconstrained numeric, which
    previously kept the full 38 decimal places of `Decimal(76, 38)`. For
    example, `round(avg(f64_column)::numeric)` now returns `3` instead of
    `3.00000000000000000000000000000000000000`. Thanks to Niramay Kelkar for
    the PR ([#459])!
*   Fixed ClickHouse identifier quoting for database, table, column, and JSON
    key names containing backslashes ([#457]).
*   Fixed `INSERT`, `COPY`, and `UPDATE` through partitioned parents with
    ClickHouse foreign partitions. pg_clickhouse now rejects partition-key
    updates on foreign partitions to prevent rows from disappearing from
    pruned queries ([#464]).

  [v0.11.1]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.11.0...v0.11.1
  [CloudNativePG]: https://cloudnative-pg.io/ "Run PostgreSQL The Kubernetes way"
  [regr_avgx]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_avgx
  [regr_avgy]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_avgy
  [regr_count]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_count
  [regr_intercept]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_intercept
  [regr_r2]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_r2
  [regr_slope]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_slope
  [regr_sxx]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_sxx
  [regr_sxy]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_sxy
  [regr_syy]: https://clickhouse.com/docs/reference/functions/aggregate-functions/regr_syy
  [ClickHouse settings]: https://clickhouse.com/docs/operations/settings/settings
    "ClickHouse Docs: Session Settings"
  [`pg_clickhouse.session_settings` syntax]: doc/pg_clickhouse.md#pg_clickhousesession_settings
  [pgvector]: https://github.com/pgvector/pgvector
    "pgvector: Open-source vector similarity search for Postgres"
  [citext]: https://www.postgresql.org/docs/current/citext.html
    "PostgreSQL Docs: citext"
  [intarray]: https://www.postgresql.org/docs/current/intarray.html
    "PostgreSQL Docs: intarray"
  [#395]: https://github.com/ClickHouse/pg_clickhouse/pull/395
    "ClickHouse/pg_clickhouse#395 Fix gcc15 Wclobbered warning"
  [#397]: https://github.com/ClickHouse/pg_clickhouse/pull/397
    "ClickHouse/pg_clickhouse#397 Prevent pushdown of unknown or local functions"
  [#401]: https://github.com/ClickHouse/pg_clickhouse/pull/401
    "ClickHouse/pg_clickhouse#401 Fix temporal, UUID and JSON type mappings"
  [#402]: https://github.com/ClickHouse/pg_clickhouse/pull/402
    "ClickHouse/pg_clickhouse#402 Specify precision for unconstrained numeric casts"
  [#403]: https://github.com/ClickHouse/pg_clickhouse/pull/403
    "ClickHouse/pg_clickhouse#403 Preserve floating-point parameter precision"
  [#405]: https://github.com/ClickHouse/pg_clickhouse/pull/405
    "ClickHouse/pg_clickhouse#405 Evaluate unsupported types and operators locally"
  [#406]: https://github.com/ClickHouse/pg_clickhouse/pull/406
    "ClickHouse/pg_clickhouse#406 Fix interval parameters in datetime arithmetic"
  [#410]: https://github.com/ClickHouse/pg_clickhouse/pull/410
    "ClickHouse/pg_clickhouse#410 Read and write pgvector vectors"
  [#411]: https://github.com/ClickHouse/pg_clickhouse/pull/411
    "ClickHouse/pg_clickhouse#411 Push down pgvector distance operators and functions"
  [#412]: https://github.com/ClickHouse/pg_clickhouse/pull/412
    "ClickHouse/pg_clickhouse#412 Add settings option for servers and foreign tables"
  [#413]: https://github.com/ClickHouse/pg_clickhouse/pull/413
    "ClickHouse/pg_clickhouse#413 Fix timezone handling"
  [#414]: https://github.com/ClickHouse/pg_clickhouse/pull/414
    "ClickHouse/pg_clickhouse#414 Report vector index use for pgvector searches"
  [#415]: https://github.com/ClickHouse/pg_clickhouse/pull/415
    "ClickHouse/pg_clickhouse#415 Fix crashes and hangs when a connection closes mid-use"
  [#416]: https://github.com/ClickHouse/pg_clickhouse/pull/416
    "ClickHouse/pg_clickhouse#416 Keep aggregates with ORDER BY local"
  [#417]: https://github.com/ClickHouse/pg_clickhouse/pull/417
    "ClickHouse/pg_clickhouse#417 Lease the connection for a foreign INSERT"
  [#430]: https://github.com/ClickHouse/pg_clickhouse/pull/430
    "ClickHouse/pg_clickhouse#430 Close connections of dropped user mappings and servers"
  [#431]: https://github.com/ClickHouse/pg_clickhouse/pull/431
    "ClickHouse/pg_clickhouse#431 Free INSERT state when the INSERT ends"
  [#432]: https://github.com/ClickHouse/pg_clickhouse/pull/432
    "ClickHouse/pg_clickhouse#432 Free scans aborted by caught errors"
  [#434]: https://github.com/ClickHouse/pg_clickhouse/pull/434
    "ClickHouse/pg_clickhouse#434 Drop stale custom object definitions"
  [#436]: https://github.com/ClickHouse/pg_clickhouse/pull/436
    "ClickHouse/pg_clickhouse#436 Report exceptions raised mid-stream by the HTTP driver"
  [#438]: https://github.com/ClickHouse/pg_clickhouse/pull/438
    "ClickHouse/pg_clickhouse#438 Stop writing past nulls on zero-column scans"
  [#443]: https://github.com/ClickHouse/pg_clickhouse/pull/443
    "ClickHouse/pg_clickhouse#443 Fix pushdown for operators ClickHouse implements as functions"
  [#446]: https://github.com/ClickHouse/pg_clickhouse/pull/446
    "ClickHouse/pg_clickhouse#446 Fix issues with long names"
  [#450]: https://github.com/ClickHouse/pg_clickhouse/pull/450
    "ClickHouse/pg_clickhouse#450 Fix CollapsingMergeTree sign column quoting and import"
  [#451]: https://github.com/ClickHouse/pg_clickhouse/pull/451
    "ClickHouse/pg_clickhouse#451 Return NULL for empty aggregates"
  [#456]: https://github.com/ClickHouse/pg_clickhouse/pull/456
    "ClickHouse/pg_clickhouse#456 Add support for JSON subscripting pushdown"
  [#457]: https://github.com/ClickHouse/pg_clickhouse/pull/457
    "ClickHouse/pg_clickhouse#457 Use pgch_quote_ch_ident in deparse.c"
  [#458]: https://github.com/ClickHouse/pg_clickhouse/pull/458
    "ClickHouse/pg_clickhouse#458 Support lightweight updates & deletes"
  [#459]: https://github.com/ClickHouse/pg_clickhouse/pull/459
    "ClickHouse/pg_clickhouse#459 Trim unconstrained numeric scale from Decimal(76, 38)"
  [#460]: https://github.com/ClickHouse/pg_clickhouse/pull/460
    "ClickHouse/pg_clickhouse#460 Test Tuple & Map and update docs accordingly"
  [#463]: https://github.com/ClickHouse/pg_clickhouse/pull/463
    "ClickHouse/pg_clickhouse#463 TRUNCATE"
  [#464]: https://github.com/ClickHouse/pg_clickhouse/pull/464
    "ClickHouse/pg_clickhouse#464 Fix inserting into ClickHouse foreign partitions"
  [Tuple]: doc/pg_clickhouse.md#tuple
  [Map]: doc/pg_clickhouse.md#map
  [Nested]: doc/pg_clickhouse.md#nested
  [Manual Type Mappings]: doc/pg_clickhouse.md#manual-type-mappings

## [v0.11.0] — 2026-09-30

This release makes binary-compatible changes to the v0.10 releases. Once
installed, any existing use of pg_clickhouse v0.10 will benefit from its
improvements on reload. The one exception is `clickhouse_raw_query()`, which
has been dropped in this version and will no longer work. We recommend running
this command to drop this function:

```sql
ALTER EXTENSION pg_clickhouse UPDATE TO '0.11';
```

### 🚨 Compatibility

*   Removed `clickhouse_raw_query()`, deprecated in v0.10.0. Use
    `clickhouse_query(server, sql)` to read rows and `CALL
    clickhouse_perform(server, sql)` to run statements that return none; both
    take a foreign server rather than a connection string ([#346]).
*   Removed the `fetch_size` server and table options, deprecated in v0.10.0.
    It's no longer necessary as both the http and the binary driver stream
    results by ClickHouse Native protocol Block ([#381]).
*   This release validates the character encoding of text and JSON data
    fetched from ClickHouse, raising an error for violations of the Postgres
    database encoding. Add the new `encoding_check` option to any servers that
    return invalidly-encoded data to eliminate the errors:

    ```sql
    ALTER SERVER server_name OPTIONS (ADD encoding_check 'replace');
    ```

    Valid values are `fail`, `replace`, `remove`, and `truncate`. See the
    [CREATE SERVER docs] for details ([#361])

### ⬆️ Dependencies

*   Dropped support for PostgreSQL 13.
*   Updated the vendored pg-clickhouse-c, which now parses unflattened
    `Nested`, `SimpleAggregateFunction`, and parameterized `JSON` types
    ([#363]).

### ⚡ Improvements

*   `IMPORT FOREIGN SCHEMA` now preserves type modifiers through nested
    `Array` layers, so `Array(Decimal(12,6))` imports as `numeric(12,6)[]`. It
    retains up to six digits of `DateTime64(P)` and `Time64(P)` precision,
    imports `Time`, `Time64`, and geometric types, and maps `FixedString(N)`
    to unconstrained `text` because ClickHouse counts bytes while PostgreSQL
    character limits count characters ([#349]).
*   `IMPORT FOREIGN SCHEMA` now maps `BFloat16` to `real` and `Interval` types
    to `interval`. `IntervalNanosecond` truncates to microseconds. `Interval`
    types also map to `bigint` transparently ([#349], [#374]).
*   `IMPORT FOREIGN SCHEMA` now maps `Int128`, `Int256`, `UInt128`, and
    `UInt256` columns to `numeric` rather than erroring, and `UInt64` to
    `numeric` rather than erroring above the `bigint` maximum. It declares the
    fewest digits, so `UInt64` becomes `numeric(20,0)` ([#355]).
*   A `Tuple` or `Map` column read into a PostgreSQL array now fills the array
    with each record's fields rather than a record literal, so `{'k': 'v'}`
    becomes as `{{k,v}}` rather than `{"(k,v)"}`. `IMPORT FOREIGN SCHEMA`
    declares such columns `text[]` and `text[][]`; the `binary` driver accepts
    those same types on `INSERT`, parsing each item as the field it fills. A
    composite or `text` column can still be mapped to a record ([#349]).
*   `IMPORT FOREIGN SCHEMA` now correctly imports aggregate states with
    literal parameters or multiple arguments. It uses the first argument as
    the column type and stores the aggregate function name, without
    parameters, in a column option. Because `AggregateFunction(count)` has no
    argument type, it imports as `bigint` ([#349], [#363]).
*   `IMPORT FOREIGN SCHEMA` now imports `Nested` columns created with
    `flatten_nested=0` as `text[][]`, with one array per nested row. It also
    imports parameterized `JSON` as `jsonb` by default, which can be mapped
    manually to `json` or `text`, and reads `SimpleAggregateFunction` columns.
    These types previously caused errors ([#363]).
*   Added pushdown for PostgreSQL `sha224()`, `sha256()`, `sha384()`, and
    `sha512()` functions, along with supported constant-algorithm calls to the
    pgcrypto extension's `digest()` function. Thanks to Siva Girish Ramesh for
    the PR ([#360]).
*   On ClickHouse 26.9+, pushed-down `cardinality` now maps to
    [arrayFlattenedLength], which counts every element across nested arrays as
    PostgreSQL does. Earlier ClickHouse versions still use `length`, which
    counts only the outer array ([#367]).
*   Added pushdown for multidimensional array indexing in `WHERE` clauses
    (`WHERE foo[1][1] = 'abc'`) ([#373])

### 📚 Documentation

*   Expanded the [Composite Types] section of the documentation to detail the
    behaviors of Array, Tuple, Map, and Nested data type mappings, all of
    which have been improved but have caveats.

### 🐞 Bug Fixes

*   Fixed inserting `interval` values with HTTP driver. Values are now
    encoded based on destination's ClickHouse schema ([#376]).
*   Fixed `regexp_replace()` pushdown passing flags to ClickHouse unmapped,
    which failed for `n`/`p`/`t`/`w`. Flags now translate as they do for other
    regular expression functions ([#377]).
*   Fixed pushdown of date and timestamp arithmetic dropping sub-second
    interval precision, such as `ts + interval '0.5 seconds'` ([#377]).
*   Fixed an issue where a check for ordered aggregates incorrectly handled
    custom aggregates that were not part of an extension. It now properly
    keeps custom aggregate execution local. Thanks to Minh Vu for the PR
    ([#337])!
*   Fixed precision loss when pushing down numeric `pow()` and `power()`
    expressions; they now execute locally in PostgreSQL. Thanks to Minh Vu for
    the PR ([#339])!
*   `IMPORT FOREIGN SCHEMA` now quotes strings in foreign table DDL as
    PostgreSQL literals rather than ClickHouse literals, so a ClickHouse name,
    database, or engine no longer doubles backslashes ([#350]).
*   `INSERT` with the `binary` driver now rejects values wider than a
    `FixedString(N)` column rather than silently truncating them, matching
    HTTP driver errors ([#349]).
*   Reading a ClickHouse string into a text column validates its bytes against
    the database encoding, raising an error rather than returning invalid
    text. Use the new `encoding_check` server option to remove or replace
    invalid bytes, or declare the column `bytea` to keep raw bytes ([#359]).

  [v0.11.0]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.10.0...v0.11.0
  [CREATE SERVER docs]: doc/pg_clickhouse#create-sever "pg_clickhouse Docs: CREATE SERVER"
  [#337]: https://github.com/ClickHouse/pg_clickhouse/pull/337
    "ClickHouse/pg_clickhouse#337 Avoid NULL dereference for ordered aggregates"
  [#339]: https://github.com/ClickHouse/pg_clickhouse/pull/339
    "ClickHouse/pg_clickhouse#339 Preserve precision for numeric power functions"
  [#346]: https://github.com/ClickHouse/pg_clickhouse/pull/346
    "ClickHouse/pg_clickhouse#346 remove clickhouse_raw_query"
  [#349]: https://github.com/ClickHouse/pg_clickhouse/pull/349
    "ClickHouse/pg_clickhouse#349 use pgch_pg_type_for in IMPORT SCHEMA"
  [#350]: https://github.com/ClickHouse/pg_clickhouse/pull/350
    "ClickHouse/pg_clickhouse#350 Fix quoting, don't quote PG literals with CH function"
  [#355]: https://github.com/ClickHouse/pg_clickhouse/pull/355
    "ClickHouse/pg_clickhouse#355 Map UInt64 & Int128/UInt128/Int256/UInt256 to numeric"
  [#359]: https://github.com/ClickHouse/pg_clickhouse/pull/359
    "ClickHouse/pg_clickhouse#359 update pg-clickhouse-c for text encoding verification"
  [#360]: https://github.com/ClickHouse/pg_clickhouse/pull/360
    "ClickHouse/pg_clickhouse#360 Add pgcrypto digest and SHA function pushdown"
  [#361]: https://github.com/ClickHouse/pg_clickhouse/pull/361
    "ClickHouse/pg_clickhouse#361 Add the `encoding_check` server option"
  [#363]: https://github.com/ClickHouse/pg_clickhouse/pull/363
    "ClickHouse/pg_clickhouse#363 update pg-clickhouse-c"
  [#367]: https://github.com/ClickHouse/pg_clickhouse/pull/367
    "ClickHouse/pg_clickhouse#367 CH 26.9 map cardinality to arrayFlattenedLength"
  [#374]: https://github.com/ClickHouse/pg_clickhouse/pull/374
    "ClickHouse/pg_clickhouse#374 update pg-clickhouse-c, improves integer/interval coercion"
  [#376]: https://github.com/ClickHouse/pg_clickhouse/pull/376
    "ClickHouse/pg_clickhouse#376 http: DESCRIBE TABLE to know destination schema"
  [#377]: https://github.com/ClickHouse/pg_clickhouse/pull/377
    "ClickHouse/pg_clickhouse#377 Fix regex bugs, interval arithmetic precision, & optimize allocations"
  [arrayFlattenedLength]: https://clickhouse.com/docs/reference/functions/regular-functions/array-functions#arrayFlattenedLength
    "ClickHouse Docs: arrayFlattenedLength"
  [#373]: https://github.com/ClickHouse/pg_clickhouse/pull/373
    "ClickHouse/pg_clickhouse#373 Add pushdown for multidimensional array index"
  [#381]: https://github.com/ClickHouse/pg_clickhouse/pull/381
    "ClickHouse/pg_clickhouse#381 Remove the `fetch_size` server and table option"
  [Composite Types]: doc/pg_clickhouse.md#composite-types

## [v0.10.0] — 2026-08-11

This release makes binary-compatible changes to the v0.3 releases. Once
installed, any existing use of pg_clickhouse v0.3 will benefit from its
improvements on reload. The only changes that require an upgrade are the
additions of the `clickhouse_server_version()`, `clickhouse_query()` functions
and the `clickhouse_perform()` procedure. We recommend running this command
add these features:

```sql
ALTER EXTENSION pg_clickhouse UPDATE TO '0.10';
```
### ⚡ Improvements

*   Added the `clickhouse_server_version(server)` function, which reports the
    ClickHouse server version ("major.minor.patch") for a foreign server
    ([#293]).
*   Added pushdown for subqueries the planner cannot flatten into joins
    (SubPlans): correlated and uncorrelated scalar aggregate subqueries,
    `EXISTS`, and single-column equality `IN`/`NOT IN`, in `WHERE` and
    `HAVING`. Covers TPC-H Q2, Q11, Q15, Q17, Q20, and Q22 shapes. `NOT IN`
    preserves PostgreSQL's NULL semantics under ClickHouse's two-valued `IN`,
    deparsing with compensating guards when the columns involved are nullable
    ([#315]). Requires ClickHouse 25.8 or later; older servers still evaluate
    the subquery locally ([#289]).
*   Added `transform_null_in 0` to the default value of the
    `pg_clickhouse.session_settings` parameter, so that a ClickHouse server
    profile cannot silently change the `IN` semantics the pushdown rules rely
    on ([#315]).
*   Added or corrected pushdown for `IN`-family operations on arrays. Previous
    behavior was missing or incorrect, either structurally or due to behavioral
    differences in the ClickHouse implementation of the operation. Corrected
    the structurally incorrect pushdown ([#315]) and handled ClickHouse
    behavioral changes using special case statements where needed ([#317]).
*   Added pushdown for more aggregate functions ([#290]):
    *   [corr]
    *   [covarpop]
    *   [covarsamp]
    *   [stddev_pop]
    *   [stddev_samp/stddev]
    *   [var_op]
    *   [var_samp/variance]
    *   [any_value]
*   Mapped the following PostgreSQL ordered set aggregate functions to push
    down to corresponding ClickHouse parametric aggregate functions ([#292]):
    *   `percentile_cont(double[])` → `quantiles()`
    *   `percentile_disc(double)` → `quantileExactLow()`
    *   `percentile_disc(double[])` → `quantilesExactLow()`
*   Added pushdown for `encode(bytea, fmt)` with a constant format:
    *   `encode(bytea, 'hex')` → `lower(hex())`
    *   `encode(bytea, 'base64')` → `base64Encode()` wrapped to reproduce
        PostgreSQL's MIME line break every 76 characters.
    *   `encode(bytea, 'base64url')` (PostgreSQL 19+) → `base64URLEncode()`.
*   Extended interval arithmetic pushdown to `date` and `timestamp` operands
    and to interval subtraction, beyond the previous `timestamptz + interval`.
    Deparses to ClickHouse `INTERVAL <n> <unit>` terms, one per nonzero month,
    day, and second component, replacing nested
    `addMonths`/`addDays`/`addSeconds` calls that mishandled day arithmetic on
    dates and drifted across DST boundaries ([#301]).
*   The binary driver now flushes an insert block once it buffers 64MiB,
    bounding memory for large `COPY FROM` and `INSERT SELECT` commands ([#303]).
*   The binary driver now supports inserting into `Array(Nullable(T))` columns
    ([#316]).
*   Added pushdown for the three-argument forms of `ltrim`, `rtrim`, and
    `btrim` ([#307]).
*   Added `clickhouse_query(server, sql)`, a set-returning function that runs a
    query against a configured foreign server and returns its rows typed by the
    caller's column definition list ([#309]).
*   Added `clickhouse_perform(server, sql)`, a procedure that runs a statement
    against a configured foreign server and discards any result, for statements
    such as DDL that return no results ([#329]).
*   Deprecated `clickhouse_raw_query()`, which will be removed in next release.
    Use `clickhouse_query(server, sql)` or `CALL clickhouse_perform(server, sql)`,
    which use a foreign server rather than a connection string ([#329]).
*   Any ClickHouse column now reads into `text` or another string type, rendered
    by the output function of the PostgreSQL type it maps to, rather than
    failing with `could not cast value` ([#329]).
*   Added pushdown support for partial aggregates under partition-wise
    aggregation, so a query over a partitioned table mixing local and foreign
    partitions computes the foreign partition's aggregate on ClickHouse
    instead of fetching its rows. Covers decomposable aggregates (`count`,
    `sum`, `min`, `max`, `bool_and`/`bool_or`, `bit_and`/`bit_or`), plus `avg`
    over integers and `avg`/`var_pop`/`var_samp`/`stddev_pop`/`stddev_samp`
    over floats. Aggregates with an internal transition state (anything over
    `numeric`, `avg(bigint)`, `avg(interval)`) still fall back to local
    aggregation. Requires `enable_partitionwise_aggregate` ([#298]).
*   Disabled remote MIN/MAX optimization by raising `MinMaxAggPath` cost
    rather than understating foreign scan cost ([#310]).
*   Added mapping to push down the re2 v0.4 `@~` operator to ClickHouse as
    the `match()` function ([#318]).
*   Binary driver errors now name the column and type involved, for example
    `cannot encode integer into ClickHouse Array(Array(Int32)) (column "c2")`
    in place of `unexpected PG/CH type pair for column 0` ([#326]).
*   Improved array element coercion in the binary driver. Converting
    `Array(Int32)` to `bigint[]`, or `quantilesExactLow()` results into
    `double precision[]` no longer fails with `could not cast value from
    integer[] to bigint[]` ([#326]).
*   Added support for the third argument to `array_position()` when it's a
    positive constant value, pushing it down to a call to `arraySlice()` to
    start the search from the specified index. Thanks to Minh Vu for the PR
    ([#334])!
*   The HTTP driver now uses ClickHouse's Native format, sharing encoding and
    decoding with binary driver. Only the deprecated `clickhouse_raw_query()`
    function retains `TabSeparated` behavior; it will likely be removed in
    favor of `clickhouse_query()` and `clickhouse_perform()` in a future
    release. ([#328])
*   Deprecated the `fetch_size` setting, now ignored. With the switch to
    binary encoding, the HTTP driver always streams results the same as the
    binary driver. Setting `fetch_size` triggers a warning and will be removed
    in a future release. ([#328])

### 🐞 Bug Fixes

*   Fixed crashes when a single query ran more than one foreign scan on the
    binary (native-protocol) driver at once, such as a correlated subquery or
    a nested-loop join over foreign tables, colliding in the single
    connection. Each concurrently active scan now gets its own connection
    ([#296]).
*   Fixed a use-after-free of a foreign scan's batch memory context on rescan
    that could corrupt memory and hang ([#296]).
*   Fixed subsecond precision lost inserting timestamps over HTTP ([#300]).
*   Fixed the binary driver to use `pg_clickhouse.session_settings` with inserts.
*   Fixed incorrect results from pushed-down `= ANY`/`<> ALL` expressions and
    `IN` expressions over constant lists and when a `NULL` could reach the
    comparison, compensating for ClickHouse evaluating `IN` under two-valued
    logic vs. PostgreSQL three-value `NULL` logic ([#315], [#317]).
*   Fixed `<> ANY(array)` deparsing to ClickHouse SQL that computes `<> ALL`,
    which was incorrect even with no `NULL`s involved: In Postgres,
    `1 <> ANY('{1,5}')` is `TRUE`. For now, do not push down ([#315]).
*   Fixed the pushdown of a `CASE arg WHEN ..` expression without checking its
    branches when the tested expression was itself unshippable ([#315]).
*   Fixed an error that incorrectly selected an invalid relation OID when
    selecting the user to execute the remote query. Thanks to Kostia R for the
    PR ([#319])!
*   Fixed the omission of typmod behavior in the binary driver causing
    incorrect values. For example, padding will now be preserved in `char(x)`
    columns ([#330]).
*   Fixed `date_part('dow', ...)` and `EXTRACT(DOW FROM ...)` pushdown to use
    PostgreSQL's Sunday (`0`) through Saturday (`6`) numbering, rather than
    ClickHouse's default Monday through Sunday scheme. Thanks to Minh Vu for
    the PR ([#331])!
*   Fixed the encoding of `bytea` array elements to use the same ClickHouse
    binary-literal serializer previously for scalar values, preventing
    PostgreSQL `IN` lists from producing invalid or mismatched `FixedString`
    comparisons. Thanks to @jxom for the PR ([#333])!
*   Fixed `array_position()` pushdown to return `NULL`, rather than zero, when
    ClickHouse does not find an element. Thanks to Minh Vu for the PR ([#334])!
*   Fixed `array_length()` pushdown to preserve empty-array and requested
    dimension semantics. Thanks to Minh Vu for the PR ([#336])!
*   Taught `json_extract_path*()` and `jsonb_extract_path*()` not to push down
    when the path array contains any `NULL` elements. Thanks to Minh Vu for
    the PR ([#335])!
*   Fixed loss of subsecond precision in `to_timestamp(float8)` by mapping it
    to the ClickHouse `toDateTime64()` function instead of
    `fromUnixTimestamp()`. Thanks to Minh Vu for the PR ([#338]).

### 🔏 Security Fixes

*   Fixed out-of-bounds issues in the binary driver's decoder. Thanks to
    Mehmet Ince for the report ([#291])!
*   Fixed undefined behavior: out-of-bounds reads in key/value iteration, and
    the binary driver's simple query path; `CollapsingMergeTree` validation;
    missing rejection of non-`Const`/null units in `date_trunc`/`date_part`
    pushdown; NULL handling in record conversion; unchecked `curl_easy_escape`
    failures; and unbounded `DateTime64` scale lookups. Thanks to Mehmet Ince
    for reporting the `DateTime64` scale issue ([#313])!

### 📚 Documentation

*   Separated the list of custom ordered set aggregate functions provided by
    pg_clickhouse (currently `quantile()` and `quantileExact()`) from the
    Postgres ordered set aggregate functions, putting them under their own
    header, "Custom Ordered Set Aggregates".
*   Fixed the links to the ClickHouse docs for the functions to which `ltrim`
    and `rtrim` push down.
*   Documented that minimum required version of ClickHouse is 23.3, not 23.0.
*   Added a section on managing mixed local and foreign partitions under the
    new "Partitioned Tables" header, as well as the example script
    `doc/offload-partition.sql` to demonstrate migrating data from a Postgres
    table to a ClickHouse foreign table [#298].
*   Updated discussion of `COPY` to document its efficient streaming behavior
    via the same code path as `INSERT`.
*   Noted the need to preserve certain settings in the
    `pg_clickhouse.session_settings` GUC when overriding the default value.
*   Documented that columns in Postgres that map to unexpected types in
    ClickHouse are not converted to text and passed to the input function for
    the Postgres type.
*   Added "IN and NULL Semantics" section.

  [v0.10.0]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.3.2...v0.10.0
  [#290]: https://github.com/ClickHouse/pg_clickhouse/pull/290
    "ClickHouse/pg_clickhouse#290 Add pushdown for statistical aggregate functions"
  [corr]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/corr
  [covarpop]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/covarpop
  [covarsamp]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/covarsamp
  [stddev_pop]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/stddevpop
  [stddev_samp/stddev]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/stddevsamp
  [var_op]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/varPop
  [var_samp/variance]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/varSamp
  [any_value]: https://clickhouse.com/docs/sql-reference/aggregate-functions/reference/any
  [#291]: https://github.com/ClickHouse/pg_clickhouse/pull/291
    "ClickHouse/pg_clickhouse#291 add basic bounds checking to binary decode"
  [#292]: https://github.com/ClickHouse/pg_clickhouse/pull/292
    "ClickHouse/pg_clickhouse#292 Push down ordered set aggregate functions"
  [#293]: https://github.com/ClickHouse/pg_clickhouse/pull/293
    "ClickHouse/pg_clickhouse#293 Add ClickHouse server-version detection plumbing"
  [#296]: https://github.com/ClickHouse/pg_clickhouse/pull/296
    "ClickHouse/pg_clickhouse#296 Fix benchmark queries that crash/hang with binary driver"
  [#298]: https://github.com/ClickHouse/pg_clickhouse/pull/298
    "ClickHouse/pg_clickhouse#296 Simple partitioned aggregation"
  [#300]: https://github.com/ClickHouse/pg_clickhouse/pull/300
    "ClickHouse/pg_clickhouse#300 fix(http): handle subsecond precision"
  [#301]: https://github.com/ClickHouse/pg_clickhouse/pull/301
    "ClickHouse/pg_clickhouse#301 improve interval support"
  [#303]: https://github.com/ClickHouse/pg_clickhouse/pull/303
    "ClickHouse/pg_clickhouse#303 Flush buffered data during binary insert"
  [#307]: https://github.com/ClickHouse/pg_clickhouse/pull/307
    "ClickHouse/pg_clickhouse#307 Push down three-argument trim functions"
  [#309]: https://github.com/ClickHouse/pg_clickhouse/pull/309
    "ClickHouse/pg_clickhouse#309 add binary support to clickhouse_raw_query, add clickhouse_query"
  [#310]: https://github.com/ClickHouse/pg_clickhouse/pull/310
    "ClickHouse/pg_clickhouse#310 Disable MinMaxAgg without impacting overall query planner costs"
  [#289]: https://github.com/ClickHouse/pg_clickhouse/pull/289
    "ClickHouse/pg_clickhouse#289 Push down subquery (SubPlan) residue to ClickHouse"
  [#313]: https://github.com/ClickHouse/pg_clickhouse/pull/313
    "ClickHouse/pg_clickhouse#313 Fix misc undefined behavior"
  [#315]: https://github.com/ClickHouse/pg_clickhouse/pull/315
    "ClickHouse/pg_clickhouse#315 Preserve NULL semantics in IN-family pushdown"
  [#316]: https://github.com/ClickHouse/pg_clickhouse/pull/316
    "ClickHouse/pg_clickhouse#316 Support inserting Array(Nullable(T)) via binary driver"
  [#318]: https://github.com/ClickHouse/pg_clickhouse/pull/318
    "ClickHouse/pg_clickhouse#318 Push down the re2 v0.4 `@~` operator"
  [#317]: https://github.com/ClickHouse/pg_clickhouse/pull/317
    "ClickHouse/pg_clickhouse#317 Push down the array IN family unconditionally"
  [#319]: https://github.com/ClickHouse/pg_clickhouse/pull/319
    "ClickHouse/pg_clickhouse#319 Fix foreign scan RTE selection"
  [#326]: https://github.com/ClickHouse/pg_clickhouse/pull/326
    "ClickHouse/pg_clickhouse#326 pg-clickhouse-c"
  [#328]: https://github.com/ClickHouse/pg_clickhouse/pull/328
    "ClickHouse/pg_clickhouse#328use native format for http"
  [#329]: https://github.com/ClickHouse/pg_clickhouse/pull/329
    "ClickHouse/pg_clickhouse#329 Deprecate clickhouse_raw_query, add clickhouse_perform"
  [#330]: https://github.com/ClickHouse/pg_clickhouse/pull/330
    "ClickHouse/pg_clickhouse#330 preserve typmod in binary driver"
  [#331]: https://github.com/ClickHouse/pg_clickhouse/pull/331
    "ClickHouse/pg_clickhouse#331 Preserve PostgreSQL DOW semantics in pushdown"
  [#333]: https://github.com/ClickHouse/pg_clickhouse/pull/333
    "ClickHouse/pg_clickhouse#333 fix: encode bytea array literals"
  [#334]: https://github.com/ClickHouse/pg_clickhouse/pull/334
    "ClickHouse/pg_clickhouse#334 Preserve array_position not-found semantics"
  [#335]: https://github.com/ClickHouse/pg_clickhouse/pull/335
    "ClickHouse/pg_clickhouse#335 Reject JSON paths containing NULL elements"
  [#336]: https://github.com/ClickHouse/pg_clickhouse/pull/336
    "ClickHouse/pg_clickhouse#336 Preserve array_length semantics"
  [#338]: https://github.com/ClickHouse/pg_clickhouse/pull/338
    "ClickHouse/pg_clickhouse#338 Preserve fractional seconds in to_timestamp()"

## [v0.3.2] — 2026-06-16

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.3 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Added a `compression` server option for the binary driver to enable
    ClickHouse native protocol compression of query results and `INSERT` data.
    Accepts `none`, `lz4`, or `zstd`, and defaults to `lz4` ([#268]).
*   Added a `secure` server option giving explicit control over TLS for
    both the binary and HTTP drivers, rather than inferring it from the host
    name and port. Accepts `on` (force TLS), `off` (force plaintext), or `auto`
    (the previous cloud-host/port heuristic, still the default). Thanks to
    Andrey Borodin for the PR ([#272]).
*   Added a `min_tls_version` server option to set the minimum TLS protocol
    version negotiated by both drivers. Accepts `TLSv1`, `TLSv1.1`, `TLSv1.2`,
    or `TLSv1.3`, and defaults to the TLS library's own minimum ([#272]).
*   Added mapping for `regexp_match()` to pushdown to `extractGroups()`, or
    `arraySlice(extractAll(text, pattern), 1, 1)` if the regex contains no
    capturing groups ([#270]).

### 🚀 Distribution

*   Added support for PostgreSQL 19beta1 ([#269]).

### 🐞 Bug Fixes

*   Fixed incorrect translation of regular expression flags introduced in
    [v0.2.0](#v020--2026-04-13) to more accurately match the Postgres behavior
    when executing in ClickHouse. We no longer automatically push down `-s`,
    because it is enabled by default in both Postgres and ClickHouse. But the
    Postgres flags `s` and `m` cancel each other out, so we only set `s` if
    there is no `m` and if there is an `m` we set `(?m-s)`.
*   Changed the pushdown of the `p` regular expression fag as `-s` instead of
    `s` to more accurately match the Postgres behavior ([#271]).
*   Eliminated push down of regular expression functions when the regular
    expression argument is not a constant ([#270]).
*   Fixed a memory leak in the http driver when not using streaming ([#281]).
*   Fixed a memory leak when a foreign scan repeatedly re-scans, typically a
    nested-loop join with a parameterized inner foreign scan ([#282]).
*   Changed the deparsing of `ANY()` with an empty array (`WHERE x = ANY('{}')`)
    to a `has()` function rather than an `IN()` expression. This fixes errors
    on versions prior to ClickHouse 25, where `IN()` with no list returns an
    error ([#285])

### 🏗️ Build Setup

*   Replaced code formatting, previously performed by `pg_bsd_indent`, with
    [clang-format] using a modified "Mozilla style" with an emphasis on
    legibility and safety ([#283]).

  [v0.3.2]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.3.1...v0.3.2
  [#227]: https://github.com/ClickHouse/pg_clickhouse/pull/227
    "ClickHouse/pg_clickhouse#227 add three-state secure option for TLS control"
  [#268]: https://github.com/ClickHouse/pg_clickhouse/pull/268
    "ClickHouse/pg_clickhouse#268 add compression option for binary protocol"
  [#269]: https://github.com/ClickHouse/pg_clickhouse/pull/269
    "ClickHouse/pg_clickhouse#269 Add support for PostgreSQL 19beta1"
  [#270]: https://github.com/ClickHouse/pg_clickhouse/pull/270
    "ClickHouse/pg_clickhouse#270 Improve Regex flag mapping & support regexp_match"
  [#271]: https://github.com/ClickHouse/pg_clickhouse/pull/271
    "ClickHouse/pg_clickhouse#271 Parse regex flags separate from emitting them"
  [#272]: https://github.com/ClickHouse/pg_clickhouse/pull/272
    "ClickHouse/pg_clickhouse#272 feat: add three-state secure option (on/off/auto) for TLS control"
  [#281]: https://github.com/ClickHouse/pg_clickhouse/pull/281
    "ClickHouse/pg_clickhouse#281 Properly free Curl memory on palloc error"
  [#282]: https://github.com/ClickHouse/pg_clickhouse/pull/282
    "ClickHouse/pg_clickhouse#282 Free batch context on re-scan"
  [clang-format]: https://clang.llvm.org/docs/ClangFormat.html
  [#283]: https://github.com/ClickHouse/pg_clickhouse/pull/283
    "ClickHouse/pg_clickhouse#283 clang-format"
  [#285]: https://github.com/ClickHouse/pg_clickhouse/pull/285
    "ClickHouse/pg_clickhouse#285 Don't use `IN` for empty array (`ANY('{}')`)"

## [v0.3.1] — 2026-06-02

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.3 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Replaced the `clickhouse-cpp` binary client with [ClickHouse/clickhouse-c],
    pulled in as a git submodule and included in the release package under
    `vendor/clickhouse-c`. This change eliminates conflicts between the C++
    and Postgres memory & exception handling and streams query results by the
    ClickHouse block for reduced memory consumption. It also greatly reduces
    build time and the size of the library by over 75%. Thanks to serprex for
    the the new library and the PR ([#254]).
*   Added multidimensional array support across `SELECT` and `INSERT` to both
    the binary and http drivers. Rectangular ClickHouse `Array(Array(...))`
    values now map to PostgreSQL multidimensional arrays (jagged arrays not
    supported) and PostgreSQL multidimensional arrays inserted into ClickHouse
    `Array(Array(...))` columns preserve their nesting. Thanks to serprex for
    the PR ([#233]).
*   Added pushdown for [re2 extension] functions introduced in pg_re2 v0.3.0:
    `re2extractallgroupshorizontal`, `re2extractallgroupsvertical`,
    `re2regexpquotemeta`, and `re2splitbyregexp`. Thanks to serprex for the PR
    ([#232]).
*   Add pushdown for the Postgres regular expression flag `w` as `m` in
    ClickHouse.

### 🐞 Bug Fixes

*   Fixed incorrect casting of ClickHouse `UInt16` values to `int16` in the
    Binary driver. They now correctly convert to `int32` (Postgres `INT4`).
    Part of the omnibus binary c driver conversion contributed by serprex
    ([#233]).

  [v0.3.1]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.3.0...v0.3.1
  [#232]: https://github.com/ClickHouse/pg_clickhouse/pull/232
    "ClickHouse/pg_clickhouse#232 pushdown for new functions in pg_re2 0.3"
  [#233]: https://github.com/ClickHouse/pg_clickhouse/pull/233
    "ClickHouse/pg_clickhouse#233 Support multidimensional arrays"
  [ClickHouse/clickhouse-c]: https://github.com/ClickHouse/clickhouse-c
  [#254]: https://github.com/ClickHouse/pg_clickhouse/pull/254
    "ClickHouse/pg_clickhouse#254 Replace clickhouse-cpp with clickhouse-c"

## [v0.3.0] — 2026-05-11

This release makes binary-compatible changes to the v0.2 releases. Once
installed, any existing use of pg_clickhouse v0.2 will benefit from its
improvements on reload. The only change that requires an upgrade revokes
`EXECUTE` from `clickhouse_raw_query()`. We recommend running this command
make this security-sensitive change:

```sql
ALTER EXTENSION pg_clickhouse UPDATE TO '0.3';
```

### ⚡ Improvements

*   Added pushdown for [re2 extension] functions, if available, to their
    ClickHouse equivalents (e.g., `re2match` → `match`, `re2extractall` →
    `extractAll`). Thanks to serprex for the PR ([#204]).
*   Added pushdown for [fuzzystrmatch] functions `soundex()` and
    `levenshtein()` (2-arg, mapped to `editDistanceUTF8`). Thanks to serprex
    for the PR ([#210]).
*   Added mapping for `JSON` => `jsonb` to the binary driver (requires
    ClickHouse 24.10 or later).
*   Added support for ClickHouse `JSON` mapped to Postgres `json`, supporting
    all the same operators and functions as the `jsonb` mapping.
*   Added pushdown for `to_char(timestamp[tz], fmt)` to ClickHouse
    `formatDateTime()`, with strict format-string validation.  Only pushes
    down when the format is a constant whose every keyword has an identical CH
    equivalent (`YYYY`, `MM`, `DD`, `DDD`, `HH24`, `HH12`, `HH`, `MI`, `SS`,
    `Q`, `Mon`, `Dy`, `AM`/`PM`, plus lowercase variants). Thanks to serprex
    for the PR ([#244]).
*   Made builtin function pushdown opt-in: Postgres builtins now ship to
    ClickHouse only when explicitly mapped, so name or signature differences
    cannot silently alter results. Thanks to serprex for the PR ([#245]).
*   Added explicit mappings for `mod`, `pow`/`power`, `bit_count(bytea)`, and
    `reverse(text)` (→ `reverseUTF8`) to retain previously working pushdowns.
    Thanks to serprex for the PR ([#245]).

### 🐞 Bug Fixes

*   Fixed `EXPLAIN (VERBOSE)` failing with "could not find window clause for
    winref N" when window functions push down to ClickHouse. Thanks to serprex
    for the PR ([#223]).
*   Fixed the parsing of strings that start with `[` in the http driver so
    that it no longer assumes it's the start of an array. Thanks to Kaushik
    Iska for the PR ([#234]).
*   Fixed the parsing of strings in the http driver to distinguish a true
    `NULL` value from a string containing `\N`. Thanks to Kaushik
    Iska for the PR ([#235]).
*   Fixed the `column_name` foreign-table column option being ignored by
    `INSERT`, which caused the binary engine to fail to match ClickHouse block
    columns and the HTTP engine to deparse PostgreSQL attribute names. Thanks
    to serprex for the PR ([#231]).
*   Fixed `length(text)` and `strpos(text, text)` pushdown to map to
    `lengthUTF8` and `positionUTF8` rather than ClickHouse's byte-counting
    `length` and `position`, matching Postgres character semantics. Thanks to
    serprex for the PR ([#245]).
*   Stopped pushing down `asin`, `acos`, `atanh`, and `acosh`: Postgres raises
    an error on out-of-range input where ClickHouse returns `NaN`. Evaluating
    locally preserves Postgres semantics. Thanks to serprex for the PR
    ([#245]).

### 📚 Documentation

*   Added "Extension Pushdown" section to the [reference
    docs](doc/pg_clickhouse.md), covering re2, intarray, and fuzzystrmatch
    support.
*   Added recommendation to the [reference docs](doc/pg_clickhouse.md) to
    consider using the [re2 extension] and disabling Postgres regular
    expression pushdown.
*   Documented the `column_name` foreign table column option in the [reference
    docs](doc/pg_clickhouse.md).
*   Added `jsonb_extract_path_text()` and `jsonb_extract_path()` to the list
    of push down functions in the [reference docs](doc/pg_clickhouse.md),
    along with `json_extract_path_text()` and `json_extract_path()`, which are
    new in this release.
*   Fixed the reversed descriptions of `->>` and `->` in the list of pushed
    down operators in the [reference docs](doc/pg_clickhouse.md).

### 🚀 Distribution

*   Added the [ca-certificates package] and the [re2 extension] to the OCI
    (née Docker) images.

### 🔏 Security Fixes

*   Added SQL to revoke `EXECUTE` permission on `clickhouse_raw_query()` from
    `PUBLIC`. Leaving it executable by `PUBLIC` would allow any database user
    to reach internal services (metadata endpoints, private APIs, etc.) from
    the PostgreSQL server — a classic [SSRF] vector. This ensures that admins
    can limit access only to those who legitimately need to execute ad-hoc
    ClickHouse queries (e.g., a dedicated ClickHouse admin role). Thanks to
    Andrey Borodin for the PR ([#228]).

  [v0.3.0]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.2.0...v0.3.0
  [ca-certificates package]: https://packages.debian.org/source/trixie/ca-certificates
    "Debian Packages: Common CA certificates"
  [re2 extension]: https://github.com/ClickHouse/pg_re2
    "ClickHouse/pg_re2: ClickHouse-compatible regex functions using RE2"
  [#204]: https://github.com/ClickHouse/pg_clickhouse/pull/204
    "ClickHouse/pg_clickhouse#204 Support pushdown for re2 extension"
  [fuzzystrmatch]: https://www.postgresql.org/docs/current/fuzzystrmatch.html
    "PostgreSQL Docs: fuzzystrmatch"
  [#210]: https://github.com/ClickHouse/pg_clickhouse/pull/210
    "ClickHouse/pg_clickhouse#210 Support pushing down soundex & levenshtein from fuzzystrmatch"
  [#223]: https://github.com/ClickHouse/pg_clickhouse/pull/223
    "ClickHouse/pg_clickhouse#223 Fix EXPLAIN (VERBOSE) for window functions"
  [#234]: https://github.com/ClickHouse/pg_clickhouse/pull/234
    "ClickHouse/pg_clickhouse#234 Make TSV parser column-type-aware for bracket-leading strings"
  [#235]: https://github.com/ClickHouse/pg_clickhouse/pull/235
    "ClickHouse/pg_clickhouse#235 Detect TSV NULL marker before unescaping"
  [#231]: https://github.com/ClickHouse/pg_clickhouse/pull/231
    "ClickHouse/pg_clickhouse#231 Fix column_name option not being respected by inserts"
  [#244]: https://github.com/ClickHouse/pg_clickhouse/pull/244
    "ClickHouse/pg_clickhouse#244 Push down compatible to_char"
  [#223]: https://github.com/ClickHouse/pg_clickhouse/pull/223
    "pg_clickhouse#223 Fix EXPLAIN (VERBOSE) for window functions"
  [SSRF]: https://en.wikipedia.org/wiki/Server-side_request_forgery
    "Wikipedia: Server-side request forgery"
  [#228]: https://github.com/ClickHouse/pg_clickhouse/pull/228
    "pg_clickhouse#228 Security: revoke PUBLIC execute on clickhouse_raw_query"
  [#245]: https://github.com/ClickHouse/pg_clickhouse/pull/245
    "ClickHouse/pg_clickhouse#245 Don't push down functions by default"

## [v0.2.0] — 2026-04-13

This release makes binary-compatible changes to the v0.1 releases. Once
installed, any existing use of pg_clickhouse v0.1 will benefit from its
improvements on reload. The only new feature that requires an upgrade is the
`pgch_version()` function. Run this command to add it to the extension:

```sql
ALTER EXTENSION pg_clickhouse UPDATE TO '0.2';
```

### ⚡ Improvements

*   Changed the pushdown mappings for the current date and timestamp functions
    to account for the session time zone and Postgres-standard millisecond
    precision, as follows:
    *   `CURRENT_DATE` -> `toDate(now(TZ))`
    *   `CURRENT_TIMESTAMP` and `LOCALTIMESTAMP` => `now64(9, TZ)`
    *   `CURRENT_TIMESTAMP(n)` and `LOCALTIMESTAMP(n)` => `now64(n, TZ)`
    *   `clock_timestamp()`, `statement_timestamp()`, &
        `transaction_timestamp()` => `nowInBlock64(n, TZ)`
*   Added pushdown for the `CURRENT_TIME` and `LOCALTIME` SQL Value Functions
    to `toTime64(now64(6, TZ), 6)`, supported by ClickHouse 25.8+.
*   Added `pgch_version()`, which returns the full semantic version.
    This is the same value visible in `pg_get_loaded_modules()`, but available
    in Postgres versions prior to 18, and without having to load
    pg_clickhouse in advance.
*   Added support for pushing down the flags passed to `regexp_like()` by
    prepending them to the regular expression (e.g., `(?i)foo`). If any of the
    flags cannot be pushed down, the regular expression function will not be
    pushed own.
*   Added pushdown for `regexp_split_to_array()` to `splitByRegexp()`,
    including pushdown of applicable flags.
*   Added pushdown mappings for array functions: `array_cat`, `array_append`,
    `array_remove`, `array_to_string`, `cardinality`, `array_length`,
    `array_prepend`, `string_to_array`, `trim_array`, `array_fill`,
    `array_reverse`, `array_shuffle`, `array_sample`, `array_sort`.
*   Added mapping for `split_part()` to pushdown `splitByString()[n]`.
*   Added pushdown for array operators: `@>` (`hasAll`), `<@` (`hasAll`),
    `&&` (`hasAny`).
*   Array slice syntax (`arr[L:U]`, `arr[:U]`, `arr[L:]`) now pushes down
    as `arraySlice()`.
*   Added mapping for `regexp_replace(4-arg)` to pushdown to
    `replaceRegexpAll()` when the `g` flag is set, and to prepend compatible
    flags to the pushed down expression, or not to push down if any are not
    compatible.
*   All regular expression functions with compatible flags and all regular
    expression operators now push down prepended with `(?-s)` unless the `s`
    flag is set, so that the behavior more closely approximates that of
    Postgres.
*   Added the `pg_clickhouse.pushdown_regex` setting to prevent regular
    expressions from being pushed down.

### ⬆️ Dependency Updates

*   Updated vendored clickhouse-cpp library to v2.6.1.

### 🐞 Bug Fixes

*   Fixed a malformed type name in the error message when the http driver is
    unable to map a ClickHouse type to a Postgres type.
*   Fixed reversal of the arguments passed to the ClickHouse `match()`
    function by the mapping from `regexp_like()`.
*   `array_dims`, `array_ndims`, `array_lower`, `array_upper`, `array_replace`,
    `array_positions`, `array_fill (3-arg)`, `array_sort (3-arg)`, and
    `string_to_array(3-arg)` now evaluate locally instead of being pushed to
    ClickHouse where they would fail.
*   Changed pushdown for `regexp_replace(3-arg)` from `replaceRegexpAll()` to
    `replaceRegexpOne()`.

### 📔 Notes

*   Added tests to ensure that `concat_ws()` successfully pushes down to the
    compatible function of the same name (an alias for [concatWithSeparator]).

  [v0.2.0]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.10...v0.2.0
  [concatWithSeparator]: https://clickhouse.com/docs/sql-reference/functions/string-functions#concatWithSeparator


## [v0.1.10] — 2026-04-06

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Added mapping for the `JSON` and `JSONB` `-> TEXT` and `->> TEXT`
    operators to be passed down to ClickHouse using its [sub-column syntax].
    Thanks Kaushik Iska for the PR ([#169]).
*   Added pushdown support for `jsonb_extract_path_text()` and
    `jsonb_extract_path()` to ClickHouse [sub-column syntax]. Thanks Kaushik
    Iska for the PR ([#176]).
*   Added mapping to push down `now()` to [now64] rather than [now], as
    previously, because PostgreSQL's `now()` produces sub-second precision, so
    should its clickHouse equivalent.
*   Added mappings to push down the Postgres `statement_timestamp()`,
    `transaction_timestamp()`, and `clock_timestamp()` functions to to
    [nowInBlock64][] (requires ClickHouse 25.8 or higher).
*   Pushdown window functions (`ROW_NUMBER`, `RANK`, `DENSE_RANK`, `LEAD`,
    `LAG`, `FIRST_VALUE`, `LAST_VALUE`, `NTH_VALUE`, `NTILE`, `CUME_DIST`,
    `PERCENT_RANK`, `MIN`/`MAX OVER`) to ClickHouse instead of computing
    them locally. Thanks Kaushik Iska for the PR ([#175]).
*   Pushdown `bool_and`/`every` as `groupBitAnd`, `bool_or` as `groupBitOr`,
    and `string_agg` as `groupConcat` to ClickHouse. Thanks serprex for the PR
    ([#184]).
*   Added mapping to push down the Postgres "SQL Value Functions", including
    `CURRENT_TIMESTAMP`, `CURRENT_USER`, and `CURRENT_DATABASE`.
*   Changed the behavior of `CURRENT_DATABASE()` to push down the name of the
    current Postgres database rather than to the ClickHouse
    `current_database()` function.
*   Added result set streaming to the HTTP driver. The new `fetch_size` server
    and table option specifies the size of each batch to stream and defaults
    to `50000000`, about 50MB. Set it to `0` to disable streaming altogether.
    A testing loading a 1GB table reduced memory consumption from over 1GB to
    73MB peak. Thanks Kaushik Iska for the testing and PR ([#181]).

### 🐛 Bug Fixes

*   Improved memory management, fixing potential crashes in out of memory
    situations. Thanks to serprex for the PRs ([#173], [#173]).
*   Fixed issue where the `-Merge` suffix was not consistently appended to
    aggregates on `AggregateFunction` columns. Thanks to serprex for the PR
    ([#179]).
*   Fixed `NTILE`, `CUME_DIST`, and `PERCENT_RANK` pushdown failing because
    the FDW emitted a `ROWS UNBOUNDED PRECEDING` frame clause that ClickHouse
    rejects for ranking functions. Thanks serprex for the PR ([#184]).
*   `regr_avgx`, `regr_avgy`, `regr_count`, `regr_intercept`, `regr_r2`,
    `regr_slope`, `regr_sxx`, `regr_sxy`, `regr_syy`, `json_agg_strict`, and
    `jsonb_agg_strict` now evaluate locally instead of being pushed to
    ClickHouse where they would fail. Thanks serprex for the PR ([#184]).

### 📔 Notes

*   Eliminated use of a constant that required libcurl 7.87.0, restoring
    support for earlier versions.
*   Introduced clang-tidy and integrated it into `make lint` and for use in
    CI. Thanks to serprex for the PR ([#177]).

  [v0.1.10]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.6...v0.1.10
  [sub-column syntax]: https://clickhouse.com/docs/sql-reference/data-types/newjson#reading-json-paths-as-sub-columns
    "ClickHouse Docs: Reading JSON paths as sub-columns"
  [#169]: https://github.com/ClickHouse/pg_clickhouse/pull/169
    "pg_clickhouse#169 Push down jsonb -> and ->> operators as ClickHouse dot notation"
  [#176]: https://github.com/ClickHouse/pg_clickhouse/pull/176
    "pg_clickhouse#176 Pushdown jsonb_extract_path_text and jsonb_extract_path"
  [#173]: https://github.com/ClickHouse/pg_clickhouse/pull/173
    "pg_clickhouse#173 ch_http_simple_query: return NULL on OOM"
  [#178]: https://github.com/ClickHouse/pg_clickhouse/pull/178
    "pg_clickhouse#178 pglink.c: handle OOM preventing error being set"
  [#175]: https://github.com/ClickHouse/pg_clickhouse/pull/175
    "pg_clickhouse#175 Pushdown window functions"
  [#179]: https://github.com/ClickHouse/pg_clickhouse/pull/179
    "pg_clickhouse#179 Fix appending Merge suffix incorrectly"
  [now64]: https://clickhouse.com/docs/sql-reference/functions/date-time-functions#now64
  [now]: https://clickhouse.com/docs/sql-reference/functions/date-time-functions#now
  [nowInBlock64]: https://clickhouse.com/docs/sql-reference/functions/date-time-functions#nowInBlock64
  [#177]: https://github.com/ClickHouse/pg_clickhouse/pull/177
    "pg_clickhouse#177 clang-tidy static analysis"
  [#181]: https://github.com/ClickHouse/pg_clickhouse/pull/181
    "pg_clickhouse#181 HTTP streaming"
  [#184]: https://github.com/ClickHouse/pg_clickhouse/pull/184
    "pg_clickhouse#184 More function support fixes"

## [v0.1.6] — 2026-04-02

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Added support for the PostgreSQL `to_timestamp(float8)` function, mapped
    to `fromUnixTimestamp(toInt64())` in ClickHouse.

### 🪲 Bug Fixes

*   Disabled query pushdown for JSONB subscript syntax (e.g.,
    `col_name['field']`) for now. Thanks Kaushik Iska for the PR ([#161]).
*   Added query cancellation via Ctrl-C and `statement_timeout` to the binary
    driver. Thanks Kaushik Iska for the PR ([#162]) that fixed this issue
    ([#41]).
*   Fixed `LIKE`, `ILIKE`, and regex operator pushdown, including `~~*`,
    `!~~*`, `~`, `!~`, `~*`, `!~*`. Thanks Kaushik Iska for the PR ([#164]).

  [v0.1.6]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.5...v0.1.6

## [v0.1.5] — 2026-03-20

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### 🔏 Security Fixes

*   Changed the http driver connection function to raise an error if the
    database name contains line ending characters to prevent HTTP header
    injection ([#155]).
*   Fixed an SQL injection vulnerability in parsing of parameters to the
    `engine 'CollapsingMergeTree($sign)` option to `CREATE FOREIGN TABLE`.
    Thanks to theinfosecguy for the report ([9b10133])!

### 🪲 Bug Fixes

*   Fixed a crash due to an unexpected EOF while the http driver parses a
    response. Thanks to @serprex for the fix ([#153])
*   Fixed a crash due to an unchecked memory allocation while the http driver
    reads a response. Thanks to @serprex for the fix ([#154]).

  [v0.1.5]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.4...v0.1.5
  [#153]: https://github.com/ClickHouse/pg_clickhouse/pull/153
    "ClickHouse/pg_clickhouse#153 Fix parsing ClickHouse string with \ at end"
  [#154]: https://github.com/ClickHouse/pg_clickhouse/pull/154
    "ClickHouse/pg_clickhouse#154 Detect allocation failure & abort curl write in that circumstance"
  [#155]: https://github.com/ClickHouse/pg_clickhouse/pull/155
    "ClickHouse/pg_clickhouse#155 Prevent line endings in http dbname header"
  [#161]: https://github.com/ClickHouse/pg_clickhouse/pull/161
    "ClickHouse/pg_clickhouse#161 Fix jsonb subscript pushdown on ClickHouse JSON columns"
  [#162]: https://github.com/ClickHouse/pg_clickhouse/pull/162
    "ClickHouse/pg_clickhouse#162 Support query cancellation for the binary driver"
  [#41]: https://github.com/ClickHouse/pg_clickhouse/pull/41
    "ClickHouse/pg_clickhouse#41 Support Immediate Interrupt"
  [#164]: https://github.com/ClickHouse/pg_clickhouse/pull/164
    "ClickHouse/pg_clickhouse#164 Fix ILIKE and POSIX regex operator pushdown"
  [9b10133]: https://github.com/ClickHouse/pg_clickhouse/commit/9b10133

## [v0.1.4] — 2026-02-17

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Added support for the PostgreSQL `md5()` function, mapped to
    `lower(hex(MD5()))` in ClickHouse.
*   Added support for mapping PostgreSQL BYTEA columns to ClickHouse String
    columns.
*   Added explicit setting of `format_tsv_null_representation` and
    `output_format_tsv_crlf_end_of_line` to all http requests, as unexpected
    values will interfere with its operation.
*   Improved the error message from the binary driver when attempting to
    insert a `NULL` into a column that is not `Nullable(T)`.

### 🪲 Bug Fixes

*   Fixed binary driver errors when attempting to insert a `NULL` value into
    `Nullable` Numeric, Text, `Enum`, `UUID`, and `INET` columns. Thanks to
    Rahul Mehta for the report ([#140]).
*   Fixed http driver array parsing, which previously did not properly parse
    string values and would raise an error on values containing brackets
    (`[]`). Thanks to serprex for the spot (#142).
*   Fixed a bug where the binary driver would raise an error on an empty
    array.

### 📔 Notes

*   Refactored and improved the http engine's result processing, bringing it
    into closer alignment with the binary engine and removing double
    processing of row values.
*   The http driver now ignores the following session settings from the
    `pg_clickhouse.session_settings` to prevent them from interfering with its
    operation: `date_time_output_format`, `format_tsv_null_representation`,
    and `output_format_tsv_crlf_end_of_line`.

  [v0.1.4]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.3...v0.1.4
  [#140]: https://github.com/ClickHouse/pg_clickhouse/pull/140
    "ClickHouse/pg_clickhouse#140 Connection Terminates Unexpectedly When Using NULL Value for UUID"
  [#141]: https://github.com/ClickHouse/pg_clickhouse/pull/141
    "ClickHouse/pg_clickhouse#141 Refactor http_fetch_row to resemble binary_fetch_row"

## [v0.1.3] — 2026-01-23

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Changed the default mapping for `DateTime` and `DateTime64` values from
    `TIMESTAMP` to `TIMESTAMPTZ`, because ClickHouse stores `DateTime`s as a
    Unix timestamp, always normalized to UTC, even if it displays as a
    different time zone. As of the first bug fix listed below, pg_clickhouse
    (almost) always fetches these values in UTC, so can store them as
    `TIMESTAMPTZ` values.
*   Implemented `INSERT` support for the UUID and INET (IPv4 and IPv6) types.
    Thanks to Rahul Mehta for the report ([#127])!

### 🪲 Bug Fixes

*   Fixed time zone conversion in the http engine. Does not work with
    parameterized execution on ClickHouse versions prior to 25.8 due to
    [ClickHouse Issue 88088]; recommend using the binary engine for tables
    with timestamp values on earlier ClickHouse versions to avoid the issue.
*   Fixed a server crash when attempting to insert types not yet supported by
    the binary engine.

### 🚀 Distribution

*   Added the [security policy](SECURITY.md).

### 📔 Notes

*   [Scripted] the generation of the TPC-H results table and updated it in the
    [README](README.md).
*   Cleaned up some comments and old references to postgres_fdw left from the
    original fork in 2019.
*   Added tests demonstrating subqueries that pg_clickhouse does not yet push
    down, to be improved in future releases.

### 🏗️ Build Setup

*   Added pre-commit hooks to lint the code, including for indentation
    enforced by `pg_bsd_indent`. A new workflow ensures consistency for these
    quality checks. Relatedly, a number of issues found by the linters have
    been corrected.
*   Configured `make installcheck` to run the tests in parallel, resulting in
    far faster test execution on multi-core systems. Adjusted the schemas in
    which some of the tests work to ensure they don't stomp on each other.

  [v0.1.3]: https://github.com/ClickHouse/pg_clickhouse/compare/v0.1.2...v0.1.3
  [ClickHouse Issue 88088]: https://github.com/ClickHouse/ClickHouse/pull/88088
  [#127]: https://github.com/ClickHouse/pg_clickhouse/issues/127
    "ClickHouse/pg_clickhouse#127 INSERT into ClickHouse table with UUID column fails: unexpected column type for 2950: UUID"
  [Scripted]: https://github.com/ClickHouse/pg_clickhouse/tree/main/dev/tpch
    "pg_clickhouse: TPC-H Benchmark"

## [v0.1.2] — 2026-01-07

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Added support for parameterized execution, including `PREPARE` and
    `EXECUTE`, by converting PostgreSQL `$1`-style parameters to ClickHouse
    `{param:type}`-style parameters.
*   Added support for inserting arrays to the http engine.

### 🪲 Bug Fixes

*   Fixed the http engine's parsing of UUID arrays selected from ClickHouse.
*   Fixed the binary engine's conversion of Date values, which in arrays ended
    up too large by several orders of magnitude (e.g., `2025-12-05` would be
    converted to `10529827-09-17` 😱). Thanks to Tom Lane for the pointer to
    the proper function to easily convert epoch seconds to a date.
*   Fixed a binary engine bug where dates and timestamps for epoch 0
    (`1970-01-01 00:00:00`) rendered as `NULL`.
*   Added support for the `Date32` ClickHouse type.
*   Fixed conversion of `array_agg()` to support ClickHouse versions prior to
    23.8.
*   Fixed the precision of fractional seconds in the binary engine's
    conversion of ClickHouse `DateTime64` values to Postgres `TIMESTAMP`
    ([#114]).

### 📔 Notes

*   Removed unused code designed to support custom PostgreSQL extensions:
    [ajbool], ajtime, [country], and [istore].
*   Tweaked cost estimation to encourage pushdown of `min()` and `max()`.

### 📚 Documentation

*   Documented `IMPORT FOREIGN SCHEMA` identifier case preservation behavior.
*   Fixed the Postgres Docker start and connect info in the
    [tutorial](doc/tutorial.md).
*   Fixed the commands to start and connect to the pg_clickhouse Docker image
    in the [tutorial].
*   Added complete DML documentation to the [reference
    docs](doc/pg_clickhouse.md), including the new `PREPARE`/`EXECUTE` support
    and `INSERT`, `SET`, `COPY`, as well as shared library preloading.
*   Documented the Postgres aggregate functions known (via new tests) to push
    down to ClickHouse.

  [v0.1.2]: https://github.com/clickhouse/pg_clickhouse/compare/v0.1.1...v0.1.2
  [ajbool]: https://pgxn.org/dist/ajbool/ "ajbool on PGXN"
  [country]: https://pgxn.org/dist/country/ "country on PGXN"
  [istore]: https://pgxn.org/dist/istore/ "istore on PGXN"
  [tutorial]: ./doc/tutorial.md
  [#114]: https://github.com/ClickHouse/pg_clickhouse/pull/114
    "ClickHouse/pg_clickhouse#114 Binary Engine DateTime64 Parsing Loses Precision"

## [v0.1.1] — 2025-12-17

This release makes binary-only changes. Once installed, any existing use of
pg_clickhouse v0.1 will get its benefits on reload without needing to
`ALTER EXTENSION UPDATE`.

### ⚡ Improvements

*   Refactored the internal handling of the `pg_clickhouse.session_settings`
    GUC to parse the settings only once rather than for every query sent to
    ClickHouse

### 🔏 Security Fixes

*   Updated the SQL query rewriting to properly quote strings and identifiers
    in SQL queries sent to ClickHouse, fixing potential SQL injection
    vulnerabilities, notably via `IMPORT SCHEMA`. This has the effect of
    preserving mixed-case and uppercase identifiers. ([54342bb])

### 🪲 Bug Fixes

*   Fixed a crash when sending an empty `COPY FROM` via the binary driver.

### ⬆️ Dependency Updates

*   Updated vendored clickhouse-cpp library

### 🏗️ Build Setup

*   Fixed the `Makefile` targets so that calling `make install` without first
    calling `make` will properly create the versioned SQL file.

### 📚 Documentation

*   Added a [versioning policy] the documentation
*   Fixed the badges and broken TPC-H links in [README.md]
*   Added PGXN installation instructions to [README.md]

  [v0.1.1]: https://github.com/clickhouse/pg_clickhouse/compare/v0.1.0...v0.1.1
  [versioning policy]: ./doc/pg_clickhouse.md#versioning-policy
  [README.md]: README.md
  [54342bb]: https://github.com/ClickHouse/pg_clickhouse/commit/54342bb

## [v0.1.0] — 2025-12-09

### ⚡ Improvements

*   Improved function and aggregate pushdown
*   Added TLS support to both the http and binary engines
*   Added pushdown aggregate functions:
    *   `uniq()`
    *   `uniqExact()`
    *   `uniqCombined()`
    *   `uniqCombined64()`
    *   `uniqExact()`
    *   `uniqHLL12()`
    *   `uniqTheta()`
*   Added pushdown functions:
    *   `toUInt8()`
    *   `toUInt16()`
    *   `toUInt32()`
    *   `toUInt64()`
    *   `toUInt128()`
    *   `quantile()`
    *   `quantileExact()`
*   Mapped PostgreSQL `regexp_like()` to push down to ClickHouse `match()`
    function
*   Mapped PostgreSQL `extract()` to push down to equivalent ClickHouse
    DateTime extraction functions (already mapped to `date_part()`)
*   Mapped PostgreSQL `percentile_cont()` ordered set aggregate function to
    push down to the ClickHouse `quantile()` parametric aggregate function
*   Mapped the `COUNT()` return value to `bigint`
*   Added the query text and, for the http engine, the status code to error
    messages
*   Added `pg_clickhouse.session_settings` GUC, defaulting to
    `join_use_nulls 1, group_by_use_nulls 1, final 1`
*   Added mappings and support for additional data types:
    *   `Bool` => `boolean`
    *   `Decimal` => `numeric`
    *   `JSON` => `jsonb` (http engine only)
*   Added the `dbname` option to http engine connections, including
    `clickhouse_raw_query()`
*   Added LEFT SEMI JOIN pushdown for `EXISTS()` subqueries

### 🏗️ Build Setup

*   Ported from clickhouse_fdw
*   Made lots of general code cleanup
*   Added PGXS build pipeline
*   Added PGXN and GitHub release workflows
*   Added `pg_clickhouse` OCI image workflow that publishes to
    ghcr.io/clickhouse/pg_clickhouse, with tags for PostgreSQL versions 13-18

### 📚 Documentation

*   Added tutorial in [doc/tutorial.md](doc/tutorial.md)
*   Added reference documentation in [doc/pg_clickhouse.md](doc/pg_clickhouse.md)

### 🪲 Bug Fixes

*   Fixed `dictGet()`, `argMin()`, and `argMax()`
*   Fixed bug in filtered `COUNT()`
*   Fixed `AggregateFunction` option to propagate to a nested aggregate
    function call
*   Improved unsigned integer support

### ⬆️ Dependency Updates

*   Updated vendored clickhouse-cpp library
*   Reimplemented binary engine inserts with clickhouse-cpp improvements
*   Support and tested against PostgreSQL 13-18
*   Support and tested against ClickHouse 23-25

### 📔 Notes

*   Set full version in `PG_MODULE_MAGIC_EXT`
*   Set to default ports to TLS for ClickHouse Cloud host names

  [v0.1.0]: https://github.com/clickhouse/pg_clickhouse/compare/a1487bd...v0.1.0
