\i test/include/normalize.sql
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

SELECT * FROM pg_temp.remote_sql($$
SELECT class, COUNT(*) AS order_count
  FROM where_sub.orders
 WHERE date >= date '2025-07-01'
   AND date < date(date '2025-07-01' + interval '3month')
   AND EXISTS (
       SELECT * FROM where_sub.lines
        WHERE order_id = id AND created_at < updated_at
   )
 GROUP BY class
 ORDER BY class$$);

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

-- In ClickHouse sort order, the qualifying line is last for order 1 and first
-- for order 4. Taking only the first or last line per order would miss a match.
CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.orders VALUES
        (3, '2025-07-07', 'c'), (4, '2025-07-08', 'd')
$$);
CALL clickhouse_perform('where_sub_admin', $$
    INSERT INTO where_sub_test.lines VALUES
        (4, 1, '2025-07-01', '2025-07-02'),
        (4, 4, '2025-07-01', '2025-07-02')
$$);

-- Mark where_sub.ne IMMUTABLE so Postgres can plan a semi join. ClickHouse
-- cannot run this function, so Postgres must test it while matching lines.
CREATE FUNCTION where_sub.ne(a int, b int) RETURNS bool LANGUAGE plpgsql IMMUTABLE
    AS $$ BEGIN RETURN a <> b; END $$;

EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM where_sub.orders
 WHERE EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND where_sub.ne(num, id))
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND where_sub.ne(num, id))
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE NOT EXISTS (SELECT * FROM where_sub.lines WHERE order_id = id AND where_sub.ne(num, id))
 ORDER BY id;

DROP FUNCTION where_sub.ne;

-- Expect only order 3, which has no lines. Moving COALESCE into ON would
-- reject every line and make all orders look unmatched.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM where_sub.orders
  LEFT JOIN where_sub.lines ON order_id = id
 WHERE order_id IS NULL AND coalesce(num, 0) = 0
 ORDER BY id;

SELECT id FROM where_sub.orders
  LEFT JOIN where_sub.lines ON order_id = id
 WHERE order_id IS NULL AND coalesce(num, 0) = 0
 ORDER BY id;

-- A join on the right of a semi join cannot be written in ClickHouse, so
-- the inner join is sent as a subquery with named columns.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM where_sub.orders
 WHERE EXISTS (
     SELECT 1 FROM where_sub.lines a JOIN where_sub.lines b
         ON a.order_id = b.order_id AND a.num < b.num
      WHERE a.order_id = id
 )
 ORDER BY id;

SELECT id FROM where_sub.orders
 WHERE EXISTS (
     SELECT 1 FROM where_sub.lines a JOIN where_sub.lines b
         ON a.order_id = b.order_id AND a.num < b.num
      WHERE a.order_id = id
 )
 ORDER BY id;

CALL clickhouse_perform('where_sub_admin', 'DROP DATABASE where_sub_test');
DROP USER MAPPING FOR CURRENT_USER SERVER where_sub_loopback;
DROP SERVER where_sub_loopback CASCADE;
