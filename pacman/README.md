# PAC-MAN

**pwn, hard.** An ASCII maze game for aarch64 that signs its function pointers
with ARMv8.3 pointer authentication. It runs under `qemu-aarch64 -cpu max`, and
every connection gets a fresh process with new PAC keys and a random layout.
The flag is in `/flag.txt`.

Handout: the stripped binary plus the exact qemu, loader and libc the server
used (`make artifacts` builds `dist/pacman.tar.gz`). The source is in
`src/main.c`.

## Chain

1. **Use-after-free.** `import` runs in a background thread. It calls
   `reset_game_state()`, which frees `current_player` but leaves the pointer
   set, and the import's `game_state` is allocated in the same chunk. The main
   loop still serves `info` and `name` through the stale pointer, so the player
   name now overlaps `gs->filename` (bytes 0x00-0x18) and `gs->load`
   (0x18-0x20). The import sleeps 2 seconds between steps, which gives three
   windows to read and write it.
2. **PIE leak.** In the first window, `info` prints `gs->load`, a signed pointer
   to `import_game_impl`. Strip the PAC bits to get the PIE base.
3. **Signing oracle.** `cache_loader()` strips `gs->load` instead of
   authenticating it, then signs it again with a modifier hashed from
   `gs->filename`. Before it runs, use `name` to write `/flag.txt` and the raw
   address of `read_file`. After it runs, `info` gives you `read_file` signed
   correctly for `/flag.txt`.
4. **Read the flag.** Start a second import and plant the same filename and the
   signed pointer in its first window. The loader call authenticates, runs
   `read_file("/flag.txt")`, fails to parse the result as a maze and prints
   `bad maze format:` followed by the flag.

Reference solve: `solve/solve.py`.

## Running it

    make run         # cross-compiles in a builder container, serves on :1337
    HOST=127.0.0.1 PORT=1337 python3 solve/solve.py

The container takes the flag from `-e FLAG=...` and uses a placeholder
otherwise.
