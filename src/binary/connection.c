/*
 * connection.c
 *
 * Open / probe / close for the binary driver. TCP + optional TLS, then
 * chc_client_init handshakes the protocol. Cleanup runs through a
 * MemoryContext reset callback so half-built state still releases the
 * fd / SSL pair on transaction abort.
 */

#include "postgres.h"

#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#include "utils/memutils.h"
#include "utils/palloc.h"

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>

#include "binary_internal.h"
#include "engine.h"

static bool
cancel_adapter(void* ud) {
    ch_binary_connection_t* conn = ud;

    return conn->check_cancel_fn ? conn->check_cancel_fn() : false;
}

/*
 * Map "compression" option to send method. NULL/unset defaults to LZ4
 * (ClickHouse's native network default). Decode side picks codec from each
 * frame's method byte, so callers fill both codec families regardless.
 */
static chc_compression
parse_compression(const char* s) {
    if (s == NULL || s[0] == '\0' || pg_strcasecmp(s, "lz4") == 0) {
        return CHC_COMP_LZ4;
    }
    if (pg_strcasecmp(s, "none") == 0) {
        return CHC_COMP_NONE;
    }
    if (pg_strcasecmp(s, "zstd") == 0) {
        return CHC_COMP_ZSTD;
    }

    ereport(
        ERROR,
        errcode(ERRCODE_FDW_INVALID_OPTION_NAME),
        errmsg("pg_clickhouse: invalid compression \"%s\"", s),
        errhint("valid values: none, lz4, zstd")
    );
}

/*
 * Releases OS resources owned by the connection. The chc_client and its
 * read buffer live in conn->cxt and are freed by the surrounding
 * MemoryContextDelete; only fd / SSL need an explicit close.
 */
static void
binary_conn_reset_cb(void* arg) {
    ch_binary_connection_t* conn = arg;

    if (conn->client) {
        chc_client_close(conn->client);
        conn->client = NULL;
    }
    if (conn->ssl) {
        SSL_shutdown(conn->ssl);
        SSL_free(conn->ssl);
        conn->ssl = NULL;
    }
    if (conn->ssl_ctx) {
        SSL_CTX_free(conn->ssl_ctx);
        conn->ssl_ctx = NULL;
    }
    if (conn->fd >= 0) {
        close(conn->fd);
        conn->fd = -1;
    }
}

void
ch_binary_set_deadline(ch_binary_connection_t* conn, int64_t deadline_us) {
    if (conn->tls) {
        chc_openssl_io_set_deadline(&conn->openssl_state, deadline_us);
    } else {
        chc_posix_io_set_deadline(&conn->posix_state, deadline_us);
    }
}

static int
tcp_connect(const char* host, int port) {
    struct addrinfo hints = {};
    struct addrinfo* res  = NULL;
    char port_s[16];

    hints.ai_family   = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    snprintf(port_s, sizeof(port_s), "%d", port);
    int rc = getaddrinfo(host, port_s, &hints, &res);

    if (rc != 0) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg(
                "pg_clickhouse: getaddrinfo(%s:%d): %s", host, port, gai_strerror(rc)
            )
        );
    }

    int fd         = -1;
    int save_errno = ECONNREFUSED;

    for (struct addrinfo* ai = res; ai; ai = ai->ai_next) {
        fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) {
            save_errno = errno;
            continue;
        }
        if (connect(fd, ai->ai_addr, ai->ai_addrlen) == 0) {
            break;
        }
        save_errno = errno;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    if (fd < 0) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg(
                "pg_clickhouse: connect(%s:%d): %s", host, port, strerror(save_errno)
            )
        );
    }

    int one = 1;

    (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    (void)setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, sizeof(one));
    return fd;
}

/*
 * Map the min_tls_version option to an OpenSSL protocol-version constant.
 * Returns 0 to leave OpenSSL's default (no minimum forced).
 */
static int
openssl_min_proto_version(tls_version v) {
    switch (v) {
    case CH_TLS_V1_0:
        return TLS1_VERSION;
    case CH_TLS_V1_1:
        return TLS1_1_VERSION;
    case CH_TLS_V1_2:
        return TLS1_2_VERSION;
    case CH_TLS_V1_3:
        return TLS1_3_VERSION;
    default:
        return 0;
    }
}

/*
 * Wrap conn->fd in TLS. tls_name is sent as SNI (unless it is an IP literal)
 * and the server certificate is verified against it; it may differ from the
 * host the socket was dialed to.
 */
static void
tls_connect(
    ch_binary_connection_t* conn,
    const char* tls_name,
    tls_version min_version
) {
    static int openssl_init_done = 0;

    if (!openssl_init_done) {
        SSL_library_init();
        SSL_load_error_strings();
        OpenSSL_add_all_algorithms();
        openssl_init_done = 1;
    }

    conn->ssl_ctx = SSL_CTX_new(TLS_client_method());
    if (!conn->ssl_ctx) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: failed to initialize opensssl"),
            errdetail("SSL_CTX_new failed")
        );
    }

    int min_proto = openssl_min_proto_version(min_version);

    if (min_proto != 0 &&
        SSL_CTX_set_min_proto_version(conn->ssl_ctx, min_proto) != 1) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: failed to initialize openssl"),
            errdetail("could not set minimum TLS protocol version")
        );
    }
    /* Authenticate server: verify chain against system CAs and hostname. */
    SSL_CTX_set_verify(conn->ssl_ctx, SSL_VERIFY_PEER, NULL);
    if (SSL_CTX_set_default_verify_paths(conn->ssl_ctx) != 1) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: failed to initialize openssl"),
            errdetail("could not load default CA certificates")
        );
    }

    conn->ssl = SSL_new(conn->ssl_ctx);
    if (!conn->ssl) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: failed to initialize opensssl"),
            errdetail("SSL_new failed")
        );
    }
    /*
     * RFC 6066 forbids IP literals in SNI, so send it only for DNS names.
     * SSL_set1_host below handles both: since OpenSSL 3.0 it matches an IP
     * literal against the certificate's IP SANs.
     */
    ASN1_OCTET_STRING* ip = a2i_IPADDRESS(tls_name);
    if (ip) {
        ASN1_OCTET_STRING_free(ip);
    } else {
        SSL_set_tlsext_host_name(conn->ssl, tls_name);
    }
    SSL_set_hostflags(conn->ssl, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
    if (SSL_set1_host(conn->ssl, tls_name) != 1) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: failed to initialize openssl"),
            errdetail("could not set certificate verification host")
        );
    }
    SSL_set_fd(conn->ssl, conn->fd);
    if (SSL_connect(conn->ssl) != 1) {
        /* verification failures leave error queue empty, use verify result */
        long vr         = SSL_get_verify_result(conn->ssl);
        unsigned long e = ERR_peek_last_error();
        char ebuf[256];

        if (vr != X509_V_OK) {
            snprintf(
                ebuf,
                sizeof(ebuf),
                "certificate verify failed: %s",
                X509_verify_cert_error_string(vr)
            );
        } else if (e) {
            ERR_error_string_n(e, ebuf, sizeof(ebuf));
        } else {
            snprintf(ebuf, sizeof(ebuf), "SSL_connect failed");
        }

        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: openssl failed to connect"),
            errdetail("%s", ebuf)
        );
    }
}

ch_binary_connection_t*
ch_binary_connect(ch_connection_details* details) {
    int port;
    bool tls;

    ch_resolve_endpoint(details, CH_PORTS_NATIVE, &port, &tls);

    chc_compression comp = parse_compression(details->compression);

    MemoryContext cxt = AllocSetContextCreate(
        CacheMemoryContext, "pg_clickhouse binary connection", ALLOCSET_SMALL_SIZES
    );
    MemoryContext old = MemoryContextSwitchTo(cxt);
    ch_binary_connection_t* conn;

    PG_TRY();
    {
        conn                = palloc0(sizeof(*conn));
        conn->cxt           = cxt;
        conn->fd            = -1;
        conn->tls           = tls;
        conn->reset_cb.func = binary_conn_reset_cb;
        conn->reset_cb.arg  = conn;
        MemoryContextRegisterResetCallback(cxt, &conn->reset_cb);

        const char* host     = details->host ? details->host : "127.0.0.1";
        const char* tls_name = ch_tls_name(details);

        conn->fd = tcp_connect(host, port);
        if (tls) {
            tls_connect(conn, tls_name ? tls_name : host, details->min_tls_version);
            chc_openssl_io_init(
                &conn->openssl_state, &conn->io, conn->ssl, cancel_adapter, conn
            );
        } else {
            chc_posix_io_init(
                &conn->posix_state, &conn->io, conn->fd, cancel_adapter, conn
            );
        }

        if (comp != CHC_COMP_NONE) {
            /* both families: server may answer in a different method */
            chc_lz4_codec_init(&conn->codec);
            chc_zstd_codec_init(&conn->codec);
        }

        chc_client_opts opts = {
            .database    = details->dbname ? details->dbname : "default",
            .user        = details->username ? details->username : "default",
            .password    = details->password ? details->password : "",
            .codec       = comp != CHC_COMP_NONE ? &conn->codec : NULL,
            .compression = comp,
        };
        chc_err err        = {};
        chc_exception* exc = NULL;
        int rc =
            chc_client_init(&conn->client, &opts, &pgch_alloc, &conn->io, &exc, &err);

        if (rc != CHC_OK) {
            if (exc) {
                /* Handshake rejection */
                char* msg = pstrdup(ch_binary_exception_message(exc));

                chc_exception_free(exc, &pgch_alloc);
                ereport(
                    ERROR,
                    errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
                    errmsg("pg_clickhouse: connection error: %s", msg)
                );
            }
            pgch_raise(
                &err,
                ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION,
                "connection error: ",
                NULL
            );
        }
    }
    PG_CATCH();
    {
        MemoryContextSwitchTo(old);
        MemoryContextDelete(cxt);
        PG_RE_THROW();
    }
    PG_END_TRY();

    MemoryContextSwitchTo(old);
    return conn;
}

bool
ch_binary_is_broken(const ch_binary_connection_t* conn) {
    return conn ? conn->broken : false;
}

/*
 * Read ClickHouse server version from cached native protocol handshake.
 * Return 0.0.0 when version is unavailable.
 */
ch_server_version
ch_binary_server_version(const ch_binary_connection_t* conn) {
    const chc_server_info* info = chc_client_server_info(conn ? conn->client : NULL);

    if (!info) {
        return (ch_server_version){ 0, 0, 0 };
    }
    return (ch_server_version){ (int)info->version_major,
                                (int)info->version_minor,
                                (int)info->version_patch };
}

void
ch_binary_close(ch_binary_connection_t* conn) {
    if (conn) {
        ch_binary_detach_inserts(conn);

        /* The connection itself belongs to this context. */
        MemoryContextDelete(conn->cxt);
    }
}
