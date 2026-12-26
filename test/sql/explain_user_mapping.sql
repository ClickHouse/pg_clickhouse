-- A plain EXPLAIN connects to nothing, so it needs no user mapping
CREATE SERVER nomap_svr FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE SCHEMA nomap;
CREATE FOREIGN TABLE nomap.t (id int, val int) SERVER nomap_svr;

EXPLAIN (VERBOSE, COSTS OFF) SELECT * FROM nomap.t WHERE id > 1;
EXPLAIN (VERBOSE, COSTS OFF)
SELECT id, sum(val) FROM nomap.t GROUP BY id ORDER BY id LIMIT 2;
EXPLAIN (VERBOSE, COSTS OFF) DELETE FROM nomap.t WHERE id = 1;

-- Running the query still needs one
SELECT * FROM nomap.t;

DROP SCHEMA nomap CASCADE;
DROP SERVER nomap_svr;
