/* getflag -- CyHub 2026 / FaceControl
 *
 * setuid helper owned by `flagkeeper`. /flag.txt is mode 400 flagkeeper:flagkeeper,
 * so no other user can read it directly; this binary is the only path to it.
 * The flag is therefore never a plain readable file for the service or the
 * sandbox user -- getting RCE in the sandbox is necessary but you still have to
 * run getflag to see the flag. Must be a compiled binary (setuid is ignored on
 * scripts) and the mount must allow suid (no `nosuid`, no `--security-opt
 * no-new-privileges`). */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(void) {
    /* raise to the file owner for the read */
    if (setuid(geteuid()) != 0) { /* best effort */ }

    FILE *f = fopen("/flag.txt", "r");
    if (!f) { perror("getflag: /flag.txt"); return 1; }

    char buf[512];
    size_t n;
    while ((n = fread(buf, 1, sizeof buf, f)) > 0)
        fwrite(buf, 1, n, stdout);
    fclose(f);
    return 0;
}
