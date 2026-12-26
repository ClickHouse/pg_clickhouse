#!/bin/sh

# Give ClickHouse a self-signed certificate and turn on its TLS ports for
# test/sql/tls.sql: 8443 for HTTPS and 9440 for the native protocol. Add the
# certificate to the system trust store, because pg_clickhouse verifies the
# server against the system CAs. Run before ClickHouse starts.

set -e

etc=/etc/clickhouse-server
crt=$etc/pg_clickhouse_tls.crt
key=$etc/pg_clickhouse_tls.key

printf "~~~~ Creating TLS certificate ~~~~\n"

# The names the tests verify. 127.0.0.1 is left out on purpose, so that a
# connection to it passes verification only under a tls_server_name.
openssl req -x509 -newkey rsa:2048 -nodes -days 30 \
    -subj '/CN=pg_clickhouse test' \
    -addext 'subjectAltName=DNS:localhost,DNS:clickhouse.test,IP:::1' \
    -keyout "$key" -out "$crt"
chown clickhouse:clickhouse "$key" "$crt"
chmod 600 "$key"

mkdir -p "$etc/config.d"
cat > "$etc/config.d/pg_clickhouse_tls.xml" <<XML
<clickhouse>
    <https_port>8443</https_port>
    <tcp_port_secure>9440</tcp_port_secure>
    <openSSL>
        <server>
            <certificateFile>$crt</certificateFile>
            <privateKeyFile>$key</privateKeyFile>
            <verificationMode>none</verificationMode>
        </server>
    </openSSL>
    <!-- Tells test/sql/tls.sql that this server is set up for it. -->
    <macros>
        <pg_clickhouse_tls>1</pg_clickhouse_tls>
    </macros>
</clickhouse>
XML

cp "$crt" /usr/local/share/ca-certificates/pg_clickhouse_tls.crt
update-ca-certificates
