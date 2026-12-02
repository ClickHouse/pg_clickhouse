/*
 * Run each query in a new clickhouse local process. Open any configured
 * catalog before running the query.
 *
 * Send SQL on a separate pipe so stdin can carry INSERT rows in Native
 * format. Read results in Native format from stdout and errors from stderr.
 */

#include "postgres.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

#include "catalog/pg_authid.h"
#include "catalog/pg_tablespace_d.h"
#include "commands/defrem.h"
#include "common/file_utils.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "storage/fd.h"
#include "storage/latch.h"
#include "utils/acl.h"
#include "utils/builtins.h"
#include "utils/memutils.h"
#include "utils/wait_event.h"

#include "cursor.h"
#include "fdw.h"
#include "pg-clickhouse-encode.h"

extern char** environ;

#define LOCAL_CHUNK_BYTES (256 * 1024)

/* Wake up periodically to drain stderr even when stdin or stdout is idle */
#define LOCAL_POLL_MS 1000

#define LOCAL_SCRIPT_FD 3

typedef struct {
    MemoryContext cxt;
    const char* gate; /* ClickHouse setting that enables this catalog type */
    char* bootstrap;  /* CREATE DATABASE statement with catalog credentials */
    ch_server_version version;
} ch_local_connection;

typedef struct {
    MemoryContext cxt;
    MemoryContextCallback cleanup;
    const char* sql; /* Report query alone to keep catalog credentials out */
    pid_t pid;
    int in; /* PostgreSQL end of pipe */
    int out;
    int err;
    int script;
    int in_peer; /* ClickHouse end of pipe */
    int out_peer;
    int err_peer;
    int script_peer;
    char* tmpdir;
    bool reaped;
    int status; /* -1 when waitpid fails */
    size_t err_len;
    char err_buf[CH_ERROR_MSG_LEN];
    char chunk[LOCAL_CHUNK_BYTES];
} ch_local_process;

/* Settings that enable each DataLakeCatalog type */
static const struct {
    const char* catalog_type;
    const char* setting;
} catalog_gates[] = {
    { "rest",          "allow_experimental_database_iceberg"             },
    { "onelake",       "allow_experimental_database_iceberg"             },
    { "biglake",       "allow_experimental_database_iceberg"             },
    { "horizon",       "allow_experimental_database_iceberg"             },
    { "s3tables",      "allow_experimental_database_iceberg"             },
    { "delta_sharing", "allow_experimental_database_iceberg"             },
    { "glue",          "allow_experimental_database_glue_catalog"        },
    { "unity",         "allow_experimental_database_unity_catalog"       },
    { "hive",          "allow_experimental_database_hms_catalog"         },
    { "paimon_rest",   "allow_experimental_database_paimon_rest_catalog" },
};

static void
close_fd(int* fd) {
    if (*fd >= 0) {
        close(*fd);
        *fd = -1;
    }
}

static void
wait_fd(int fd, uint32 event) {
    WaitLatchOrSocket(
        MyLatch,
        event | WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
        fd,
        LOCAL_POLL_MS,
        PG_WAIT_EXTENSION
    );
    ResetLatch(MyLatch);
}

/* Keep reading stderr after the buffer fills so ClickHouse can keep writing */
static void
drain_err(ch_local_process* p) {
    char sink[1024];

    while (p->err >= 0) {
        size_t room = sizeof(p->err_buf) - 1 - p->err_len;
        char* into  = room ? p->err_buf + p->err_len : sink;
        ssize_t got = read(p->err, into, room ? room : sizeof(sink));

        if (got > 0) {
            p->err_len += into == sink ? 0 : (size_t)got;
        } else if (got == 0) {
            close_fd(&p->err);
        } else if (errno != EINTR) {
            return;
        }
    }
}

static int
reap(ch_local_process* p) {
    if (p->reaped) {
        return p->status;
    }
    while (waitpid(p->pid, &p->status, 0) < 0) {
        if (errno != EINTR) {
            p->status = -1;
            break;
        }
    }
    p->reaped = true;
    return p->status;
}

static int
drain_and_reap(ch_local_process* p) {
    while (p->err >= 0) {
        CHECK_FOR_INTERRUPTS();
        drain_err(p);
        if (p->err >= 0) {
            wait_fd(p->err, WL_SOCKET_READABLE);
        }
    }
    return reap(p);
}

static void
stop_process(void* arg) {
    ch_local_process* p = arg;

    close_fd(&p->in);
    close_fd(&p->out);
    close_fd(&p->err);
    close_fd(&p->script);
    close_fd(&p->in_peer);
    close_fd(&p->out_peer);
    close_fd(&p->err_peer);
    close_fd(&p->script_peer);
    if (p->pid > 0 && !p->reaped) {
        kill(p->pid, SIGKILL);
        reap(p);
    }
    if (p->tmpdir) {
        rmtree(p->tmpdir, true);
    }
}

static void
report_process(ch_local_process* p) {
    drain_and_reap(p);

    while (p->err_len &&
           (p->err_buf[p->err_len - 1] == '\n' || p->err_buf[p->err_len - 1] == '\r')) {
        p->err_len--;
    }
    /* Trim any partial UTF-8 character from ClickHouse's error message */
    p->err_len =
        (size_t)pg_encoding_mbcliplen(PG_UTF8, p->err_buf, p->err_len, p->err_len);
    p->err_buf[p->err_len] = '\0';

    /* Let PostgreSQL report cancellation if the query was interrupted */
    CHECK_FOR_INTERRUPTS();
    if (p->err_len) {
        ereport(
            ERROR,
            errcode(ERRCODE_SQL_ROUTINE_EXCEPTION),
            errmsg("pg_clickhouse: %s", p->err_buf),
            errdetail_internal("Remote Query: %.64000s", p->sql)
        );
    }
    if (p->status >= 0 && WIFSIGNALED(p->status)) {
        ereport(
            ERROR,
            errcode(ERRCODE_SQL_ROUTINE_EXCEPTION),
            errmsg(
                "pg_clickhouse: clickhouse local terminated by signal %d",
                WTERMSIG(p->status)
            ),
            errdetail_internal("Remote Query: %.64000s", p->sql)
        );
    }
    ereport(
        ERROR,
        errcode(ERRCODE_SQL_ROUTINE_EXCEPTION),
        errmsg(
            "pg_clickhouse: clickhouse local exited with status %d",
            p->status >= 0 && WIFEXITED(p->status) ? WEXITSTATUS(p->status) : -1
        ),
        errdetail_internal("Remote Query: %.64000s", p->sql)
    );
}

static void
set_flag(int fd, int get, int set, int flag) {
    int flags = fcntl(fd, get);

    if (flags < 0 || fcntl(fd, set, flags | flag) < 0) {
        ereport(
            ERROR,
            errcode_for_socket_access(),
            errmsg("pg_clickhouse: could not configure pipe: %m")
        );
    }
}

static void
open_pipe(int* read_end, int* write_end) {
    int fd[2];

    if (pipe(fd) < 0) {
        ereport(
            ERROR,
            errcode_for_socket_access(),
            errmsg("pg_clickhouse: could not create pipe: %m")
        );
    }
    *read_end  = fd[0];
    *write_end = fd[1];
}

/* Use pgsql_tmp so PostgreSQL can clean up after a crash */
static char*
make_tmpdir(void) {
    char dir[MAXPGPATH];
    char* path;

    TempTablespacePath(dir, DEFAULTTABLESPACE_OID);
    if (MakePGDirectory(dir) < 0 && errno != EEXIST) {
        ereport(
            ERROR,
            errcode_for_file_access(),
            errmsg("pg_clickhouse: could not create directory \"%s\": %m", dir)
        );
    }
    path = psprintf(
        "%s/%s/%s%d.clickhouse.XXXXXX", DataDir, dir, PG_TEMP_FILE_PREFIX, MyProcPid
    );
    if (mkdtemp(path) == NULL) {
        ereport(
            ERROR,
            errcode_for_file_access(),
            errmsg("pg_clickhouse: could not create directory \"%s\": %m", path)
        );
    }
    return path;
}

static char**
make_env(const char* tmpdir) {
    int n = 0;
    char** env;
    int i = 0;

    while (environ[n]) {
        n++;
    }
    env = palloc((n + 2) * sizeof(char*));
    for (char** e = environ; *e; e++) {
        if (strncmp(*e, "TMPDIR=", 7) != 0) {
            env[i++] = *e;
        }
    }
    env[i++] = psprintf("TMPDIR=%s", tmpdir);
    env[i]   = NULL;
    return env;
}

/* Use _exit after fork to skip PostgreSQL's exit handlers */
static void
exec_process(const char* program, char** env, const ch_local_process* p) {
    /* ClickHouse selects local mode by program name */
    char* const argv[] = {
        "clickhouse-local", "--queries-file", "/dev/fd/" CppAsString2(LOCAL_SCRIPT_FD),
        "--output-format",  "Native",         NULL
    };

    if (dup2(p->in_peer, STDIN_FILENO) < 0 || dup2(p->out_peer, STDOUT_FILENO) < 0 ||
        dup2(p->err_peer, STDERR_FILENO) < 0) {
        _exit(126);
    }
    /* dup2 leaves close-on-exec set when both descriptors match */
    if (p->script_peer == LOCAL_SCRIPT_FD ? fcntl(LOCAL_SCRIPT_FD, F_SETFD, 0) < 0
                                          : dup2(p->script_peer, LOCAL_SCRIPT_FD) < 0) {
        _exit(126);
    }
    /* Restore SIGPIPE so ClickHouse exits when its output pipe closes */
    signal(SIGPIPE, SIG_DFL);
#ifdef __linux__
    prctl(PR_SET_PDEATHSIG, SIGKILL);
#endif
    execve(program, argv, env);
    _exit(127);
}

static void
write_all(ch_local_process* p, int fd, const char* data, size_t len) {
    while (len) {
        ssize_t put;

        CHECK_FOR_INTERRUPTS();
        put = write(fd, data, len);
        if (put > 0) {
            data += put;
            len -= put;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
            drain_err(p);
            wait_fd(fd, WL_SOCKET_WRITEABLE);
        } else if (errno == EPIPE) {
            report_process(p);
        } else if (errno != EINTR) {
            ereport(
                ERROR,
                errcode_for_socket_access(),
                errmsg("pg_clickhouse: could not write to clickhouse local: %m")
            );
        }
    }
}

/* Require COPY PROGRAM privileges since ClickHouse runs as PostgreSQL's OS user */
static void
check_local_privilege(void) {
    if (!has_privs_of_role(GetUserId(), ROLE_PG_EXECUTE_SERVER_PROGRAM)) {
        ereport(
            ERROR,
            errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
            errmsg("pg_clickhouse: permission denied to use driver \"local\""),
            errdetail(
                "Using driver \"local\" requires privileges of role \"%s\".",
                "pg_execute_server_program"
            )
        );
    }
}

static const char*
local_program(void) {
    const char* program = chfdw_clickhouse_path();

    if (program == NULL || *program == '\0') {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_UNABLE_TO_ESTABLISH_CONNECTION),
            errmsg("pg_clickhouse: pg_clickhouse.clickhouse_path is not set"),
            errhint(
                "Set pg_clickhouse.clickhouse_path to the absolute path of the "
                "clickhouse executable."
            )
        );
    }
    if (access(program, X_OK) != 0) {
        ereport(
            ERROR,
            errcode_for_file_access(),
            errmsg("pg_clickhouse: could not execute \"%s\": %m", program)
        );
    }
    return program;
}

static ch_local_process*
spawn(const char* script, const char* sql, bool insert) {
    check_local_privilege();

    const char* program = local_program();
    MemoryContext cxt   = AllocSetContextCreate(
        CurrentMemoryContext, "pg_clickhouse local process", ALLOCSET_SMALL_SIZES
    );
    MemoryContext old = MemoryContextSwitchTo(cxt);
    ch_local_process* p;
    char** env;

    p              = palloc0(sizeof(*p));
    p->cxt         = cxt;
    p->sql         = pstrdup(sql);
    p->pid         = -1;
    p->in          = -1;
    p->out         = -1;
    p->err         = -1;
    p->script      = -1;
    p->in_peer     = -1;
    p->out_peer    = -1;
    p->err_peer    = -1;
    p->script_peer = -1;

    /* Register cleanup before opening files or starting ClickHouse */
    p->cleanup.func = stop_process;
    p->cleanup.arg  = p;
    MemoryContextRegisterResetCallback(cxt, &p->cleanup);

    p->tmpdir = make_tmpdir();
    env       = make_env(p->tmpdir);
    open_pipe(&p->in_peer, &p->in);
    open_pipe(&p->out, &p->out_peer);
    open_pipe(&p->err, &p->err_peer);
    open_pipe(&p->script_peer, &p->script);

    /* Keep only the ClickHouse ends open across exec */
    int* ours[]  = { &p->in, &p->out, &p->err, &p->script };
    int* peers[] = { &p->in_peer, &p->out_peer, &p->err_peer, &p->script_peer };

    for (size_t i = 0; i < lengthof(ours); i++) {
        set_flag(*ours[i], F_GETFD, F_SETFD, FD_CLOEXEC);
        set_flag(*peers[i], F_GETFD, F_SETFD, FD_CLOEXEC);
        set_flag(*ours[i], F_GETFL, F_SETFL, O_NONBLOCK);
    }

    fflush(NULL);
    p->pid = fork();
    if (p->pid < 0) {
        ereport(
            ERROR,
            errcode_for_file_access(),
            errmsg("pg_clickhouse: could not fork: %m")
        );
    }
    if (p->pid == 0) {
        exec_process(program, env, p);
    }
    for (size_t i = 0; i < lengthof(peers); i++) {
        close_fd(peers[i]);
    }
    close_fd(insert ? &p->out : &p->in);

    elog(DEBUG1, "pg_clickhouse: clickhouse local pid %d", (int)p->pid);
    write_all(p, p->script, script, strlen(script));
    close_fd(&p->script);
    MemoryContextSwitchTo(old);
    return p;
}

static bool
local_next_chunk(void* ud, const void** chunk, size_t* n, char** error) {
    ch_local_process* p = ud;

    for (;;) {
        ssize_t got;

        CHECK_FOR_INTERRUPTS();
        got = read(p->out, p->chunk, sizeof(p->chunk));
        if (got > 0) {
            *chunk = p->chunk;
            *n     = (size_t)got;
            return true;
        }
        if (got == 0) {
            close_fd(&p->out);
            if (drain_and_reap(p) != 0) {
                report_process(p);
            }
            *n = 0;
            return true;
        }
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            drain_err(p);
            wait_fd(p->out, WL_SOCKET_READABLE);
        } else if (errno != EINTR) {
            *error = psprintf("could not read from clickhouse local: %m");
            return false;
        }
    }
}

static void
local_reader_init(pgch_reader* reader, void* response) {
    pgch_chunk_source src = {
        .ud         = response,
        .next_chunk = local_next_chunk,
    };

    pgch_reader_init_chunks(reader, &src, NULL);
}

static void
local_response_free(void* response) {
    if (response) {
        MemoryContextDelete(((ch_local_process*)response)->cxt);
    }
}

static void
check_setting_name(const char* name) {
    if (!chfdw_is_setting_name(name)) {
        ereport(
            ERROR,
            errcode(ERRCODE_FDW_INVALID_OPTION_NAME),
            errmsg("pg_clickhouse: invalid ClickHouse setting name \"%s\"", name)
        );
    }
}

static void
append_setting(StringInfo buf, const char* name, const char* value) {
    appendStringInfo(buf, "%s%s = %s", buf->len ? ", " : "SET ", name, value);
}

static ch_server_version
local_server_version(void* c);

static char*
build_script(ch_local_connection* conn, const ch_query* query) {
    ch_server_version version = local_server_version(conn);
    kv_iter it                = new_kv_iter(query->settings);
    StringInfoData buf;

    initStringInfo(&buf);
    while (kv_iter_next(&it)) {
        check_setting_name(it.name);
        append_setting(&buf, it.name, ch_quote_literal(it.value));
    }
    for (int i = 0; i < query->num_params; i++) {
        const char* value = query->param_values[i];

        append_setting(
            &buf,
            psprintf("param_p%d", i + 1),
            value ? ch_quote_literal(value) : "'\\\\N'"
        );
    }
    if (conn->gate) {
        append_setting(&buf, conn->gate, "1");
    }
    /* Override session settings to get a Native format this reader supports */
    if (chfdw_version_ge(version, 24, 7)) {
        append_setting(&buf, "output_format_native_encode_types_in_binary_format", "0");
    }
    if (chfdw_version_ge(version, 24, 10)) {
        append_setting(&buf, "output_format_native_write_json_as_string", "1");
    }
    if (buf.len) {
        appendStringInfoString(&buf, ";\n");
    }
    if (conn->bootstrap) {
        appendStringInfoString(&buf, conn->bootstrap);
    }
    appendStringInfoString(&buf, query->sql);
    return buf.data;
}

static ch_cursor*
open_cursor(const char* script, const ch_query* query) {
    ch_cursor_source src = {
        .init_reader   = local_reader_init,
        .free_response = local_response_free,
    };

    src.response = spawn(script, query->sql, false);
    return chfdw_cursor_open(NULL, query, &src);
}

static ch_cursor*
local_query(void* c, const ch_query* query) {
    return open_cursor(build_script(c, query), query);
}

/* Read the version before building a script with version-specific settings */
static ch_server_version
local_server_version(void* c) {
    ch_local_connection* conn = c;

    if (conn->version.major == 0) {
        ch_query query =
            new_query("SELECT version()", 0, NULL, NULL, NULL, CHC_ENC_FAIL);
        ChFdwScanRowContext ctx = { .retrieved_attrs = list_make1_int(1) };
        Datum* row;

        ctx.cursor = open_cursor(query.sql, &query);
        row        = chfdw_cursor_fetch_row(&ctx);
        if (row != NULL) {
            sscanf(
                TextDatumGetCString(row[0]),
                "%d.%d.%d",
                &conn->version.major,
                &conn->version.minor,
                &conn->version.patch
            );
        }
        MemoryContextDelete(ctx.cursor->memcxt);
    }
    return conn->version;
}

static void
local_disconnect(void* c) {
    MemoryContextDelete(((ch_local_connection*)c)->cxt);
}

typedef struct {
    void* rows;
    MemoryContext cxt;
    char* script;
    const char* sql;
    ch_local_process* p;
} ch_local_insert;

static void
local_flush_insert(void* ud, pgch_writer* writer) {
    ch_local_insert* ins = ud;
    pgch_buf block       = {};

    pgch_writer_flush(writer, &block, NULL);
    if (ins->p == NULL) {
        /*
         * Wait for the first block because ClickHouse rejects an empty INSERT.
         * Keep the process in statement memory so it survives each row.
         */
        MemoryContext old = MemoryContextSwitchTo(ins->cxt);

        ins->p = spawn(ins->script, ins->sql, true);
        MemoryContextSwitchTo(old);
    }
    write_all(ins->p, ins->p->in, (const char*)block.data, block.len);
}

static void*
local_prepare_insert(
    void* c,
    ResultRelInfo* rri,
    List* target_attrs,
    const ch_query* query,
    char* table_name
) {
    ch_local_insert* ins = palloc0(sizeof(ch_local_insert));

    ins->rows = chfdw_native_prepare_insert(
        local_query, c, rri, target_attrs, query, table_name, local_flush_insert, ins
    );
    ins->cxt = CurrentMemoryContext;
    /* ClickHouse reads rows from stdin when the script ends after FORMAT */
    ins->script = psprintf("%s FORMAT Native", build_script(c, query));
    ins->sql    = pstrdup(query->sql);
    return ins;
}

static void
local_insert_tuple(void* state, TupleTableSlot* slot) {
    chfdw_native_insert_tuple(((ch_local_insert*)state)->rows, slot);
}

static void
local_finalize_insert(void* state) {
    ch_local_process* p = ((ch_local_insert*)state)->p;

    if (p == NULL) {
        return;
    }
    close_fd(&p->in);
    if (drain_and_reap(p) != 0) {
        report_process(p);
    }
}

static libclickhouse_methods local_methods = {
    .disconnect          = local_disconnect,
    .simple_query        = local_query,
    .fetch_row           = chfdw_cursor_fetch_row,
    .prepare_insert      = local_prepare_insert,
    .insert_tuple        = local_insert_tuple,
    .finalize_insert     = local_finalize_insert,
    .streaming_query     = local_query,
    .streaming_fetch_row = chfdw_cursor_fetch_row,
    .server_version      = local_server_version,
};

/* Replace server settings with matching settings from the user mapping */
static List*
merge_catalog_settings(List* settings, List* options) {
    ListCell* lc;

    foreach (lc, options) {
        DefElem* def = lfirst(lc);
        ListCell* sc;

        if (strcmp(def->defname, "catalog_settings") != 0) {
            continue;
        }
        foreach (sc, chfdw_parse_options(defGetString(def))) {
            DefElem* setting = lfirst(sc);
            ListCell* old;

            foreach (old, settings) {
                if (strcmp(((DefElem*)lfirst(old))->defname, setting->defname) == 0) {
                    settings = foreach_delete_current(settings, old);
                }
            }
            settings = lappend(settings, setting);
        }
    }
    return settings;
}

static const char*
find_option(List* options, const char* name) {
    ListCell* lc;

    foreach (lc, options) {
        DefElem* def = lfirst(lc);

        if (strcmp(def->defname, name) == 0) {
            return defGetString(def);
        }
    }
    return NULL;
}

ch_connection
chfdw_local_connect(
    ch_connection_details* details,
    ForeignServer* server,
    UserMapping* user
) {
    const char* url = find_option(server->options, "catalog_url");
    List* settings  = merge_catalog_settings(
        merge_catalog_settings(NIL, server->options), user->options
    );
    const char* gate = NULL;
    StringInfoData buf;
    ListCell* lc;
    MemoryContext cxt;
    ch_local_connection* conn;

    initStringInfo(&buf);
    if (url) {
        appendStringInfo(
            &buf,
            "CREATE DATABASE %s ENGINE = DataLakeCatalog(%s)",
            quote_identifier(details->dbname),
            ch_quote_literal(url)
        );
    }
    foreach (lc, settings) {
        DefElem* def      = lfirst(lc);
        const char* value = defGetString(def);

        check_setting_name(def->defname);
        appendStringInfo(
            &buf,
            "%s%s = %s",
            foreach_current_index(lc) ? ", " : " SETTINGS ",
            def->defname,
            ch_quote_literal(value)
        );
        if (strcmp(def->defname, "catalog_type") == 0) {
            for (size_t i = 0; i < lengthof(catalog_gates); i++) {
                if (strcmp(value, catalog_gates[i].catalog_type) == 0) {
                    gate = catalog_gates[i].setting;
                }
            }
        }
    }

    /* Check settings before allocating in cache memory */
    cxt = AllocSetContextCreate(
        CacheMemoryContext, "pg_clickhouse local connection", ALLOCSET_SMALL_SIZES
    );
    conn       = MemoryContextAllocZero(cxt, sizeof(*conn));
    conn->cxt  = cxt;
    conn->gate = gate;
    if (url) {
        appendStringInfoString(&buf, ";\n");
        conn->bootstrap = MemoryContextStrdup(cxt, buf.data);
    }
    return (ch_connection){
        .methods        = &local_methods,
        .encoding_check = details->encoding_check,
        .conn           = conn,
    };
}
