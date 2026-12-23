-- A FULL JOIN with a filtered input runs in ClickHouse with that input as a
-- subquery, and the columns above the join must find their place in the
-- subquery output. No EXPLAIN here: the plan depends on the version of
-- Postgres, the result must not.
CREATE SERVER fjs_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER fjs_admin;

-- ClickHouse before 26.3 rejects the column alias list after a subquery.
SELECT clickhouse_server_version('fjs_admin') AS ch_version \gset
SELECT (split_part(:'ch_version', '.', 1)::int,
        split_part(:'ch_version', '.', 2)::int) < (26, 3) AS no_ch263 \gset
\if :no_ch263
\echo 'SKIP: A FULL JOIN subquery requires ClickHouse 26.3 or higher'
DROP USER MAPPING FOR CURRENT_USER SERVER fjs_admin;
DROP SERVER fjs_admin;
\quit
\endif

CREATE SERVER fjs_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'fjs_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER fjs_loopback;

CALL clickhouse_perform('fjs_admin', 'DROP DATABASE IF EXISTS fjs_test');
CALL clickhouse_perform('fjs_admin', 'CREATE DATABASE fjs_test');
CALL clickhouse_perform('fjs_admin', $$
    CREATE TABLE fjs_test.t1 (id Int32, a Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fjs_admin', $$
    CREATE TABLE fjs_test.t2 (id Int32, t1_id Int32, v Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fjs_admin', 'INSERT INTO fjs_test.t1 VALUES (1,10),(2,20),(3,20),(4,30),(5,30),(6,30)');
CALL clickhouse_perform('fjs_admin', 'INSERT INTO fjs_test.t2 VALUES (1,1,5),(2,1,15),(3,2,25),(4,3,35),(5,7,45),(6,4,55)');

CREATE SCHEMA fjs;
IMPORT FOREIGN SCHEMA "fjs_test" FROM SERVER fjs_loopback INTO fjs;
SET search_path = fjs, public;

-- The left input is filtered
SELECT t1.id, t2.id FROM (SELECT * FROM t1 WHERE a > 10) t1 FULL JOIN t2 ON t1.id = t2.t1_id ORDER BY 1, 2;

-- The right input is filtered
SELECT t1.id, t2.id FROM t1 FULL JOIN (SELECT * FROM t2 WHERE v > 20) t2 ON t1.id = t2.t1_id ORDER BY 1, 2;

-- Both inputs are filtered, and columns of both are used above the join
SELECT t1.id, t1.a, t2.id, t2.v FROM (SELECT * FROM t1 WHERE a > 10) t1
  FULL JOIN (SELECT * FROM t2 WHERE v > 20) t2 ON t1.id = t2.t1_id ORDER BY 1, 3;

-- Without a column of the filtered input in the output
SELECT t2.id FROM (SELECT * FROM t1 WHERE a > 10) t1 FULL JOIN t2 ON t1.id = t2.t1_id ORDER BY 1;

-- A condition above the join
SELECT t1.id, t2.id FROM (SELECT * FROM t1 WHERE a > 10) t1 FULL JOIN t2 ON t1.id = t2.t1_id
 WHERE t1.id IS NULL OR t2.id IS NULL ORDER BY 1, 2;

RESET search_path;
CALL clickhouse_perform('fjs_admin', 'DROP DATABASE fjs_test');
DROP USER MAPPING FOR CURRENT_USER SERVER fjs_loopback;
DROP SERVER fjs_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER fjs_admin;
DROP SERVER fjs_admin CASCADE;
DROP SCHEMA fjs;
