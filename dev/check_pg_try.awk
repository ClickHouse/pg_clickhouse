#!/usr/bin/awk -f
# Report a return or goto inside the body of a PG_TRY block
#
# usage: dev/check_pg_try.awk FILE...
#
# PG_TRY points the exception stack of Postgres at a buffer in the current
# stack frame, and only PG_CATCH, PG_FINALLY, or PG_END_TRY set it back.
# Leaving the block any other way keeps it pointing at a frame that is gone,
# and the next error jumps into it. The compiler does not notice, and whether
# it crashes depends on what the dead frame holds by then.
#
# The check goes by lines: it expects PG_TRY(), PG_CATCH(), PG_FINALLY(), and
# PG_END_TRY() on lines of their own, as clang-format leaves them.

FNR == 1 { depth = 0; in_comment = 0 }

{
    line = $0
    # Drop comments and string literals, so that words in them do not count
    if (in_comment) {
        if (match(line, /\*\//)) {
            line = substr(line, RSTART + 2)
            in_comment = 0
        } else {
            next
        }
    }
    while (match(line, /\/\*/)) {
        rest = substr(line, RSTART + 2)
        if (match(rest, /\*\//)) {
            line = substr(line, 1, index(line, "/*") - 1) substr(rest, RSTART + 2)
        } else {
            line = substr(line, 1, index(line, "/*") - 1)
            in_comment = 1
            break
        }
    }
    sub(/\/\/.*/, "", line)
    gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
}

line ~ /PG_TRY\(/ { depth++; body[depth] = 1; next }
line ~ /PG_(CATCH|FINALLY)\(/ { if (depth > 0) body[depth] = 0; next }
line ~ /PG_END_TRY\(/ { if (depth > 0) depth--; next }

{
    for (i = 1; i <= depth; i++) {
        if (body[i] && line ~ /(^|[^A-Za-z0-9_])(return|goto)([^A-Za-z0-9_]|$)/) {
            printf "%s:%d: leaves a PG_TRY block without PG_END_TRY: %s\n", FILENAME, FNR, $0
            found = 1
            break
        }
    }
}

END { exit found }
