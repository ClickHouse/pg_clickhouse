-- Clauses that ClickHouse lacks or reads differently run in Postgres:
-- FETCH FIRST ... WITH TIES, a NULL or negative LIMIT or OFFSET, EXCLUDE in a
-- window frame, and a filter on a window function that the planner turns
-- into a run condition.
CREATE SERVER local_clauses_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'local_clauses_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER local_clauses_loopback;

CREATE SERVER local_clauses_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER local_clauses_admin;

CALL clickhouse_perform('local_clauses_admin', 'DROP DATABASE IF EXISTS local_clauses_test');
CALL clickhouse_perform('local_clauses_admin', 'CREATE DATABASE local_clauses_test');
CALL clickhouse_perform('local_clauses_admin', $$
    CREATE TABLE local_clauses_test.t (id Int32, a Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('local_clauses_admin', $$
    INSERT INTO local_clauses_test.t VALUES (1, 10), (2, 20), (3, 20), (4, 30), (5, 30), (6, 30)
$$);

CREATE SCHEMA local_clauses;
IMPORT FOREIGN SCHEMA "local_clauses_test" FROM SERVER local_clauses_loopback INTO local_clauses;
SET search_path = local_clauses, public;

-- WITH TIES
EXPLAIN (VERBOSE, COSTS OFF)
SELECT a FROM t ORDER BY a DESC FETCH FIRST 1 ROWS WITH TIES;
SELECT a FROM t ORDER BY a DESC FETCH FIRST 1 ROWS WITH TIES;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT a FROM t ORDER BY a FETCH FIRST 2 ROWS WITH TIES;
SELECT a FROM t ORDER BY a FETCH FIRST 2 ROWS WITH TIES;

-- NULL and negative LIMIT and OFFSET
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id LIMIT ALL OFFSET 4;
SELECT id FROM t ORDER BY id LIMIT ALL OFFSET 4;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id LIMIT NULL;
SELECT id FROM t ORDER BY id LIMIT NULL;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id LIMIT 2 OFFSET NULL;
SELECT id FROM t ORDER BY id LIMIT 2 OFFSET NULL;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id LIMIT -1;
SELECT id FROM t ORDER BY id LIMIT -1;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id OFFSET -1;
SELECT id FROM t ORDER BY id OFFSET -1;

-- A plain LIMIT and OFFSET still work
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM t ORDER BY id LIMIT 2 OFFSET 1;
SELECT id FROM t ORDER BY id LIMIT 2 OFFSET 1;

-- EXCLUDE
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id, sum(a) OVER (ORDER BY id ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING EXCLUDE CURRENT ROW) FROM t ORDER BY id;
SELECT id, sum(a) OVER (ORDER BY id ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING EXCLUDE CURRENT ROW) FROM t ORDER BY id;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id, count(*) OVER (ORDER BY a RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW EXCLUDE TIES) FROM t ORDER BY id;
SELECT id, count(*) OVER (ORDER BY a RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW EXCLUDE TIES) FROM t ORDER BY id;

-- A filter on a window function
EXPLAIN (VERBOSE, COSTS OFF)
SELECT * FROM (SELECT id, a, row_number() OVER (PARTITION BY a ORDER BY id) rn FROM t) s WHERE rn <= 1 ORDER BY id;
SELECT * FROM (SELECT id, a, row_number() OVER (PARTITION BY a ORDER BY id) rn FROM t) s WHERE rn <= 1 ORDER BY id;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT * FROM (SELECT id, a, rank() OVER (ORDER BY a) rk FROM t) s WHERE rk < 3 ORDER BY id;
SELECT * FROM (SELECT id, a, rank() OVER (ORDER BY a) rk FROM t) s WHERE rk < 3 ORDER BY id;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT * FROM (SELECT id, count(*) OVER (ORDER BY id) c FROM t) s WHERE c <= 2 ORDER BY id;
SELECT * FROM (SELECT id, count(*) OVER (ORDER BY id) c FROM t) s WHERE c <= 2 ORDER BY id;

-- A window without either still works
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id, sum(a) OVER (ORDER BY id ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) FROM t ORDER BY id;
SELECT id, sum(a) OVER (ORDER BY id ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) FROM t ORDER BY id;

RESET search_path;
CALL clickhouse_perform('local_clauses_admin', 'DROP DATABASE local_clauses_test');
DROP USER MAPPING FOR CURRENT_USER SERVER local_clauses_loopback;
DROP SERVER local_clauses_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER local_clauses_admin;
DROP SERVER local_clauses_admin CASCADE;
DROP SCHEMA local_clauses;
