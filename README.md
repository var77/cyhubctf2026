# CyHub CTF 2026

Challenges from CyHub CTF 2026, with source, build files and reference solves.

| Challenge | Category | Difficulty | In short |
|---|---|---|---|
| [pacman](pacman/) | pwn | hard | Use-after-free and a PAC signing oracle in an aarch64 maze game |
| [bnakapwn](bnakapwn/) | pwn (native) | hard | Heap overflow in a Node.js native JSON parser, leaked through an exposed `.git`, turned into RCE via `NODE_OPTIONS` |
| [gushak](gushak/) | misc / rev | medium | Dump a model one bit at a time, then brute-force the flag out of a tiny integer MLP |
| [facecontrol](facecontrol/) | web / ai | medium | Talk an LLM agent into command injection through its file-reading tool |
| [supportjs](supportjs/) | ios / pwn | hard | Stored XSS in an iOS chat app, chained into a QuickJS N-day (CVE-2025-62494) |

Each directory has a README with the solve chain, `description.md` with the
text players saw, and a reference solver in `solve/`. Every service listens on
port 1337 inside its container and builds with `make`. Server images are
`linux/amd64`.
