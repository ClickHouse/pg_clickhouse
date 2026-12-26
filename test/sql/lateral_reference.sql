-- A foreign table with a lateral reference: an expression of an outer table
-- that has to be computed at the scan of the foreign table. The scan needs
-- the outer row as a parameter.
CREATE SERVER lateral_reference_loopback FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(dbname 'lateral_reference_test', driver 'binary');
CREATE USER MAPPING FOR CURRENT_USER SERVER lateral_reference_loopback;

CREATE SERVER lateral_reference_admin FOREIGN DATA WRAPPER clickhouse_fdw;
CREATE USER MAPPING FOR CURRENT_USER SERVER lateral_reference_admin;

CALL clickhouse_perform('lateral_reference_admin', 'DROP DATABASE IF EXISTS lateral_reference_test');
CALL clickhouse_perform('lateral_reference_admin', 'CREATE DATABASE lateral_reference_test');
CALL clickhouse_perform('lateral_reference_admin', $$
    CREATE TABLE lateral_reference_test.f (id Int32, a Int32, s String) ENGINE = MergeTree ORDER BY id
$$);
CALL clickhouse_perform('lateral_reference_admin', $$
    INSERT INTO lateral_reference_test.f VALUES (1, 10, 'one'), (2, 20, 'two'), (3, 30, 'three')
$$);

CREATE SCHEMA lateral_reference;
IMPORT FOREIGN SCHEMA "lateral_reference_test" FROM SERVER lateral_reference_loopback INTO lateral_reference;
SET search_path = lateral_reference, public;
CREATE TABLE l (id int, name text);
INSERT INTO l VALUES (100, 'outer a'), (200, 'outer b');
CREATE TABLE a (id int);
INSERT INTO a VALUES (1), (2), (4);

-- The subquery over the foreign table is on the nullable side of a join, so
-- l.id and l.name are computed at its scan.
EXPLAIN (VERBOSE, COSTS OFF)
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.fid, sub.lid, sub.lname
         FROM a LEFT JOIN (SELECT f.id AS fid, l.id AS lid, l.name AS lname FROM f) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.fid, sub.lid, sub.lname
         FROM a LEFT JOIN (SELECT f.id AS fid, l.id AS lid, l.name AS lname FROM f) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;

-- An expression of both tables
EXPLAIN (VERBOSE, COSTS OFF)
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.total
         FROM a LEFT JOIN (SELECT f.id AS fid, f.a + coalesce(l.id, 0) AS total FROM f) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.total
         FROM a LEFT JOIN (SELECT f.id AS fid, f.a + coalesce(l.id, 0) AS total FROM f) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;

-- A join of two foreign tables with a lateral reference
EXPLAIN (VERBOSE, COSTS OFF)
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.fs, sub.ga, sub.lid
         FROM a LEFT JOIN (SELECT f.id AS fid, f.s AS fs, g.a AS ga, l.id AS lid
                             FROM f JOIN f g ON f.id = g.id) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;
SELECT l.id, s.*
  FROM l, LATERAL (
       SELECT a.id AS aid, sub.fs, sub.ga, sub.lid
         FROM a LEFT JOIN (SELECT f.id AS fid, f.s AS fs, g.a AS ga, l.id AS lid
                             FROM f JOIN f g ON f.id = g.id) sub
           ON a.id = sub.fid) s
 ORDER BY 1, 2;

RESET search_path;
DROP TABLE lateral_reference.l, lateral_reference.a;
CALL clickhouse_perform('lateral_reference_admin', 'DROP DATABASE lateral_reference_test');
DROP USER MAPPING FOR CURRENT_USER SERVER lateral_reference_loopback;
DROP SERVER lateral_reference_loopback CASCADE;
DROP USER MAPPING FOR CURRENT_USER SERVER lateral_reference_admin;
DROP SERVER lateral_reference_admin CASCADE;
DROP SCHEMA lateral_reference;
