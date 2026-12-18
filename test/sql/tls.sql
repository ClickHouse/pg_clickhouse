-- Connect over TLS with both drivers. .github/ubuntu/tls.sh gives ClickHouse
-- a self-signed certificate for localhost, clickhouse.test, and ::1, but not
-- for 127.0.0.1. It turns on ports 8443 (HTTPS) and 9440 (native), and adds
-- the certificate to the system trust store. It also defines the
-- pg_clickhouse_tls macro, which tells this test that the server is set up.
CREATE SERVER tls_admin FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(driver 'http');
CREATE USER MAPPING FOR CURRENT_USER SERVER tls_admin;

SELECT n = 0 AS no_tls FROM clickhouse_query('tls_admin', $$
    SELECT toInt32(count()) FROM system.macros WHERE macro = 'pg_clickhouse_tls'
$$) AS t(n int) \gset
\if :no_tls
\echo 'SKIP: ClickHouse is not set up for the TLS tests'
DROP USER MAPPING FOR CURRENT_USER SERVER tls_admin;
DROP SERVER tls_admin;
\quit
\endif

/*
 * Runs a query through a server with the given options, once for each
 * driver, and reports how it went. PLAIN_PORT in the options stands for the
 * plaintext port of the driver. The text of a TLS error depends on the TLS
 * library and its version, so report only whether it is about the
 * certificate. Any error other than a failure to connect is raised.
 */
CREATE FUNCTION tls_try(opts text) RETURNS TABLE(driver text, result text)
LANGUAGE plpgsql AS $$
DECLARE
    plain_port text;
    state text;
    msg text;
    detail text;
BEGIN
    FOR driver, plain_port IN VALUES ('binary', '9000'), ('http', '8123') LOOP
        EXECUTE format(
            'CREATE SERVER tls_test FOREIGN DATA WRAPPER clickhouse_fdw OPTIONS(driver %L, %s)',
            driver, replace(opts, 'PLAIN_PORT', plain_port)
        );
        CREATE USER MAPPING FOR CURRENT_USER SERVER tls_test;
        BEGIN
            PERFORM * FROM clickhouse_query('tls_test', 'SELECT 1') AS t(x int);
            result := 'ok';
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS
                state = RETURNED_SQLSTATE,
                msg = MESSAGE_TEXT,
                detail = PG_EXCEPTION_DETAIL;
            IF state NOT IN ('HV00N', '08001') THEN
                RAISE;
            END IF;
            result := CASE
                WHEN msg || ' ' || detail ~ 'certificate' THEN 'certificate rejected'
                ELSE 'connection failed'
            END;
        END;
        DROP USER MAPPING FOR CURRENT_USER SERVER tls_test;
        DROP SERVER tls_test;
        RETURN NEXT;
    END LOOP;
END;
$$;

/* ===== TLS without tls_server_name ===== */

/* The certificate names localhost. */
SELECT * FROM tls_try($$host 'localhost', secure 'on'$$);
SELECT * FROM tls_try($$host 'localhost', secure 'on', min_tls_version 'TLSv1.3'$$);

/* The certificate does not name 127.0.0.1. */
SELECT * FROM tls_try($$host '127.0.0.1', secure 'on'$$);

/* ===== tls_server_name ===== */

/*
 * Verifies the certificate against tls_server_name instead of host. With no
 * secure or port option, setting it selects TLS and the secure port.
 */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name 'clickhouse.test'$$);

/* A name that is not on the certificate fails, so the name is what counts. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name 'wrong.test'$$);

/* An empty value means unset: plaintext here, and host verified with TLS. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name ''$$);
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name '', secure 'on'$$);

/* An IP address is matched against the certificate, with or without brackets. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name '::1'$$);
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name '[::1]'$$);

/* It is matched as an address, so the long form of ::1 matches too. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name '0:0:0:0:0:0:0:1'$$);

/* An IPv6 address that is not on the certificate fails. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name '::2'$$);
SELECT * FROM tls_try($$host '::1', tls_server_name '[::2]'$$);

/* ===== tls_server_name and secure ===== */

/* It selects TLS on a plaintext port too, where the handshake then fails. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name 'clickhouse.test', port 'PLAIN_PORT'$$);

/* secure 'off' wins: plaintext, with the name ignored. */
SELECT * FROM tls_try($$host '127.0.0.1', tls_server_name 'clickhouse.test', port 'PLAIN_PORT', secure 'off'$$);

/* ===== IPv6 host ===== */

/* Both drivers take the address with or without brackets. */
SELECT * FROM tls_try($$host '::1'$$);
SELECT * FROM tls_try($$host '[::1]'$$);
SELECT * FROM tls_try($$host '::1', secure 'on'$$);
SELECT * FROM tls_try($$host '[::1]', secure 'on'$$);
SELECT * FROM tls_try($$host '::1', tls_server_name 'clickhouse.test'$$);

/* The two spellings are the same name. */
SELECT * FROM tls_try($$host '[::1]', tls_server_name '::1'$$);

DROP FUNCTION tls_try;
DROP USER MAPPING FOR CURRENT_USER SERVER tls_admin;
DROP SERVER tls_admin;
