# bnakapwn

**pwn (native), hard.** Bnakaran is an Express apartment-listings site. JSON
bodies for `POST /api/search` and `POST /api/listings` go through `canon.node`,
a native C addon that canonicalizes JSON, before `JSON.parse`. There was no
handout: everything came from the running site. The flag is in `/flag.txt` and
reading it takes code execution. Each team had its own instance, because a solve
permanently changes the server's state.

## Chain

1. **Leaked build.** The site serves `/.git` from a static web root with
   dotfiles allowed. Dumping it gives the stripped `canon.node` and `run.sh`,
   which starts node under `env -i` with a 1024-byte `APP_SLOT=AAAA...`
   variable. There is no JS source.
2. **Overflow.** The addon's size pass counts a string as just its two quotes,
   so a container holding strings gets a buffer that is too small, and the write
   pass copies the full rendered bytes into it. All buffers come from one
   per-request arena laid out in input order, so the overflow lands on the next
   container's writer struct (`src_len`, `src`, `dst`, ...) with bytes you
   choose.
3. **Leak.** When the canonical output doesn't parse again, the server echoes it
   back with a 400. A short overflow bumps the next writer's `src_len`, so its
   copy reads past its payload into that response. This leaks the addon's `ops`
   pointer (addon base) and the arena base.
4. **Arbitrary read and write.** A longer overflow sets the victim writer's
   `src_len`, `src` and `dst`, which turns it into a copy from any address to any
   address. Read `malloc` from the addon's GOT for the libc base, then follow
   libc's `environ` to the `APP_SLOT=` string on node's stack.
5. **Poison the environment.** Overwrite that string in place with
   `NODE_OPTIONS=--import=data:text/javascript,<js>`.
6. **Trigger.** `GET /api/stats` runs `node tools/stats.js` with `execSync`. The
   child inherits the modified environment and runs your JS, which prints
   `/flag.txt`. When the child fails, the 500 response shows its command line
   and stderr, which is how you can tell it is a node process that honors
   `NODE_OPTIONS`.

Reference solve: `solve/exploit.py`. Its offsets match the base images pinned
by digest in `docker/Dockerfile`.

The live site also had HTML comments that sent automated scanners after routes
that don't exist. They have been removed from this copy.

## Running it

    make run        # http://localhost:1337/ with a placeholder flag (-e FLAG=... overrides)
    HOST=127.0.0.1 PORT=1337 python3 solve/exploit.py
    make dbg        # unstripped addon with CANON_DEBUG layout dumps, on :1338

Restart the container after a solve. The poisoned environment lasts as long as
the node process.
