-- clickhouse_server_version(), clickhouse_query(), and clickhouse_perform()
-- connect to a server named by their first argument, over either driver

-- Hide env-dependent "drop cascades to user mapping" notices
SET client_min_messages = warning;
CREATE SERVER direct_binary FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (driver 'binary');
CREATE USER MAPPING FOR PUBLIC SERVER direct_binary;
CREATE SERVER direct_http FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (driver 'http');
CREATE USER MAPPING FOR PUBLIC SERVER direct_http;

-- Version varies by environment, so check only its major.minor.patch shape
SELECT clickhouse_server_version('direct_binary') ~ '^[1-9][0-9]*\.[0-9]+\.[0-9]+$'
           AS binary_version,
       clickhouse_server_version('direct_http') ~ '^[1-9][0-9]*\.[0-9]+\.[0-9]+$'
           AS http_version;
SELECT * FROM clickhouse_query('direct_binary', 'SELECT 1') AS t(x int);
SELECT * FROM clickhouse_query('direct_http', 'SELECT 2') AS t(x int);
CALL clickhouse_perform('direct_binary', 'SELECT 1');
CALL clickhouse_perform('direct_http', 'SELECT 1');

-- EXECUTE on a function is not enough, each also needs USAGE on server
CREATE ROLE regress_direct;
GRANT EXECUTE ON FUNCTION clickhouse_query(text, text) TO regress_direct;
GRANT EXECUTE ON PROCEDURE clickhouse_perform(text, text) TO regress_direct;
SET ROLE regress_direct;
SELECT has_server_privilege('direct_binary', 'USAGE');
SELECT clickhouse_server_version('direct_binary');
SELECT * FROM clickhouse_query('direct_binary', 'SELECT 1') AS t(x int);
CALL clickhouse_perform('direct_binary', 'SELECT 1');
RESET ROLE;

GRANT USAGE ON FOREIGN SERVER direct_binary TO regress_direct;
SET ROLE regress_direct;
SELECT clickhouse_server_version('direct_binary') ~ '^[1-9][0-9]*\.[0-9]+\.[0-9]+$'
           AS version;
SELECT * FROM clickhouse_query('direct_binary', 'SELECT 1') AS t(x int);
CALL clickhouse_perform('direct_binary', 'SELECT 1');
RESET ROLE;
DROP OWNED BY regress_direct;
DROP ROLE regress_direct;

\set ECHO errors
SELECT clickhouse_server_version('direct_binary') AS ch_version \gset
SELECT (split_part(:'ch_version', '.', 1)::int,
        split_part(:'ch_version', '.', 2)::int) < (24, 3) AS no_ch243 \gset
\set ECHO all
\if :no_ch243
\echo 'SKIP: Permissions insufficient to manage ClickHouse users prior to 24.3'
\else

-- A user's default_format, a setting since ClickHouse 26.8, must not break the
-- http version lookup
CALL clickhouse_perform('direct_http', 'DROP USER IF EXISTS regress_direct_format');
SELECT clickhouse_server_version('direct_binary') AS ch_version \gset
SELECT CASE WHEN (split_part(:'ch_version', '.', 1)::int,
                  split_part(:'ch_version', '.', 2)::int) >= (26, 8)
            THEN $$SETTINGS default_format = 'JSONEachRow'$$
            ELSE '' END AS format_setting \gset
CALL clickhouse_perform('direct_http',
    'CREATE USER regress_direct_format IDENTIFIED WITH no_password ' || :'format_setting');
CREATE SERVER direct_format FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (driver 'http');
CREATE USER MAPPING FOR PUBLIC SERVER direct_format
    OPTIONS (user 'regress_direct_format');
SELECT clickhouse_server_version('direct_format') ~ '^[1-9][0-9]*\.[0-9]+\.[0-9]+$'
           AS version;
DROP SERVER direct_format CASCADE;
CALL clickhouse_perform('direct_http', 'DROP USER regress_direct_format');

-- A failed http version lookup is retried, not cached for the connection
CALL clickhouse_perform('direct_http', 'DROP DATABASE IF EXISTS regress_direct_late');
CREATE SERVER direct_late FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS (driver 'http', dbname 'regress_direct_late');
CREATE USER MAPPING FOR PUBLIC SERVER direct_late;
SELECT clickhouse_server_version('direct_late');
CALL clickhouse_perform('direct_http', 'CREATE DATABASE regress_direct_late');
SELECT clickhouse_server_version('direct_late') ~ '^[1-9][0-9]*\.[0-9]+\.[0-9]+$'
           AS version;
DROP SERVER direct_late CASCADE;
CALL clickhouse_perform('direct_http', 'DROP DATABASE regress_direct_late');

\endif

-- Dropping a server closes its connection at transaction end
CALL clickhouse_perform('direct_binary', 'SELECT 1');
SELECT count(*) AS conns FROM pg_backend_memory_contexts
 WHERE name = 'pg_clickhouse binary connection' \gset
DROP SERVER direct_binary CASCADE;
SELECT count(*) = :conns - 1 AS closed FROM pg_backend_memory_contexts
 WHERE name = 'pg_clickhouse binary connection';
DROP SERVER direct_http CASCADE;
