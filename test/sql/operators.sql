CREATE SERVER operators_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'operators_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER operators_loopback;
CREATE SERVER operators_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER operators_admin;

CALL clickhouse_perform('operators_admin', 'DROP DATABASE IF EXISTS operators_test');
CALL clickhouse_perform('operators_admin', 'CREATE DATABASE operators_test');
CALL clickhouse_perform('operators_admin', $$
    CREATE TABLE operators_test.nums (
        id  Int32,
        u8  UInt8,
        i16 Int16,
        i32 Int32,
        i64 Int64,
        f64 Float64,
        n   Decimal(10, 2)
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('operators_admin', $$
    INSERT INTO operators_test.nums VALUES
        (1, 200, -3, -7, 9007199254740993, 8, -1.5),
        (2, 5, 16384, 1, -8, 4, 2.5)
$$);

CREATE FOREIGN TABLE nums (
    id  int,
    u8  smallint,
    i16 smallint,
    i32 int,
    i64 bigint,
    f64 float8,
    n   numeric(10, 2)
) SERVER operators_loopback;

-- Cast integer arguments to PostgreSQL types, as ClickHouse keeps UInt8 and Int16.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE u8 & -1::smallint = 200 AND ~u8 = -201 AND u8 # -1::smallint = -201;
SELECT id FROM nums WHERE u8 & -1::smallint = 200 AND ~u8 = -201 AND u8 # -1::smallint = -201;
SELECT id FROM nums WHERE i16 | 3::smallint = -1;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE u8 << 1 = 400;
SELECT id FROM nums WHERE u8 << 1 = 400;
SELECT id FROM nums WHERE i16 << 2 = 0;
SELECT id FROM nums WHERE i64 >> 1 = -4;

-- Push down variable counts and counts beyond integer width.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE i32 << 32 = -7;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE i32 << i32 = 2;

-- Divide integers exactly, rounding toward zero.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE i64 / 1 = 9007199254740993 AND i32 / 2 = -3;
SELECT id FROM nums WHERE i64 / 1 = 9007199254740993 AND i32 / 2 = -3;

-- Map math operators to ClickHouse functions.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM nums WHERE f64 ^ 2 = 64 AND ||/ f64 = 2 AND @ i32 = 7 AND @ n = 1.5;
SELECT id FROM nums WHERE f64 ^ 2 = 64 AND ||/ f64 = 2 AND @ i32 = 7 AND @ n = 1.5;
SELECT id FROM nums WHERE |/ f64 = 2;

-- Map or keep local builtin operators that ClickHouse lacks.
CALL clickhouse_perform('operators_admin', $$
    CREATE TABLE operators_test.op (
        id Int32, s String, c String, n Decimal(10, 2), x Int32, a Array(Int32), ip IPv4
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('operators_admin', $$
    INSERT INTO operators_test.op VALUES
        (1, 'hello', 'a', 2.00, 3, [1, 2], '10.0.0.1'),
        (2, 'world', 'b', 3.00, 4, [], '192.168.1.5')
$$);

CREATE FOREIGN TABLE op (
    id int, s text, c char(2), n numeric(10, 2), x int, a int[], ip inet
) SERVER operators_loopback;

EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM op WHERE s ^@ 'he' AND s ~<~ 'i' AND s ~<=~ 'i' AND s ~>=~ 'a' AND s ~>~ 'a';
SELECT id FROM op WHERE s ^@ 'he' AND s ~<~ 'i' AND s ~<=~ 'i' AND s ~>=~ 'a' AND s ~>~ 'a';
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM op WHERE a || x = ARRAY[1, 2, 3] AND a || ARRAY[9] = ARRAY[1, 2, 9];
SELECT id FROM op WHERE a || x = ARRAY[1, 2, 3] AND a || ARRAY[9] = ARRAY[1, 2, 9];
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM op WHERE n ^ 2 = 4 AND x || a = ARRAY[3, 1, 2] AND c ~<~ 'b';
SELECT id FROM op WHERE n ^ 2 = 4 AND x || a = ARRAY[3, 1, 2] AND c ~<~ 'b';
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM op WHERE ip << '10.0.0.0/8' OR ip && '192.168.0.0/16' OR ip + 1 = '10.0.0.2';
SELECT id FROM op WHERE ip << '10.0.0.0/8' ORDER BY id;
SELECT id FROM op WHERE ip <<= '10.0.0.0/8' OR ip >>= '192.168.1.5' ORDER BY id;
SELECT id FROM op WHERE ip && '192.168.0.0/16' ORDER BY id;
SELECT id FROM op WHERE ip + 1 = '10.0.0.2' ORDER BY id;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id FROM op WHERE ip = '10.0.0.1';
SELECT id FROM op WHERE ip = '10.0.0.1';

CALL clickhouse_perform('operators_admin', 'DROP DATABASE operators_test');
DROP USER MAPPING FOR CURRENT_USER SERVER operators_loopback;
DROP SERVER operators_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER operators_admin;
DROP SERVER operators_admin;
