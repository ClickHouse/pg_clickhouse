-- Check that the binary driver reconnects after an idle timeout
CREATE SERVER idle_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER idle_admin;

CALL clickhouse_perform('idle_admin', 'DROP DATABASE IF EXISTS idle_test');
CALL clickhouse_perform('idle_admin', 'CREATE DATABASE idle_test');
CALL clickhouse_perform('idle_admin', 'CREATE TABLE idle_test.nums (id Int64)
    ENGINE = MergeTree ORDER BY id');
CALL clickhouse_perform('idle_admin', 'INSERT INTO idle_test.nums
    SELECT number FROM numbers(10)');

CREATE SERVER idle_binary FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS(dbname 'idle_test', driver 'binary',
    settings 'idle_connection_timeout 1');
CREATE USER MAPPING FOR CURRENT_USER SERVER idle_binary;
CREATE FOREIGN TABLE idle_nums (id bigint)
    SERVER idle_binary OPTIONS (table_name 'nums');

SELECT count(*) FROM idle_nums;

SELECT pg_sleep(3);
SELECT count(*) FROM idle_nums;

SELECT pg_sleep(3);
INSERT INTO idle_nums VALUES (10);

SELECT pg_sleep(3);
SELECT * FROM clickhouse_query('idle_binary', 'SELECT count() FROM nums')
    AS (n bigint);

-- Cleanup
DROP FOREIGN TABLE idle_nums;
DROP USER MAPPING FOR CURRENT_USER SERVER idle_binary;
DROP SERVER idle_binary;
CALL clickhouse_perform('idle_admin', 'DROP DATABASE idle_test');
DROP USER MAPPING FOR CURRENT_USER SERVER idle_admin;
DROP SERVER idle_admin;
