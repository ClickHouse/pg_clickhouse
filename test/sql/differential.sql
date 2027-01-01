-- Differential test: every query below runs twice, on ClickHouse through
-- foreign tables and on local copies of the same rows, and the two results are
-- compared. The foreign tables must behave like Postgres tables, so the status
-- of a query should be "same".
--
-- "DIFFERENT" means that the rows differ, "ERROR" that the query fails on the
-- foreign tables only. The queries that have such a status today name the
-- issue that describes the difference. When you fix one, its status becomes
-- "same": update the expected output and remove the issue from the list. A
-- query that changes from "same" to anything else is a regression.
--
-- To add a case, add a line to differential.queries: a name, the issue if it
-- is a known difference, the query, and the settings to run it with, if any.
--
-- The setup of the tables and of the comparison is not echoed.
\unset ECHO
SET datestyle = 'ISO';
SET timezone = 'UTC';

CREATE SERVER differential_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER differential_admin;

-- The statuses below are those of a recent ClickHouse: older versions run some
-- of the functions in Postgres, where they are right.
SELECT clickhouse_server_version('differential_admin') AS ch_version \gset
SELECT (split_part(:'ch_version', '.', 1)::int,
        split_part(:'ch_version', '.', 2)::int) < (26, 9) AS no_ch269 \gset
\if :no_ch269
\echo 'SKIP: The differential test requires ClickHouse 26.9 or higher'
DROP USER MAPPING FOR CURRENT_USER SERVER differential_admin;
DROP SERVER differential_admin;
\quit
\endif

CREATE SERVER differential_loopback FOREIGN DATA WRAPPER clickhouse_fdw
    OPTIONS(dbname 'differential_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER differential_loopback;

CALL clickhouse_perform('differential_admin', 'DROP DATABASE IF EXISTS differential_test');
CALL clickhouse_perform('differential_admin', 'CREATE DATABASE differential_test');
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.nums (
        id Int32, i Nullable(Int32), b Nullable(Int64), f Nullable(Float64),
        n Nullable(Decimal(10,2)), g Nullable(Int32)
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.nums VALUES
        (1, 10, 100, 0.5, 0.50, 1), (2, 20, 200, 1.5, 1.50, 1), (3, NULL, 300, 2.5, 2.50, 2),
        (4, 40, NULL, 2.7, 2.70, 2), (5, -50, 500, -1.5, -1.50, NULL), (6, NULL, NULL, NULL, NULL, NULL),
        (7, 10, 9223372036854775807, -2.7, 7.50, 3), (8, 0, 9223372036854775807, 1e300, 10.00, 3)
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.strs (id Int32, t Nullable(String), pat Nullable(String))
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.strs VALUES
        (1, 'abc', 'a%'), (2, 'abcdef', 'h\\ello'), (3, 'héllo wörld', '%wörld'), (4, '', ''),
        (5, NULL, NULL), (6, 'line1\nline2', 'line1_line2'), (7, 'hello', 'h\\ello'), (8, 'a b', 'a b')
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.times (
        id Int32, ts Nullable(DateTime64(6, 'UTC')), d Nullable(Date32), ts2 Nullable(DateTime64(6, 'UTC'))
    ) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.times VALUES
        (1, '2024-01-15 10:30:45.75', '2024-01-15', '2024-01-15 10:30:46.05'),
        (2, '2024-03-09 17:00:00', '2024-03-10', '2024-03-11 19:00:00'),
        (3, '2024-01-15 00:00:00', '2024-01-15', '2024-01-15 05:00:00'),
        (4, NULL, NULL, NULL),
        (5, '2024-06-01 12:00:00', '1999-12-31', '2024-06-01 12:00:02')
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.old_times (id Int32, ts DateTime64(6, 'UTC'), d Date32)
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.old_times VALUES
        (1, '2024-01-15 10:30:45.75', '2024-01-15'), (2, '1965-07-20 12:34:56.5', '1965-07-20'),
        (3, '2150-03-04 05:06:07', '2150-03-04')
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.arrs (id Int32, arr Array(Int32), tags Array(String))
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.arrs VALUES (1, [10, 20, 30], ['a', 'b']), (2, [0], ['']), (3, [], [])
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.floats (id Int32, f Float64) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.floats VALUES (1, 1.5), (2, 0.1), (3, 2.25), (4, nan), (5, -3)
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.spread (id Int32, val Float64) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.spread VALUES (1, 1000000001), (2, 1000000002), (3, 1000000003), (4, 1000000005)
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.t1 (id Int32, a Int32, s String, d Date, bl Bool)
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.t1 VALUES
        (1, 10, 'one', '2024-01-01', true), (2, 20, 'two', '2024-01-02', false), (3, 20, 'three', '2024-01-03', true),
        (4, 30, 'four', '2024-01-04', true), (5, 30, '', '2024-01-05', false), (6, 30, 'six', '2024-01-06', true)
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.t2 (id Int32, t1_id Int32, v String, n Nullable(Int64))
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.t2 VALUES
        (1, 1, 'x', 1), (2, 1, 'y', NULL), (3, 2, 'z', 3), (4, 3, 'w', 4), (5, 7, 'q', 5), (6, 4, 'x', 6)
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.t3 (id Int32, t2_id Nullable(Int32), w String)
    ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.t3 VALUES (1, 1, 'p'), (2, 1, 'q'), (3, 3, 'r'), (4, NULL, 's'), (5, 9, 't'), (6, 6, 'p')
$$);
CALL clickhouse_perform('differential_admin', $$
    CREATE TABLE differential_test.ids (id Int32, u Nullable(UUID)) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('differential_admin', $$
    INSERT INTO differential_test.ids VALUES
        (1, '00000000-0000-0000-0000-000000000001'), (2, NULL), (3, '00000000-0000-0000-0000-000000000003')
$$);

-- The foreign tables, and local tables with the same rows
CREATE SCHEMA differential_f;
CREATE SCHEMA differential_l;
IMPORT FOREIGN SCHEMA "differential_test" FROM SERVER differential_loopback INTO differential_f;
DO $$
DECLARE
    tbl text;
BEGIN
    FOR tbl IN SELECT relname FROM pg_class
                WHERE relnamespace = 'differential_f'::regnamespace ORDER BY relname
    LOOP
        EXECUTE format('CREATE TABLE differential_l.%I AS SELECT * FROM differential_f.%I', tbl, tbl);
    END LOOP;
END
$$;

CREATE SCHEMA differential;

-- Runs the query in the schema and returns its rows as sorted text, or the
-- word ERROR. Settings are name/value pairs for the query only. The query
-- runs as written, not as a subquery, to get the plan its author would get.
CREATE FUNCTION differential.result(query text, schema text, settings text[]) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    res  text;
    rec  record;
    rows text[] := '{}';
    old  text[] := '{}';
    path text := current_setting('search_path');
BEGIN
    FOR i IN 1 .. coalesce(array_length(settings, 1), 0) BY 2 LOOP
        old := old || current_setting(settings[i]);
        PERFORM set_config(settings[i], settings[i + 1], true);
    END LOOP;
    PERFORM set_config('search_path', schema || ', public', true);
    BEGIN
        FOR rec IN EXECUTE query LOOP
            rows := rows || rec::text;
        END LOOP;
        res := ARRAY(SELECT r FROM unnest(rows) r ORDER BY r)::text;
    EXCEPTION WHEN OTHERS THEN
        res := 'ERROR';
    END;
    PERFORM set_config('search_path', path, true);
    FOR i IN 1 .. coalesce(array_length(settings, 1), 0) BY 2 LOOP
        PERFORM set_config(settings[i], old[(i + 1) / 2], true);
    END LOOP;
    RETURN res;
END
$$;

CREATE FUNCTION differential.status(query text, settings text[]) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    f text := differential.result(query, 'differential_f', settings);
    l text := differential.result(query, 'differential_l', settings);
BEGIN
    RETURN CASE WHEN f = l THEN 'same' WHEN f = 'ERROR' THEN 'ERROR' ELSE 'DIFFERENT' END;
END
$$;

CREATE TABLE differential.queries (
    ord      serial,
    name     text NOT NULL UNIQUE,
    issue    text,
    query    text NOT NULL,
    settings text[]
);

\set ECHO all
INSERT INTO differential.queries (name, issue, query, settings) VALUES
-- Filters
('filter int',            NULL, $q$SELECT id FROM nums WHERE i > 15$q$, NULL),
('filter int null',       NULL, $q$SELECT id FROM nums WHERE i IS NULL OR i <> 10$q$, NULL),
('filter in',             NULL, $q$SELECT id FROM nums WHERE i IN (10, 40, 99)$q$, NULL),
('filter not in',         NULL, $q$SELECT id FROM nums WHERE i NOT IN (10, 40)$q$, NULL),
('filter between',        NULL, $q$SELECT id FROM nums WHERE i BETWEEN 10 AND 20$q$, NULL),
('filter float',          NULL, $q$SELECT id FROM nums WHERE f < 2 AND f > -2$q$, NULL),
('filter numeric',        NULL, $q$SELECT id FROM nums WHERE n >= 2.5$q$, NULL),
('filter or and',         NULL, $q$SELECT id FROM nums WHERE (i = 10 OR g = 2) AND NOT (f > 2.6)$q$, NULL),
('filter is distinct',    NULL, $q$SELECT id FROM nums WHERE i IS DISTINCT FROM 10$q$, NULL),
('filter text',           NULL, $q$SELECT id FROM strs WHERE t = 'abc' OR t > 'h'$q$, NULL),
('filter text null',      NULL, $q$SELECT id FROM strs WHERE t IS NULL OR t = ''$q$, NULL),
('filter like',           NULL, $q$SELECT id FROM strs WHERE t LIKE 'abc%' OR t LIKE '%rld'$q$, NULL),
('filter ilike',          NULL, $q$SELECT id FROM strs WHERE t ILIKE 'ABC%'$q$, NULL),
('filter date',           NULL, $q$SELECT id FROM times WHERE d = '2024-01-15' OR d < '2000-01-01'$q$, NULL),
('filter timestamp',      NULL, $q$SELECT id FROM times WHERE ts >= '2024-03-01 00:00:00+00'$q$, NULL),
('filter bool',           NULL, $q$SELECT id FROM t1 WHERE bl AND a > 10$q$, NULL),
-- Expressions
('arithmetic',            NULL, $q$SELECT id, i + 1, i * 2, -i, abs(i) FROM nums$q$, NULL),
('integer division',      NULL, $q$SELECT id, i / 3, i % 3 FROM nums$q$, NULL),
('coalesce nullif',       NULL, $q$SELECT id, coalesce(i, -1), nullif(i, 10) FROM nums$q$, NULL),
('case',                  NULL, $q$SELECT id, CASE WHEN i > 15 THEN 'big' WHEN i IS NULL THEN 'none' ELSE 'small' END FROM nums$q$, NULL),
('text functions',        NULL, $q$SELECT id, upper(t), lower(t), length(t), t || '!' FROM strs$q$, NULL),
('date parts',            NULL, $q$SELECT id, extract(year FROM d), extract(month FROM d), extract(day FROM d) FROM times$q$, NULL),
('date_trunc',            NULL, $q$SELECT id, date_trunc('day', ts), date_trunc('month', ts) FROM times$q$, NULL),
('date arithmetic',       NULL, $q$SELECT id FROM times WHERE d + 1 > '2024-01-15' AND ts + interval '1 hour' > '2024-01-15 11:00:00+00'$q$, NULL),
('interval times column', NULL, $q$SELECT id, d + id * interval '1 day', ts - id * interval '1 month 2 hours' FROM times GROUP BY 1, 2, 3$q$, NULL),
('interval times filter', NULL, $q$SELECT id FROM times WHERE d + id * interval '1 day' < DATE '2024-02-01'$q$, NULL),
('interval expressions',  NULL, $q$SELECT id, d + interval '3 days' / id, d + (interval '1 day' + id * interval '1 day') FROM times GROUP BY 1, 2, 3$q$, NULL),
('interval case',         NULL, $q$SELECT id, d + CASE WHEN id = 1 THEN interval '1 day' ELSE interval '1 month' END FROM times GROUP BY 1, 2$q$, NULL),
('interval constant',     NULL, $q$SELECT id FROM times WHERE ts2 - ts > interval '0.5 seconds'$q$, NULL),
('interval in months',    NULL, $q$SELECT id FROM times WHERE ts2 - ts < interval '1 month'$q$, NULL),
('array functions',       NULL, $q$SELECT id, cardinality(arr), 10 = ANY(arr), arr @> ARRAY[10] FROM arrs$q$, NULL),
('concat_ws sep',         NULL, $q$SELECT id, concat_ws(pat, t, 'x') FROM strs GROUP BY 1, 2$q$, NULL),
('array_to_string sep',   NULL, $q$SELECT id, array_to_string(tags, id::text) FROM arrs GROUP BY 1, 2$q$, NULL),
('split_part sep',        NULL, $q$SELECT id, split_part(t, pat, 1) FROM strs GROUP BY 1, 2$q$, NULL),
('string_to_array sep',   NULL, $q$SELECT id, string_to_array(t, pat) FROM strs GROUP BY 1, 2$q$, NULL),
('string_to_array null',  NULL, $q$SELECT id, string_to_array(t, NULL) FROM strs GROUP BY 1, 2$q$, NULL),
-- Aggregates
('count',                 NULL, $q$SELECT count(*), count(i), count(DISTINCT g) FROM nums$q$, NULL),
('sum min max',           NULL, $q$SELECT sum(i), sum(n), min(f), max(n) FROM nums WHERE id <= 7$q$, NULL),
('aggregates of nothing', NULL, $q$SELECT count(*), sum(i), avg(f), min(n), max(i) FROM nums WHERE id < 0$q$, NULL),
('group by',              NULL, $q$SELECT g, count(*), sum(i), min(n) FROM nums GROUP BY g$q$, NULL),
('group by having',       NULL, $q$SELECT g, count(*) FROM nums GROUP BY g HAVING count(*) > 1 AND sum(i) IS NOT NULL$q$, NULL),
('group by expression',   NULL, $q$SELECT i % 20 AS k, count(*) FROM nums GROUP BY 1$q$, NULL),
('aggregate filter',      NULL, $q$SELECT count(*) FILTER (WHERE i > 10), sum(i) FILTER (WHERE g = 1) FROM nums$q$, NULL),
('min max text',          NULL, $q$SELECT min(t), max(t) FROM strs$q$, NULL),
('bool aggregates',       NULL, $q$SELECT a, bool_and(bl), bool_or(bl) FROM t1 GROUP BY a$q$, NULL),
('string_agg sep',        NULL, $q$SELECT string_agg(v, s) FROM t1 JOIN t2 ON t1.id = t2.t1_id WHERE t1.id = 2$q$, NULL),
('string_agg null',       NULL, $q$SELECT string_agg(s, NULL) FROM t1$q$, NULL),
-- Joins and subqueries
('inner join',            NULL, $q$SELECT t1.id, t2.id FROM t1 JOIN t2 ON t1.id = t2.t1_id$q$, NULL),
('left join',             NULL, $q$SELECT t1.id, t2.id, t2.n FROM t1 LEFT JOIN t2 ON t1.id = t2.t1_id$q$, NULL),
('left join is null',     NULL, $q$SELECT t1.id FROM t1 LEFT JOIN t2 ON t1.id = t2.t1_id WHERE t2.id IS NULL$q$, NULL),
('join nullable key',     NULL, $q$SELECT t2.id, t3.id FROM t2 JOIN t3 ON t3.t2_id = t2.id$q$, NULL),
('join aggregate',        NULL, $q$SELECT t1.a, count(*), sum(t2.n) FROM t1 JOIN t2 ON t1.id = t2.t1_id GROUP BY t1.a$q$, NULL),
('exists',                NULL, $q$SELECT id FROM t1 WHERE EXISTS (SELECT 1 FROM t2 WHERE t2.t1_id = t1.id)$q$, NULL),
('not exists',            NULL, $q$SELECT id FROM t1 WHERE NOT EXISTS (SELECT 1 FROM t2 WHERE t2.t1_id = t1.id)$q$, NULL),
('in subquery',           NULL, $q$SELECT id FROM t1 WHERE id IN (SELECT t1_id FROM t2 WHERE n > 2)$q$, NULL),
('scalar subquery',       NULL, $q$SELECT id FROM t1 WHERE a > (SELECT avg(a) FROM t1)$q$, NULL),
-- Sorting, limits and window functions
('order by limit',        NULL, $q$SELECT id FROM nums ORDER BY i NULLS FIRST, id LIMIT 3$q$, NULL),
('order by desc offset',  NULL, $q$SELECT id FROM nums ORDER BY f DESC NULLS LAST, id LIMIT 3 OFFSET 2$q$, NULL),
('row_number',            NULL, $q$SELECT id, row_number() OVER (PARTITION BY a ORDER BY id) FROM t1$q$, NULL),
('window sum',            NULL, $q$SELECT id, sum(a) OVER (ORDER BY id), count(*) OVER (PARTITION BY a) FROM t1$q$, NULL),
('window string_agg sep', NULL, $q$SELECT id, string_agg(s, s) OVER (ORDER BY id) FROM t1$q$, NULL),
('window top one',        NULL, $q$SELECT * FROM (SELECT id, a, row_number() OVER (PARTITION BY a ORDER BY id) AS rn FROM t1) s WHERE rn = 1$q$, NULL),

-- Known differences, with their issues
('null parameter',        '#511', $q$SELECT id FROM strs WHERE t = (SELECT max(x) FROM (VALUES (NULL::text)) v(x))$q$, NULL),
('with ties',             NULL, $q$SELECT id, a FROM t1 ORDER BY a DESC FETCH FIRST 1 ROWS WITH TIES$q$, NULL),
('whole row',             '#525', $q$SELECT count(t1) FROM t1$q$, NULL),
('join of a join',        NULL, $q$SELECT t1.id FROM t1 WHERE EXISTS (SELECT 1 FROM t2 JOIN t3 ON t3.t2_id = t2.id WHERE t2.t1_id = t1.id)$q$, NULL),
('left join of a join',   NULL, $q$SELECT t1.id, j.w FROM t1 LEFT JOIN (t2 JOIN t3 ON t3.t2_id = t2.id) AS j(id, t1_id, v, n, id3, t2_id, w) ON j.t1_id = t1.id$q$, NULL),
('right join of a join',  NULL, $q$SELECT t1.id, t3.id FROM t1 JOIN t2 ON t2.t1_id = t1.id RIGHT JOIN t3 ON t3.t2_id = t2.id$q$, NULL),
('full join of a join',   NULL, $q$SELECT t1.id, t3.id FROM t1 FULL JOIN (t2 JOIN t3 ON t3.t2_id = t2.id) ON t2.t1_id = t1.id$q$, NULL),
('join of a filtered join', NULL, $q$SELECT t1.id, t3.id FROM t1 LEFT JOIN (t2 JOIN t3 ON t3.t2_id = t2.id AND t3.w <> 'q') ON t2.t1_id = t1.id WHERE t1.a > 10$q$, NULL),
('distinct window',       NULL, $q$SELECT DISTINCT a, count(*) OVER (PARTITION BY a) FROM t1$q$, NULL),
('window with srf',       NULL, $q$SELECT generate_series(1, 2), count(*) OVER () FROM t1$q$, NULL),
('limit all offset',      NULL, $q$SELECT id FROM t1 ORDER BY id LIMIT ALL OFFSET 4$q$, NULL),
('negative limit',        NULL, $q$SELECT id FROM t1 ORDER BY id LIMIT -1$q$, NULL),
('correlated count',      '#533', $q$SELECT id FROM t1 WHERE (SELECT count(*) FROM t2 WHERE t2.t1_id = t1.id) = 0$q$, NULL),
('sum bigint',            '#534', $q$SELECT sum(b) FROM nums$q$, NULL),
('percentile_disc',       '#535', $q$SELECT percentile_disc(0.4) WITHIN GROUP (ORDER BY n) FROM t2$q$, NULL),
('window exclude',        NULL, $q$SELECT id, sum(a) OVER (ORDER BY id ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING EXCLUDE CURRENT ROW) FROM t1$q$, NULL),
('lag not nullable',      '#537', $q$SELECT id, lag(a) OVER (ORDER BY id), lead(s) OVER (ORDER BY id) FROM t1$q$, NULL),
('stddev of one row',     NULL, $q$SELECT stddev_samp(a), var_samp(a) FROM t1 WHERE id = 1$q$, NULL),
('stddev filter one row', NULL, $q$SELECT stddev(a) FILTER (WHERE id = 1), var_samp(DISTINCT a) FILTER (WHERE id = 1) FROM t1$q$, NULL),
('corr of one row',       NULL, $q$SELECT corr(a, id), covar_samp(a, id) FROM t1 WHERE id = 1$q$, NULL),
('window stddev one row', NULL, $q$SELECT id, stddev_samp(a) OVER (PARTITION BY id) FROM t1$q$, NULL),
('bit_and of nothing',    NULL, $q$SELECT bit_and(a), bit_or(a) FROM t1 WHERE id < 0$q$, NULL),
('string_agg filter',     NULL, $q$SELECT string_agg(s, ',') FILTER (WHERE a > 10) FROM t1$q$, NULL),
('string_agg filter group', NULL, $q$SELECT g, string_agg(DISTINCT s, ',') FILTER (WHERE a > 10) FROM t1 GROUP BY g$q$, NULL),
('subquery order by',     '#540', $q$SELECT id FROM t1 WHERE (SELECT min(t2.id) FROM t2 WHERE t2.t1_id = t1.id) = t1.id ORDER BY id$q$, NULL),
('window variance',       NULL, $q$SELECT id, variance(a) OVER () FROM t1$q$, NULL),
('ntile without order',   '#541', $q$SELECT id, ntile(1) OVER () FROM t1$q$, NULL),
('case on bool',          NULL, $q$SELECT id FROM t1 WHERE (CASE bl WHEN true THEN 1 ELSE 0 END) = 1$q$, NULL),
('case on bool false',    NULL, $q$SELECT id FROM t1 WHERE (CASE bl WHEN false THEN 1 ELSE 0 END) = 1$q$, NULL),
('in timestamptz',        NULL, $q$SELECT id FROM times WHERE ts IN ('2024-01-15 00:00:00+00', '2024-03-09 17:00:00+00')$q$, NULL),
('any timestamptz array', NULL, $q$SELECT id FROM times WHERE ts = ANY (ARRAY['2024-01-15 00:00:00+00']::timestamptz[])$q$, NULL),
('datestyle',             '#544', $q$SELECT id FROM times WHERE d = '2024-01-15'$q$, '{datestyle,"SQL, DMY"}'),
('extra_float_digits',    '#544', $q$SELECT id FROM nums WHERE f < 2.7000000000000006::float8 AND f > 2.6999999999999997::float8$q$, '{extra_float_digits,0}'),
('regex newline',         NULL, $q$SELECT id FROM strs WHERE t ~ 'line1.line2'$q$, NULL),
('regex newline negated', NULL, $q$SELECT id FROM strs WHERE t !~ 'line1.line2'$q$, NULL),
('iregex newline',        NULL, $q$SELECT id FROM strs WHERE t ~* 'LINE1.LINE2'$q$, NULL),
('iregex newline negated', NULL, $q$SELECT id FROM strs WHERE t !~* 'LINE1.LINE2'$q$, NULL),
('similar to newline',    NULL, $q$SELECT id FROM strs WHERE t SIMILAR TO 'line1%'$q$, NULL),
('cast to text of null',  '#546', $q$SELECT id FROM nums WHERE i::text LIKE '1%'$q$, NULL),
('numeric to text',       '#546', $q$SELECT id, n::text FROM nums GROUP BY 1, 2$q$, NULL),
('float to int',          '#547', $q$SELECT id, f::int FROM nums WHERE id <= 7 GROUP BY 1, 2$q$, NULL),
('timestamp difference',  '#548', $q$SELECT id, ts2 - ts FROM times GROUP BY 1, 2$q$, NULL),
('extract isodow',        '#549', $q$SELECT id FROM times WHERE extract(isodow FROM d) = 1$q$, NULL),
('extract second',        '#550', $q$SELECT id FROM times WHERE extract(second FROM ts) > 45.5$q$, NULL),
('extract epoch range',   '#550', $q$SELECT id FROM old_times WHERE extract(epoch FROM ts) < 0$q$, NULL),
('date_trunc range',      '#551', $q$SELECT id, date_trunc('day', ts) FROM old_times GROUP BY 1, 2$q$, NULL),
('array subscript',       '#552', $q$SELECT id FROM arrs WHERE arr[2] IS NULL$q$, NULL),
('greatest date',         NULL, $q$SELECT id FROM times WHERE greatest(d, DATE '2000-01-01') = '2000-01-01'$q$, NULL),
('distinct from date',    NULL, $q$SELECT id FROM times WHERE d IS DISTINCT FROM DATE '2024-01-15'$q$, NULL),
('group by coalesce date', NULL, $q$SELECT coalesce(d, DATE '2000-01-01'), count(*) FROM times GROUP BY 1$q$, NULL),
('max of case date',      NULL, $q$SELECT max(CASE WHEN id = 1 THEN d ELSE DATE '2000-01-01' END) FROM times$q$, NULL),
('date after timestamp',  NULL, $q$SELECT id FROM times WHERE d >= TIMESTAMP '2024-01-15 00:00:00'$q$, NULL),
('date before infinity',  NULL, $q$SELECT id FROM times WHERE d < 'infinity'$q$, NULL),
('date plus time',        NULL, $q$SELECT id FROM times WHERE d + TIME '03:00' > '2024-01-15'$q$, NULL),
('greatest timestamp',    NULL, $q$SELECT id FROM times WHERE greatest(ts, TIMESTAMP '2024-03-01') = '2024-03-01'$q$, NULL),
('distinct from timestamp', NULL, $q$SELECT id FROM times WHERE ts IS DISTINCT FROM TIMESTAMP '2024-01-15 00:00:00'$q$, NULL),
('group by coalesce timestamp', NULL, $q$SELECT coalesce(ts, TIMESTAMP '2000-01-01'), count(*) FROM times GROUP BY 1$q$, NULL),
('distinct from uuid',    NULL, $q$SELECT id FROM ids WHERE u IS DISTINCT FROM '00000000-0000-0000-0000-000000000001'$q$, NULL),
('greatest uuid',         NULL, $q$SELECT id FROM ids WHERE greatest(u, '00000000-0000-0000-0000-000000000002') = '00000000-0000-0000-0000-000000000003'$q$, NULL),
('numeric modulo',        '#554', $q$SELECT id, n % 2 FROM nums GROUP BY 1, 2$q$, NULL),
('varchar cast',          '#555', $q$SELECT id, t::varchar(3) FROM strs GROUP BY 1, 2$q$, NULL),
('session time zone',     '#556', $q$SELECT id FROM times WHERE ts >= d$q$, '{timezone,America/New_York}'),
('float to numeric',      '#557', $q$SELECT id, f::numeric FROM nums WHERE id <= 7 GROUP BY 1, 2$q$, NULL),
('like backslash',        NULL, $q$SELECT id FROM strs WHERE t LIKE 'h\ello'$q$, NULL),
('not ilike backslash',   NULL, $q$SELECT id FROM strs WHERE t NOT ILIKE 'H\ELLO'$q$, NULL),
('like column pattern',   NULL, $q$SELECT id FROM strs WHERE t LIKE pat$q$, NULL),
('like trailing escape',  NULL, $q$SELECT id FROM strs WHERE t LIKE 'zzz\'$q$, NULL),
('string_to_array',       '#559', $q$SELECT id, string_to_array(t, ' ') FROM strs GROUP BY 1, 2$q$, NULL),
('array_fill',            NULL, $q$SELECT id FROM arrs WHERE array_fill(id, ARRAY[2]) = ARRAY[1, 1]$q$, NULL),
('nan comparison',        '#561', $q$SELECT id FROM floats WHERE f > 2$q$, NULL),
('var_pop',               '#562', $q$SELECT var_pop(val) FROM spread$q$, NULL),
('avg',                   '#568', $q$SELECT avg(i), avg(n) FROM nums WHERE id <= 7$q$, NULL);

CREATE TABLE differential.statuses AS
SELECT ord, name, issue, differential.status(query, settings) AS status
  FROM differential.queries;

SELECT name, coalesce(issue, '') AS issue, status FROM differential.statuses ORDER BY ord;

-- A known difference that is the same now, or a difference without an issue
SELECT name, issue, status FROM differential.statuses
 WHERE (status = 'same') <> (issue IS NULL) ORDER BY ord;

CALL clickhouse_perform('differential_admin', 'DROP DATABASE differential_test');
DROP USER MAPPING FOR CURRENT_USER SERVER differential_loopback;
DROP SERVER differential_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER differential_admin;
DROP SERVER differential_admin CASCADE;
DROP SCHEMA differential_f;
DROP SCHEMA differential_l CASCADE;
DROP SCHEMA differential CASCADE;
