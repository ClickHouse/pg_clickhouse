-- A pushed-down LIMIT must have a non-negative cost and the row count of the
-- limit. With a negative cost the planner prefers to re-run the remote query
-- for every outer row of a nested loop.
CREATE SERVER limit_cost_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'limit_cost_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER limit_cost_loopback;

CREATE SERVER limit_cost_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER limit_cost_admin;

CALL clickhouse_perform('limit_cost_admin', 'DROP DATABASE IF EXISTS limit_cost_test');
CALL clickhouse_perform('limit_cost_admin', 'CREATE DATABASE limit_cost_test');
CALL clickhouse_perform('limit_cost_admin', 'CREATE TABLE limit_cost_test.t
	(k Int32, d Int32, v Int32) ENGINE = MergeTree ORDER BY k;
');
CALL clickhouse_perform('limit_cost_admin', 'INSERT INTO limit_cost_test.t
	SELECT number % 100 + intDiv(number, 1900) * 100, number % 7, number FROM numbers(2000);
');

CREATE FOREIGN TABLE t (k int NOT NULL, d int NOT NULL, v int NOT NULL) SERVER limit_cost_loopback;

-- Plans differ between Postgres versions; look at the numbers instead.
CREATE FUNCTION explain_plan(query text, run bool) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    plan json;
BEGIN
    EXECUTE format('EXPLAIN (FORMAT JSON%s) %s',
        CASE WHEN run THEN ', ANALYZE, TIMING OFF, SUMMARY OFF' ELSE '' END,
        query) INTO plan;
    RETURN plan::jsonb -> 0 -> 'Plan';
END;
$$;

-- The LIMIT is pushed down with a sane estimate, with and without a sort,
-- an aggregate, and an OFFSET.
SELECT query,
       plan ->> 'Node Type' AS node,
       (plan ->> 'Plan Rows')::int AS rows,
       (plan ->> 'Startup Cost')::float8 >= 0 AS startup_ok,
       (plan ->> 'Total Cost')::float8 >= (plan ->> 'Startup Cost')::float8 AS total_ok
FROM (VALUES
    ('SELECT k, v FROM t LIMIT 10'),
    ('SELECT k, v FROM t ORDER BY v DESC LIMIT 10'),
    ('SELECT k, v FROM t ORDER BY v LIMIT 10 OFFSET 20'),
    ('SELECT k, count(*) FROM t GROUP BY k ORDER BY count(*) DESC, k LIMIT 10'),
    ('SELECT a.k, b.v FROM t a JOIN t b ON a.v = b.v LIMIT 10')
) AS q(query), explain_plan(query, false) AS plan;

-- The subquery with the LIMIT runs once, not once per row of the outer scan.
SELECT DISTINCT (loops #>> '{}')::int AS foreign_scan_loops
FROM jsonb_path_query(
    explain_plan($$
        SELECT d, count(*) FROM t
        WHERE k IN (SELECT k FROM t GROUP BY k ORDER BY count(*) DESC, k LIMIT 3)
        GROUP BY d
    $$, true),
    '$.** ? (@."Node Type" == "Foreign Scan")."Actual Loops"'
) AS loops;

SELECT d, count(*) FROM t
WHERE k IN (SELECT k FROM t GROUP BY k ORDER BY count(*) DESC, k LIMIT 3)
GROUP BY d
ORDER BY d;

-- Cleanup
DROP FUNCTION explain_plan(text, bool);
CALL clickhouse_perform('limit_cost_admin', 'DROP DATABASE limit_cost_test');
DROP USER MAPPING FOR CURRENT_USER SERVER limit_cost_loopback;
DROP SERVER limit_cost_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER limit_cost_admin;
DROP SERVER limit_cost_admin CASCADE;
