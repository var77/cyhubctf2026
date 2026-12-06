/* sbx -- CyHub 2026 / FaceControl
 *
 * The tool sandbox. setuid-root helper (mode 4755) that immediately and
 * unconditionally drops to the unprivileged `sandbox` user -- root is needed
 * only to change gid and clear supplementary groups, which a setuid-to-nonroot
 * binary cannot do. The node service (user `node`) calls:  sbx "cat <name>"
 * and sbx runs that string through /bin/sh AS the `sandbox` user, after:
 *
 *   - fully dropping to sandbox (real+eff+saved uid/gid, no supplementary groups),
 *   - clearing the environment (so an inherited ANTHROPIC_API_KEY never reaches
 *     the shell -- node also passes a minimal env, this is belt-and-suspenders),
 *   - chdir into the notes directory.
 *
 * Why a separate uid at all: the command string is attacker-controlled (command
 * injection is the intended bug), so it runs as `sandbox`, which cannot read
 * node's /proc/<pid>/environ (different uid) and is blocked from the network by
 * an iptables owner rule the entrypoint installs. So RCE here can neither lift
 * the API key nor exfiltrate. The flag is still reachable only via getflag.
 *
 * This is deliberately a thin shell wrapper -- the command injection is the
 * point of the challenge, not a bug in sbx. */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <pwd.h>
#include <grp.h>

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: sbx <command>\n"); return 2; }

    struct passwd *pw = getpwnam("sandbox");
    if (!pw) { fprintf(stderr, "sbx: no sandbox user\n"); return 3; }

    if (setgroups(0, NULL) != 0) { perror("sbx: setgroups"); return 4; }
    if (setgid(pw->pw_gid) != 0) { perror("sbx: setgid"); return 4; }
    if (setuid(pw->pw_uid) != 0) { perror("sbx: setuid"); return 4; }
    /* fail closed if we did not actually drop */
    if (getuid() != pw->pw_uid || geteuid() != pw->pw_uid ||
        setuid(0) == 0) { fprintf(stderr, "sbx: privilege drop failed\n"); return 5; }

    if (clearenv() != 0) { perror("sbx: clearenv"); return 6; }
    setenv("PATH", "/usr/local/bin:/usr/bin:/bin", 1);
    setenv("HOME", "/tmp", 1);

    if (chdir("/tmp/notes") != 0) { /* notes dir may be empty; not fatal */ }

    execl("/bin/sh", "sh", "-c", argv[1], (char *)NULL);
    perror("sbx: exec");
    return 127;
}
