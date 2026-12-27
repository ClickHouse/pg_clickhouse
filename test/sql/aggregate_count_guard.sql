\unset ECHO
SET client_min_messages = notice;
SET datestyle = 'ISO';
SET session timezone = 'UTC';

-- Ungrouped sum, avg, min, and max return NULL for empty input. ClickHouse
-- answers the plain functions from the statistics of its data parts, so they
-- are sent as if(count() = 0, NULL, f(x)) rather than fOrNull(x).
CREATE SERVER guard_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER guard_admin;

CREATE SERVER guard_bin_svr FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (dbname 'guard_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER guard_bin_svr;

CREATE SERVER guard_http_svr FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (dbname 'guard_test', driver 'http');
CREATE USER MAPPING FOR CURRENT_USER SERVER guard_http_svr;

CALL clickhouse_perform('guard_admin', 'DROP DATABASE IF EXISTS guard_test');
CALL clickhouse_perform('guard_admin', 'CREATE DATABASE guard_test');
CALL clickhouse_perform('guard_admin', $$
    CREATE TABLE guard_test.t (
        id  Int64          NOT NULL,
        v   Int32          NOT NULL,
        n   Nullable(Int32),
        d   Decimal(10, 2) NOT NULL,
        f   Float64        NOT NULL,
        s   String         NOT NULL,
        day Date           NOT NULL
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('guard_admin', $$
    CREATE TABLE guard_test.empty (
        id  Int64          NOT NULL,
        v   Int32          NOT NULL,
        n   Nullable(Int32),
        d   Decimal(10, 2) NOT NULL,
        f   Float64        NOT NULL,
        s   String         NOT NULL,
        day Date           NOT NULL
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('guard_admin', $$
    CREATE TABLE guard_test.nulls (
        id Int64 NOT NULL,
        n  Nullable(Int32),
        s  Nullable(String)
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('guard_admin', $$
    INSERT INTO guard_test.t VALUES
        (1, 10, NULL, 1.50, 0.5, 'a', '2025-01-01'),
        (2, 20, 5,    2.25, 1.5, 'b', '2025-01-02'),
        (3, 30, NULL, 3.00, 2.5, 'c', '2025-01-03'),
        (4, 40, 7,    4.25, 3.5, 'd', '2025-01-04')
$$);
CALL clickhouse_perform('guard_admin', $$
    INSERT INTO guard_test.nulls VALUES (1, NULL, NULL), (2, NULL, NULL)
$$);

CREATE SCHEMA guard_bin;
CREATE SCHEMA guard_http;
IMPORT FOREIGN SCHEMA guard_test FROM SERVER guard_bin_svr INTO guard_bin;
IMPORT FOREIGN SCHEMA guard_test FROM SERVER guard_http_svr INTO guard_http;

-- Show only the query sent to ClickHouse, so the output does not depend on the
-- shape of the Postgres plan.
CREATE FUNCTION guard_remote_sql(q text) RETURNS SETOF text LANGUAGE plpgsql AS $$
DECLARE
    line text;
BEGIN
    FOR line IN EXECUTE 'EXPLAIN (VERBOSE, COSTS OFF) ' || q LOOP
        IF line LIKE '%Remote SQL:%' THEN
            RETURN NEXT btrim(line);
        END IF;
    END LOOP;
END
$$;

-- All four functions, on columns of several types.
SELECT * FROM guard_remote_sql($$
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*) FROM guard_bin.t
$$);
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*) FROM guard_bin.t;
SELECT * FROM guard_remote_sql($$
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*) FROM guard_http.t
$$);
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*) FROM guard_http.t;

-- An expression as the argument.
SELECT * FROM guard_remote_sql($$
SELECT sum(v), sum(v + 1), sum(v + 2) FROM guard_bin.t
$$);
SELECT sum(v), sum(v + 1), sum(v + 2) FROM guard_bin.t;

-- With a condition, and in HAVING.
SELECT * FROM guard_remote_sql($$
SELECT sum(v), max(s) FROM guard_bin.t WHERE id > 2
$$);
SELECT sum(v), max(s) FROM guard_bin.t WHERE id > 2;
SELECT * FROM guard_remote_sql($$
SELECT sum(v) FROM guard_bin.t HAVING sum(v) > 50
$$);
SELECT sum(v) FROM guard_bin.t HAVING sum(v) > 50;

-- Empty input: NULL, not 0 or NaN, with a condition that matches no row and
-- on an empty table.
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*)
  FROM guard_bin.t WHERE id > 100;
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*)
  FROM guard_bin.empty;
SELECT sum(v), avg(v), min(day), max(s), sum(d), avg(f), count(*)
  FROM guard_http.empty;

-- Nullable argument: NULL values are skipped, and NULL remains if no value is
-- left.
SELECT * FROM guard_remote_sql($$
SELECT sum(n), avg(n), min(n), max(n) FROM guard_bin.t
$$);
SELECT sum(n), avg(n), min(n), max(n) FROM guard_bin.t;
SELECT sum(n), avg(n), min(n), max(n) FROM guard_bin.t WHERE n IS NULL;
SELECT sum(n), avg(n), min(n), max(s) FROM guard_bin.nulls;
SELECT sum(n), avg(n), min(n), max(s) FROM guard_http.nulls;

-- Keep the -OrNull form where the count check does not apply: FILTER,
-- DISTINCT, and GROUP BY (no check needed for a group with rows).
SELECT * FROM guard_remote_sql($$
SELECT sum(v) FILTER (WHERE id > 100), max(s) FILTER (WHERE id > 100)
  FROM guard_bin.t
$$);
SELECT sum(v) FILTER (WHERE id > 100), max(s) FILTER (WHERE id > 100)
  FROM guard_bin.t;
SELECT * FROM guard_remote_sql($$
SELECT sum(DISTINCT v), avg(DISTINCT v) FROM guard_bin.t
$$);
SELECT sum(DISTINCT v), avg(DISTINCT v) FROM guard_bin.t;
SELECT * FROM guard_remote_sql($$
SELECT s, sum(v), min(day) FROM guard_bin.t GROUP BY s ORDER BY s
$$);
SELECT s, sum(v), min(day) FROM guard_bin.t GROUP BY s ORDER BY s;

-- Clean up.
SET client_min_messages = warning;
DROP FUNCTION guard_remote_sql(text);
DROP USER MAPPING FOR CURRENT_USER SERVER guard_bin_svr;
DROP SERVER guard_bin_svr CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER guard_http_svr;
DROP SERVER guard_http_svr CASCADE;
CALL clickhouse_perform('guard_admin', 'DROP DATABASE guard_test');
DROP USER MAPPING FOR CURRENT_USER SERVER guard_admin;
DROP SERVER guard_admin CASCADE;
DROP SCHEMA guard_bin CASCADE;
DROP SCHEMA guard_http CASCADE;
