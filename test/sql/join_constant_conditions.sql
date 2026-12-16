-- Conditions without columns of the joined tables must be applied to a join
-- that runs in ClickHouse. No EXPLAIN here: the plan depends on the version
-- of Postgres, the result must not.
CREATE SERVER jcc_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'jcc_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER jcc_loopback;

CREATE SERVER jcc_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER jcc_admin;

CALL clickhouse_perform('jcc_admin', 'DROP DATABASE IF EXISTS jcc_test');
CALL clickhouse_perform('jcc_admin', 'CREATE DATABASE jcc_test');
CALL clickhouse_perform('jcc_admin', $$
    CREATE TABLE jcc_test.t1 (id Int32, a Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('jcc_admin', $$
    CREATE TABLE jcc_test.t2 (id Int32, t1_id Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('jcc_admin', $$
    CREATE TABLE jcc_test.t3 (id Int32, t2_id Int32) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('jcc_admin', 'INSERT INTO jcc_test.t1 VALUES (1,10),(2,20),(3,20),(4,30)');
CALL clickhouse_perform('jcc_admin', 'INSERT INTO jcc_test.t2 VALUES (1,1),(2,1),(3,2),(4,3),(6,4)');
CALL clickhouse_perform('jcc_admin', 'INSERT INTO jcc_test.t3 VALUES (1,1),(2,3),(3,6)');

CREATE SCHEMA jcc;
IMPORT FOREIGN SCHEMA "jcc_test" FROM SERVER jcc_loopback INTO jcc;
SET search_path = jcc, public;

-- A condition that is false: no rows
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_user = 'nobody' ORDER BY 1, 2;
SELECT t1.id, t2.id FROM t1 LEFT JOIN t2 ON t1.id = t2.t1_id WHERE now() < '2000-01-01' ORDER BY 1, 2;
SELECT t1.id, t2.id FROM t1 FULL JOIN t2 ON t1.id = t2.t1_id WHERE pg_backend_pid() < 0 ORDER BY 1, 2;
SELECT t1.id, t3.id FROM t1 JOIN t2 ON t1.id = t2.t1_id JOIN t3 ON t3.t2_id = t2.id
 WHERE current_setting('jcc.flag', true) = 'on' ORDER BY 1, 2;
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_user = 'nobody' ORDER BY 1, 2 LIMIT 3;
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_user = 'nobody' LIMIT 3;
SELECT count(*) FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_setting('jcc.flag', true) = 'on';
SELECT t1.a, count(*) FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_user = 'nobody' GROUP BY t1.a ORDER BY 1;

-- The same conditions when they are true
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_user = current_user ORDER BY 1, 2;
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE now() > '2000-01-01' ORDER BY 1, 2 LIMIT 3;
SELECT set_config('jcc.flag', 'on', false);
SELECT count(*) FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE current_setting('jcc.flag', true) = 'on';

-- A parameter of a cached plan
PREPARE jcc_join(bool) AS
SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE $1 ORDER BY 1, 2;
PREPARE jcc_count(bool) AS
SELECT count(*) FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE $1;
SET plan_cache_mode = force_generic_plan;
EXECUTE jcc_join(false);
EXECUTE jcc_join(true);
EXECUTE jcc_count(false);
EXECUTE jcc_count(true);
RESET plan_cache_mode;
DEALLOCATE jcc_join;
DEALLOCATE jcc_count;

RESET search_path;
CALL clickhouse_perform('jcc_admin', 'DROP DATABASE jcc_test');
DROP USER MAPPING FOR CURRENT_USER SERVER jcc_loopback;
DROP SERVER jcc_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER jcc_admin;
DROP SERVER jcc_admin CASCADE;
DROP SCHEMA jcc;
