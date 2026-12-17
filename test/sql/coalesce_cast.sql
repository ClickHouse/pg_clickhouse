-- COALESCE over a cast to text as a GROUP BY key that the query also sorts by.
-- No EXPLAIN: the result is what matters, on every version.
CREATE SERVER coalesce_cast_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'coalesce_cast_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER coalesce_cast_loopback;

CREATE SERVER coalesce_cast_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER coalesce_cast_admin;

CALL clickhouse_perform('coalesce_cast_admin', 'DROP DATABASE IF EXISTS coalesce_cast_test');
CALL clickhouse_perform('coalesce_cast_admin', 'CREATE DATABASE coalesce_cast_test');
CALL clickhouse_perform('coalesce_cast_admin', $$
    CREATE TABLE coalesce_cast_test.t (id Int32, a Nullable(Int32), s Nullable(String), d Nullable(Date))
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('coalesce_cast_admin', $$
    INSERT INTO coalesce_cast_test.t VALUES
        (1, 10, 'x', '2024-01-01'), (2, 10, NULL, '2024-01-02'), (3, NULL, 'y', NULL),
        (4, 40, 'x', '2024-01-01'), (5, NULL, NULL, NULL)
$$);

CREATE SCHEMA coalesce_cast;
IMPORT FOREIGN SCHEMA "coalesce_cast_test" FROM SERVER coalesce_cast_loopback INTO coalesce_cast;
SET search_path = coalesce_cast, public;

SELECT coalesce(a::text, 'none') AS k, count(*) FROM t GROUP BY 1 ORDER BY 1;
SELECT coalesce(d::text, 'none') AS k, count(*) FROM t GROUP BY 1 ORDER BY 1;
SELECT coalesce(s, a::text, 'none') AS k, count(*) FROM t GROUP BY 1 ORDER BY 1;
SELECT coalesce(a::text, 'none') AS k, count(*) FROM t GROUP BY 1 ORDER BY 1 DESC LIMIT 2;
SELECT id, coalesce(a::text, s, 'none') AS k FROM t ORDER BY 2, 1;

RESET search_path;
CALL clickhouse_perform('coalesce_cast_admin', 'DROP DATABASE coalesce_cast_test');
DROP USER MAPPING FOR CURRENT_USER SERVER coalesce_cast_loopback;
DROP SERVER coalesce_cast_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER coalesce_cast_admin;
DROP SERVER coalesce_cast_admin CASCADE;
DROP SCHEMA coalesce_cast;
