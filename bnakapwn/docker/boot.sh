#!/bin/sh
# Privileged container init (runs as root): materialize the runtime flag, then
# drop to the unprivileged svc user and hand off to the real launcher.
#
# The flag is injected per instance via the FLAG env var (the CTFd Docker plugin
# passes it, under cap_drop=ALL + cap_add=CHOWN,SETUID,SETGID and
# no-new-privileges). If FLAG is unset, the image's baked placeholder /flag.txt
# is kept — handy for local `make run`. run.sh then launches node under
# `env -i`, so FLAG never enters node's environment; the flag only ever lives on
# disk at /flag.txt (root:svc, mode 040 — readable by the svc group that the
# service and its spawned child run as).
set -e
export PATH=/usr/local/bin:/usr/bin:/bin   # the plugin passes FLAG as the only env var

# We are root and the flag file's owner, so this needs no DAC_OVERRIDE cap; it
# also makes a restarted container (where a prior boot left the file 040) writable.
chmod u+rw /flag.txt
if [ -n "$FLAG" ]; then
  printf '%s\n' "$FLAG" > /flag.txt
fi
chown root:svc /flag.txt   # CAP_CHOWN
chmod 040 /flag.txt

exec setpriv --reuid=svc --regid=svc --init-groups /run.sh   # CAP_SETUID / CAP_SETGID
