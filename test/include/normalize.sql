-- Hide helper definitions from test output, restore ECHO after
\set normalize_echo :ECHO
\set ECHO none
-- pg_regress feeds tests on stdin, so \i resolves from repository root

-- EXPLAIN output without differences between Postgres versions
CREATE FUNCTION pg_temp.explain_filter(stmt text) RETURNS TABLE ("QUERY PLAN" text)
LANGUAGE plpgsql AS $$
DECLARE
    line  text;
    lines text[];
    plan  text;
    old   int;
    new   int := 0;
BEGIN
    FOR line IN EXECUTE stmt LOOP
        -- Postgres 19+ explains what Result node replaces
        CONTINUE WHEN line ~ '^\s*Replaces: ';
        -- Estimated row width: "width=36" becomes "width=N"
        lines := lines || regexp_replace(line, '\mwidth=\d+', 'width=N');
    END LOOP;
    plan := array_to_string(lines, E'\n');

    -- Remote aliases "r<N>" and "q<level>_<N>" end in range table index, which
    -- has gaps depending on Postgres version. Renumber N from 1 without gaps:
    -- "r2, r4, q1_7" becomes "r1, r2, q1_3". Ascending order keeps new numbers
    -- from colliding with ones yet to be replaced
    FOR old IN
        SELECT DISTINCT m[1]::int
          FROM regexp_matches(plan, '\m(?:r|q\d+_)(\d+)\M', 'g') m
         ORDER BY 1
    LOOP
        new := new + 1;
        plan := regexp_replace(plan, format('\m(r|q\d+_)%s\M', old), '\1' || new, 'g');
    END LOOP;
    RETURN QUERY SELECT string_to_table(plan, E'\n');
END
$$;

-- Remote SQL of query in plan order, when only pushdown matters
CREATE FUNCTION pg_temp.remote_sql(query text) RETURNS SETOF text
LANGUAGE sql AS $$
    SELECT substring(plan FROM '^\s*Remote SQL: (.*)')
      FROM pg_temp.explain_filter('EXPLAIN (VERBOSE, COSTS OFF) ' || query) AS p(plan)
     WHERE plan ~ '^\s*Remote SQL: '
$$;

-- Error raised by statement, without differences between ClickHouse versions
CREATE FUNCTION pg_temp.error_filter(stmt text) RETURNS TABLE (error text)
LANGUAGE plpgsql AS $$
DECLARE
    msg    text;
    detail text;
    ctx    text;
BEGIN
    EXECUTE stmt;
    RETURN QUERY VALUES ('no error');
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
        msg = MESSAGE_TEXT, detail = PG_EXCEPTION_DETAIL, ctx = PG_EXCEPTION_CONTEXT;
    -- Drop query as reformatted by ClickHouse: "...: In scope SELECT ..."
    msg := regexp_replace(msg, ': In scope .*', '');
    -- ClickHouse 23.3 has "doesn't exist"
    msg := replace(msg, 'doesn''t exist', 'does not exist');
    -- ClickHouse before 26 ends some messages with period
    msg := rtrim(msg, '.');
    -- Drop context of this function: "SQL statement ..." and "PL/pgSQL function ..."
    ctx := regexp_replace(ctx, '(^|\n)(SQL statement|PL/pgSQL function) .*', '');
    RETURN QUERY
        SELECT label || ':  ' || value
          FROM (VALUES (1, 'ERROR', msg), (2, 'DETAIL', detail), (3, 'CONTEXT', ctx)) v(ord, label, value)
         WHERE value <> ''
         ORDER BY ord;
END
$$;
\set ECHO :normalize_echo
