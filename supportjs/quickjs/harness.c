/* Cyhub Support -- interactive-message engine dev harness.
 *
 * Standalone CLI that runs a script through the exact same engine the chat
 * client uses (same QuickJS 2025-04-26, same deterministic arena, same caps).
 * Use it to author and verify the interactive-message exploit off-device; the
 * heap layout here matches the deployed reader because the arena is
 * host-allocator independent.
 *
 *   ./sj_harness payload.js      # run a file
 *   ./sj_harness < payload.js    # or from stdin
 *   FLAG=CYHUB{...} ./sj_harness payload.js
 */
#include "sj_engine.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *read_all(FILE *f, size_t *out_len)
{
    size_t cap = 1 << 16, len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf)
        return NULL;
    for (;;) {
        if (len + 4096 + 1 > cap) {
            cap *= 2;
            char *nb = (char *)realloc(buf, cap);
            if (!nb) { free(buf); return NULL; }
            buf = nb;
        }
        size_t n = fread(buf + len, 1, 4096, f);
        len += n;
        if (n < 4096)
            break;
    }
    buf[len] = '\0';
    if (out_len)
        *out_len = len;
    return buf;
}

int main(int argc, char **argv)
{
    FILE *f = stdin;
    if (argc > 1) {
        f = fopen(argv[1], "rb");
        if (!f) {
            fprintf(stderr, "cannot open %s\n", argv[1]);
            return 2;
        }
    }
    char *src = read_all(f, NULL);
    if (f != stdin)
        fclose(f);
    if (!src) {
        fprintf(stderr, "read failed\n");
        return 2;
    }

    static char out[1 << 16];
    int rc = sj_eval_interactive(src, out, sizeof(out));
    free(src);

    /* Normal completion -> stdout; thrown/interrupted -> stderr, as the client
     * would surface it back through the render bridge. */
    if (rc == 0)
        printf("%s\n", out);
    else
        fprintf(stderr, "[exception] %s\n", out);
    return rc ? 1 : 0;
}
