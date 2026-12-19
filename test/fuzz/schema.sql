-- Tables for dev/fuzz.sh: ClickHouse tables of many types as foreign tables
-- in schema fuzz_f, local copies of them in fuzz_l, and role fuzzer, which
-- may only read them.
\set ON_ERROR_STOP on
SET client_min_messages = warning;

CREATE EXTENSION IF NOT EXISTS pg_clickhouse;
CREATE SERVER fuzz_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER fuzz_admin;
CREATE SERVER fuzz_svr FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS (dbname 'fuzz_test', driver 'binary');
CREATE USER MAPPING FOR PUBLIC SERVER fuzz_svr;

CALL clickhouse_perform('fuzz_admin', 'DROP DATABASE IF EXISTS fuzz_test');
CALL clickhouse_perform('fuzz_admin', 'CREATE DATABASE fuzz_test');

CALL clickhouse_perform('fuzz_admin', $$
    CREATE TABLE fuzz_test.nums (
        id Int32, i8 Int8, i16 Int16, i64 Int64, u8 UInt8, u32 UInt32, u64 UInt64,
        f32 Float32, f64 Float64, d Decimal(18, 4), n Nullable(Int32), b Bool
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fuzz_admin', $$
    INSERT INTO fuzz_test.nums VALUES
        (1, 1, 1, 1, 1, 1, 1, 1.5, 1.5, 1.5, 1, true),
        (2, -128, -32768, -9223372036854775808, 0, 0, 0, -0.5, -2.5, -99999999999999.9999, NULL, false),
        (3, 127, 32767, 9223372036854775807, 255, 4294967295, 18446744073709551615, 3.4e38, 1e308, 99999999999999.9999, 2147483647, true),
        (4, 0, 0, 0, 0, 0, 0, nan, nan, 0, -2147483648, false),
        (5, 5, 5, 5, 5, 5, 5, inf, -inf, 0.0001, NULL, true),
        (6, 1, 1, 1, 1, 1, 1, 1.5, 1.5, 1.5, 1, true)
$$);

CALL clickhouse_perform('fuzz_admin', $$
    CREATE TABLE fuzz_test.strs (
        id Int32, s String, ns Nullable(String), fs FixedString(4), lc LowCardinality(String),
        e Enum8('a' = 1, 'b' = 2), u UUID, ip IPv4
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fuzz_admin', $$
    INSERT INTO fuzz_test.strs VALUES
        (1, 'apple', 'x', 'abcd', 'red', 'a', '00000000-0000-0000-0000-000000000001', '10.0.0.1'),
        (2, '', NULL, 'ab', '', 'b', '00000000-0000-0000-0000-000000000000', '0.0.0.0'),
        (3, 'Straße éclair', '', 'wxyz', 'green', 'a', 'ffffffff-ffff-ffff-ffff-ffffffffffff', '255.255.255.255'),
        (4, 'it''s a "test" \\ %_', 'null', '0000', 'red', 'b', '123e4567-e89b-12d3-a456-426614174000', '192.168.1.5'),
        (5, ' 42 ', '42', '   1', 'blue', 'a', '00000000-0000-0000-0000-000000000001', '10.0.0.1')
$$);

CALL clickhouse_perform('fuzz_admin', $$
    CREATE TABLE fuzz_test.times (
        id Int32, d Date, d32 Date32, dt DateTime('UTC'), dt64 DateTime64(6, 'UTC'), ndate Nullable(Date)
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fuzz_admin', $$
    INSERT INTO fuzz_test.times VALUES
        (1, '2024-01-15', '2024-01-15', '2024-01-15 10:30:45', '2024-01-15 10:30:45.5', '2024-01-15'),
        (2, '1970-01-01', '1900-01-01', '1970-01-01 00:00:00', '1900-01-01 00:00:00', NULL),
        (3, '2149-06-06', '2299-12-31', '2106-02-07 06:28:15', '2262-04-11 23:47:16.854775', '2000-02-29'),
        (4, '2024-02-29', '2024-02-29', '2024-02-29 23:59:59', '2024-02-29 23:59:59.999999', '2024-02-29')
$$);

CALL clickhouse_perform('fuzz_admin', $$
    CREATE TABLE fuzz_test.nested (
        id Int32, ai Array(Int32), astr Array(Nullable(String)), af Array(Float64),
        m Map(String, Int32), t Tuple(Int32, String), j JSON
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fuzz_admin', $$
    INSERT INTO fuzz_test.nested VALUES
        (1, [1, 2, 3], ['a', NULL, 'c'], [1.5, nan], {'k1': 1, 'k2': 2}, (7, 'seven'), '{"a": 1, "b": "x", "c": {"d": 5}}'),
        (2, [], [], [], {}, (0, ''), '{}'),
        (3, [-1], [NULL], [inf], {'': 0}, (-1, 'x'), '{"a": "1", "b": [1, 2]}')
$$);

CALL clickhouse_perform('fuzz_admin', $$
    CREATE TABLE fuzz_test.facts (id Int32, k Int32, v Float64, s String)
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('fuzz_admin', $$
    INSERT INTO fuzz_test.facts SELECT number, number % 7, number / 3, toString(number % 5) FROM numbers(200)
$$);

CREATE SCHEMA fuzz_f;
CREATE SCHEMA fuzz_l;
IMPORT FOREIGN SCHEMA "fuzz_test" FROM SERVER fuzz_svr INTO fuzz_f;
DO $$
DECLARE
    tbl text;
BEGIN
    FOR tbl IN SELECT relname FROM pg_class
                WHERE relnamespace = 'fuzz_f'::regnamespace ORDER BY relname
    LOOP
        EXECUTE format('CREATE TABLE fuzz_l.%I AS SELECT * FROM fuzz_f.%I', tbl, tbl);
    END LOOP;
END
$$;

CREATE ROLE fuzzer LOGIN;
GRANT USAGE ON SCHEMA fuzz_f, fuzz_l TO fuzzer;
GRANT SELECT ON ALL TABLES IN SCHEMA fuzz_f, fuzz_l TO fuzzer;
ALTER ROLE fuzzer SET statement_timeout = '3s';
