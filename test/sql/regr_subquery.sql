-- A regr_*() aggregate in a subquery of a query on a foreign table. Its
-- pushdown depends on the version of ClickHouse; the result must not.
CREATE SERVER regr_sub_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'regr_sub_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER regr_sub_loopback;

CREATE SERVER regr_sub_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER regr_sub_admin;

CALL clickhouse_perform('regr_sub_admin', 'DROP DATABASE IF EXISTS regr_sub_test');
CALL clickhouse_perform('regr_sub_admin', 'CREATE DATABASE regr_sub_test');
CALL clickhouse_perform('regr_sub_admin', $$
    CREATE TABLE regr_sub_test.t1 (id Int32, f Float64) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('regr_sub_admin', $$
    CREATE TABLE regr_sub_test.t2 (id Int32, t1_id Int32, n Nullable(Int64)) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('regr_sub_admin', 'INSERT INTO regr_sub_test.t1 VALUES (1,0.5),(2,2.5),(3,-1.5),(4,4.5)');
CALL clickhouse_perform('regr_sub_admin', 'INSERT INTO regr_sub_test.t2 VALUES (1,1,1),(2,1,3),(3,1,5),(4,2,6),(5,2,4),(6,2,2),(7,3,7)');

CREATE SCHEMA regr_sub;
IMPORT FOREIGN SCHEMA "regr_sub_test" FROM SERVER regr_sub_loopback INTO regr_sub;
SET search_path = regr_sub, public;

-- The slope of n over id is 2 for t1_id = 1 and -2 for t1_id = 2; the other
-- rows of t1 have fewer than two rows in t2
SELECT id FROM t1 WHERE f > (SELECT regr_slope(n, id) FROM t2 WHERE t2.t1_id = t1.id) ORDER BY id;
SELECT id FROM t1 WHERE (SELECT regr_count(n, id) FROM t2 WHERE t2.t1_id = t1.id) = 3 ORDER BY id;
SELECT id, (SELECT regr_slope(n, id) > 0 FROM t2 WHERE t2.t1_id = t1.id) AS rising FROM t1 WHERE id <= 2 ORDER BY id;
SELECT regr_slope(n, id) BETWEEN 0.5 AND 0.6 AS slope_ok, regr_count(n, id) FROM t2;

RESET search_path;
CALL clickhouse_perform('regr_sub_admin', 'DROP DATABASE regr_sub_test');
DROP USER MAPPING FOR CURRENT_USER SERVER regr_sub_loopback;
DROP SERVER regr_sub_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER regr_sub_admin;
DROP SERVER regr_sub_admin CASCADE;
DROP SCHEMA regr_sub;
