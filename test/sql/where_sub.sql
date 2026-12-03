CREATE SERVER where_sub_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'where_sub_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER where_sub_loopback;

CREATE SERVER where_sub_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER where_sub_admin;

CALL clickhouse_perform('where_sub_admin', 'DROP DATABASE IF EXISTS where_sub_test');
CALL clickhouse_perform('where_sub_admin', 'CREATE DATABASE where_sub_test');
CALL clickhouse_perform('where_sub_admin', $$
    CREATE TABLE where_sub_test.orders  (
        id     Int32,
        date   Date,
        class  String
    ) ENGINE = MergeTree ORDER BY (id);
$$);

CALL clickhouse_perform('where_sub_admin', $$
    CREATE TABLE where_sub_test.lines (
        order_id    Int32,
        num         Int32,
        created_at  Date,
        updated_at  Date
    ) ENGINE = MergeTree ORDER BY (order_id, num);
$$);

CREATE SCHEMA where_sub;
IMPORT FOREIGN SCHEMA "where_sub_test" FROM SERVER where_sub_loopback INTO where_sub;

-- \d where_sub.orders
-- \d where_sub.lines

EXPLAIN (VERBOSE, COSTS OFF)
SELECT class, COUNT(*) AS order_count
  FROM where_sub.orders
 WHERE date >= date '2025-07-01'
   AND date < date(date '2025-07-01' + interval '3month')
   AND EXISTS (
       SELECT * FROM where_sub.lines
        WHERE order_id = id AND created_at < updated_at
   )
 GROUP BY class
 ORDER BY class;

-- Only one of order 1's two lines satisfies num <> id.
CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.orders VALUES
        (1, '2025-07-05', 'a'), (2, '2025-07-06', 'b')
$$);
CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.lines VALUES
        (1, 1, '2025-07-01', '2025-07-02'),
        (1, 9, '2025-07-01', '2025-07-02'),
        (2, 2, '2025-07-01', '2025-07-02')
$$);

-- Postgres runs these joins locally with ClickHouse versions before 26.3.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM where_sub.orders
 WHERE EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND num <> id)
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND num <> id)
 ORDER BY id;

EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM where_sub.orders
 WHERE NOT EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND num <> id)
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE NOT EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND num <> id)
 ORDER BY id;

-- A correlated condition that ClickHouse cannot run must not be left as a local
-- filter above a pushed-down semi-join: ClickHouse returns one matching line per
-- order, not necessarily one that satisfies the condition. Order 3 has its
-- failing line first and order 4 has it last, so testing only the first or only
-- the last line returns the wrong ids. Postgres runs these joins locally on
-- every ClickHouse version.
CREATE FUNCTION where_sub.ne(a int, b int) RETURNS bool
    LANGUAGE plpgsql IMMUTABLE AS $$ BEGIN RETURN a <> b; END $$;

CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.orders VALUES
        (3, '2025-07-07', 'c'), (4, '2025-07-08', 'd')
$$);
CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.lines VALUES
        (3, 3, '2025-07-01', '2025-07-02'),
        (3, 8, '2025-07-01', '2025-07-02'),
        (4, 1, '2025-07-01', '2025-07-02'),
        (4, 4, '2025-07-01', '2025-07-02')
$$);

SELECT id FROM where_sub.orders
 WHERE EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND where_sub.ne(num, id))
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE NOT EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND where_sub.ne(num, id))
 ORDER BY id;

CALL clickhouse_perform('where_sub_admin', 'DROP DATABASE where_sub_test');
DROP USER MAPPING FOR CURRENT_USER SERVER where_sub_loopback;
DROP SERVER where_sub_loopback CASCADE;
