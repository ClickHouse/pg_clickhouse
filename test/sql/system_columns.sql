-- A scan stores each row in its slot as a virtual tuple, which has no system
-- columns, and forms a heap tuple only for a query that reads them. Check
-- both kinds of scan with both drivers.
CREATE SERVER system_columns_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER system_columns_admin;

CALL clickhouse_perform('system_columns_admin', 'DROP DATABASE IF EXISTS system_columns_test');
CALL clickhouse_perform('system_columns_admin', 'CREATE DATABASE system_columns_test');
CALL clickhouse_perform('system_columns_admin', 'CREATE TABLE system_columns_test.t
	(a Int32, b Nullable(String), c Float64, d Array(Int32)) ENGINE = MergeTree ORDER BY a;
');
CALL clickhouse_perform('system_columns_admin', $$INSERT INTO system_columns_test.t VALUES
	(1, 'one', 1.5, [1]), (2, NULL, 2.5, []), (3, 'three', 3.5, [3, 33, 333])
$$);

CREATE SERVER system_columns_bin FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'system_columns_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER system_columns_bin;
CREATE SERVER system_columns_http FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'system_columns_test', driver 'http');
CREATE USER MAPPING FOR CURRENT_USER SERVER system_columns_http;

CREATE FOREIGN TABLE t_bin (a int NOT NULL, b text, c float8 NOT NULL, d int[] NOT NULL)
	SERVER system_columns_bin OPTIONS (table_name 't');
CREATE FOREIGN TABLE t_http (a int NOT NULL, b text, c float8 NOT NULL, d int[] NOT NULL)
	SERVER system_columns_http OPTIONS (table_name 't');

-- No system columns: all columns, some of the columns, the whole row.
SELECT * FROM t_bin ORDER BY a;
SELECT * FROM t_http ORDER BY a;
SELECT d, b FROM t_bin ORDER BY a;
SELECT d, b FROM t_http ORDER BY a;
SELECT t_bin FROM t_bin ORDER BY a;
SELECT t_http FROM t_http ORDER BY a;

-- A filter and a join that run in Postgres read the rows from the slot.
SELECT a, b FROM t_bin WHERE b || random()::text IS NULL ORDER BY a;
SELECT a, b FROM t_http WHERE b || random()::text IS NULL ORDER BY a;
SELECT x.a, x.b, y.d FROM t_bin x JOIN t_http y ON x.a = y.a ORDER BY x.a;

-- tableoid is filled in by the executor.
SELECT tableoid::regclass, a FROM t_bin ORDER BY a;
SELECT tableoid::regclass, a FROM t_http ORDER BY a;

-- The other system columns are zero, as there is nothing to return for them.
SELECT xmin, xmax, cmin, cmax, tableoid::regclass, a, b, d FROM t_bin ORDER BY a;
SELECT xmin, xmax, cmin, cmax, tableoid::regclass, a, b, d FROM t_http ORDER BY a;
SELECT xmin, d FROM t_bin ORDER BY a;
SELECT xmin, d FROM t_http ORDER BY a;
SELECT xmin, t_bin FROM t_bin WHERE b IS NULL;
SELECT xmin, t_http FROM t_http WHERE b IS NULL;

-- Except for ctid, which is not supported.
SELECT ctid, a FROM t_bin;
SELECT ctid, a FROM t_http;

-- A row lock on a partitioned table or an inheritance parent asks every child
-- for ctid, even when the query does not name it.
CREATE TABLE parted (a int, b text) PARTITION BY RANGE (a);
CREATE FOREIGN TABLE parted_ch PARTITION OF parted FOR VALUES FROM (1) TO (10)
	SERVER system_columns_bin OPTIONS (table_name 't');
CREATE TABLE parted_local PARTITION OF parted FOR VALUES FROM (10) TO (20);
INSERT INTO parted_local VALUES (10, 'ten');
CREATE TABLE parent (a int, b text);
CREATE FOREIGN TABLE child () INHERITS (parent)
	SERVER system_columns_http OPTIONS (table_name 't');
INSERT INTO parent VALUES (10, 'ten');
CREATE TABLE picks (a int, b text);
INSERT INTO picks VALUES (1, NULL), (10, NULL);

SELECT a, b FROM parted ORDER BY a FOR UPDATE;
SELECT a, b FROM parted WHERE a = 10 FOR UPDATE;
SELECT * FROM parent ORDER BY a FOR SHARE;
SELECT p.a, p.b FROM parted p JOIN picks USING (a) ORDER BY p.a FOR UPDATE;
UPDATE picks SET b = p.b FROM parted p WHERE picks.a = p.a;
SELECT * FROM picks ORDER BY a;

DROP TABLE parted, parent, picks CASCADE;

-- Cleanup
CALL clickhouse_perform('system_columns_admin', 'DROP DATABASE system_columns_test');
DROP USER MAPPING FOR CURRENT_USER SERVER system_columns_bin;
DROP SERVER system_columns_bin CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER system_columns_http;
DROP SERVER system_columns_http CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER system_columns_admin;
DROP SERVER system_columns_admin CASCADE;
