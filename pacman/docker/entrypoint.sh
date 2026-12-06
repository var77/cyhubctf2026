#!/bin/sh
# PID 1, running as root: install the flag, scrub it from the environment, drop
# to the unprivileged ctf user, then serve.
#
# The challenge's read primitive is effectively an arbitrary file read, so the
# flag must not be reachable any other way than the flag file: we unset FLAG
# before exec so no ctf-owned process (socat, the game) carries it in its
# environment, and the game runs as ctf so it cannot read root's /proc/1/environ.
set -eu

flag="${FLAG:-}"
if [ -z "$flag" ] && [ -f /opt/flag.fallback ]; then
    flag="$(cat /opt/flag.fallback)"       # local/handout testing
fi
: "${flag:=CYHUB{no_flag_configured}}"

# /flag.txt is a symlink to /tmp/flag.txt so this also works on a read-only
# rootfs (/tmp has to be writable for the game anyway). The sticky bit on /tmp
# keeps a player (ctf) from unlinking this root-owned file.
printf '%s\n' "$flag" > /tmp/flag.txt
chmod 444 /tmp/flag.txt

unset FLAG flag
exec setpriv --reuid ctf --regid ctf --init-groups \
    socat TCP-LISTEN:1337,reuseaddr,fork EXEC:/home/ctf/run.sh,stderr
