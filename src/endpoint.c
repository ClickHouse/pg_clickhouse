#include "postgres.h"

#include <string.h>

#include "engine.h"

/* ClickHouse Cloud also accepts HTTPS on port 443. */
#define CH_HTTP_PORT 8123
#define CH_HTTP_TLS_PORT 8443
#define CH_HTTPS_PORT 443

/* These are the default ports for the native protocol. */
#define CH_NATIVE_PORT 9000
#define CH_NATIVE_TLS_PORT 9440

static int
ends_with(const char* s, const char* suffix) {
    size_t slen       = strlen(s);
    size_t suffix_len = strlen(suffix);

    return suffix_len <= slen && !strcmp(s + slen - suffix_len, suffix);
}

/*
 * Check whether the given string matches a ClickHouse Cloud host name.
 */
static int
ch_is_cloud_host(const char* host) {
    if (!host) {
        return 0;
    }
    return ends_with(host, ".clickhouse.cloud") ||
           ends_with(host, ".clickhouse-staging.com") ||
           ends_with(host, ".clickhouse-dev.com");
}

const char*
ch_tls_name(const ch_connection_details* details) {
    if (details->tls_server_name && details->tls_server_name[0] != '\0') {
        return details->tls_server_name;
    }
    return details->host;
}

bool
ch_bracket_ipv6_host(const char* host, char* buf, size_t len) {
    /* No DNS name or IPv4 address has a colon, so one marks an IPv6 literal. */
    bool bare = host[0] != '[' && strchr(host, ':') != NULL;

    return snprintf(buf, len, "%s%s%s", bare ? "[" : "", host, bare ? "]" : "") <
           (int)len;
}

const char*
ch_strip_ipv6_brackets(const char* host) {
    size_t len = strlen(host);

    if (len > 2 && host[0] == '[' && host[len - 1] == ']') {
        return pnstrdup(host + 1, len - 2);
    }
    return host;
}

void
ch_resolve_endpoint(
    const ch_connection_details* details,
    ch_port_set ports,
    int* out_port,
    bool* out_tls
) {
    bool http  = ports == CH_PORTS_HTTP;
    int plain  = http ? CH_HTTP_PORT : CH_NATIVE_PORT;
    int secure = http ? CH_HTTP_TLS_PORT : CH_NATIVE_TLS_PORT;
    int port   = details->port;

    switch (details->tls) {
    case CH_TLS_ON:
        *out_port = port ? port : secure;
        *out_tls  = true;
        return;
    case CH_TLS_OFF:
        *out_port = port ? port : plain;
        *out_tls  = false;
        return;
    default:
        /*
         * CH_TLS_AUTO. A TLS server name only has meaning with TLS, so
         * setting one turns TLS on whatever the port.
         */
        if (details->tls_server_name && details->tls_server_name[0] != '\0') {
            *out_port = port ? port : secure;
            *out_tls  = true;
            return;
        }

        if (!port) {
            port = ch_is_cloud_host(details->host) ? secure : plain;
        }
        *out_port = port;
        *out_tls  = port == secure || (http && port == CH_HTTPS_PORT);
        return;
    }
}
