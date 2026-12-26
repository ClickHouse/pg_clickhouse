#ifndef CLICKHOUSE_ENGINE_H
#define CLICKHOUSE_ENGINE_H

#include "access/tupdesc.h"
#include "clickhouse-compression.h"
#include "kv_list.h"
#include "pg-clickhouse-decode.h"

/*
 * ch_connection_details defines the details for connecting to ClickHouse.
 */
/* Connection driver for the "driver" FDW option */
typedef enum {
    CH_DRIVER_BINARY = 0, /* native protocol (default) */
    CH_DRIVER_HTTP,
} ch_driver;

/* TLS mode for the "secure" FDW option (auto=heuristic, on=force, off=never) */
typedef enum {
    CH_TLS_AUTO = 0, /* cloud-hostname heuristic (default) */
    CH_TLS_ON,       /* force TLS; default port 8443 or 9440 */
    CH_TLS_OFF,      /* force plaintext; default port 8123 or 9000 */
} tls_mode;

/* Minimum TLS protocol version for the "min_tls_version" FDW option */
typedef enum {
    CH_TLS_DEFAULT = 0, /* library default; no minimum forced */
    CH_TLS_V1_0,
    CH_TLS_V1_1,
    CH_TLS_V1_2,
    CH_TLS_V1_3,
} tls_version;

typedef struct {
    ch_driver driver;
    char* host;
    int port;
    char* username;
    char* password;
    char* dbname;
    chc_compression compression; /* binary driver only; LZ4 when not specified */
    tls_mode tls;                /* TLS mode; CH_TLS_AUTO when not specified */
    tls_version min_tls_version; /* minimum TLS version; CH_TLS_DEFAULT
                                  * when not specified */
    char* tls_server_name;       /* name sent as TLS SNI and matched against
                                  * the server certificate; NULL uses host */
    pgch_encoding_check encoding_check;
} ch_connection_details;

/*
 * Returns the name to send as TLS SNI and verify the server certificate
 * against: tls_server_name when set and non-empty, else host. Lets host be an
 * IP or another DNS name while the handshake still names what the certificate
 * was issued for. Returns NULL only when both are unset.
 */
extern const char*
ch_tls_name(const ch_connection_details* details);

/*
 * The host and tls_server_name options accept an IPv6 address with or without
 * brackets ("[::1]" or "::1"). The drivers need different forms, so each one
 * converts with one of the two functions below.
 *
 * ch_bracket_ipv6_host copies host into buf, wrapping an IPv6 literal in
 * brackets unless it already has them. This is the notation of RFC 3986,
 * which curl requires in URLs and in CURLOPT_CONNECT_TO. Any other host is
 * copied as is. Returns false when the result does not fit in len bytes.
 *
 * ch_strip_ipv6_brackets returns host without the brackets, as getaddrinfo
 * and OpenSSL require. It returns host itself when there are no brackets,
 * and a palloc'd copy otherwise.
 */
extern bool
ch_bracket_ipv6_host(const char* host, char* buf, size_t len);
extern const char*
ch_strip_ipv6_brackets(const char* host);

/* Identifies the protocol family used to choose default ports. */
typedef enum {
    CH_PORTS_HTTP,
    CH_PORTS_NATIVE,
} ch_port_set;

/*
 * Resolves the port and TLS mode from the "port" and "secure" options. An
 * unset port selects the family default. CH_TLS_AUTO requires TLS when
 * tls_server_name is set, and otherwise uses the cloud hostname and resolved
 * port to determine whether TLS is required.
 */
extern void
ch_resolve_endpoint(
    const ch_connection_details* details,
    ch_port_set ports,
    int* out_port,
    bool* out_tls
);

/*
 * Polled by a transport while a request is in flight; return true to abort it.
 * NULL means the request cannot be cancelled.
 */
typedef bool (*ch_cancel_check)(void);

/* Used to avoid allocating memory for error text, truncating longer messages. */
#define CH_ERROR_MSG_LEN 4096

/*
 * ch_query an SQL query to execute on ClickHouse.
 */
typedef struct {
    /* The SQL query. */
    const char* sql;
    /* The number of parameters in the query. */
    const int num_params;
    /* The list of parameters to pass when executing the query. */
    const char** param_values;
    /* A description of the Tuple for the query. */
    const TupleDesc tupdesc;
    /* The numbers of the attributes in tupdesc that the query selects. */
    const List* attr_nums;
    /* List of settings to pass to ClickHouse upon execution. */
    const kv_list* settings;
    /* How to handle character encoding issues. */
    const pgch_encoding_check encoding_check;
    /* Posted verbatim, already prefixed with sql; sql stays set for errors. */
    const void* body;
    const size_t body_len;
} ch_query;

#define new_query_with_settings(sql, num, vals, tupdesc, attrs, settings, check)       \
    { sql, num, vals, tupdesc, attrs, settings, check }
#define new_query(sql, num, vals, tupdesc, attrs, check)                               \
    new_query_with_settings(                                                           \
        sql, num, vals, tupdesc, attrs, chfdw_session_settings(), check                \
    )
#define new_body_query(sql, settings, body, len)                                       \
    { sql, 0, NULL, NULL, NULL, settings, CHC_ENC_FAIL, body, len }

#endif /* CLICKHOUSE_ENGINE_H */
