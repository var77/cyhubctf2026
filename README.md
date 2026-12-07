# CyHub CTF 2026

Challenges from CyHub CTF 2026, with source, build files and reference solves.

## Play without spoilers

Everything after this section is a spoiler, and so is almost every file in the
challenge folders. To play a challenge the way it ran during the CTF, read its
`description.md` (the text players saw), start it with the commands below and
work only with the handout and the running service. Don't open the source,
Dockerfiles, Makefiles, READMEs or `solve/`.

You need Docker. Every service listens on `localhost:1337`, so run one at a
time. Build quietly, because the build logs list the files that go into each
image:

    export BUILDKIT_PROGRESS=quiet    # and always run make with -s

### pacman (pwn)

Handout: `dist/pacman/`, the stripped binary with the qemu, loader and libc the
server ran.

    cd pacman
    make -s run          # builds dist/pacman/ and serves it on :1337 (Ctrl-C to stop)
    nc localhost 1337

### bnakapwn (pwn)

No handout, only the website.

    cd bnakapwn
    make -s run          # http://localhost:1337/, run it again for a clean restart

### gushak (misc / rev)

Handout: `dist/gushak/ognir`.

    cd gushak
    make -s handout
    make -s run
    nc localhost 1337

### facecontrol (web / ai)

No handout, only the website. The bouncer runs on DeepSeek, so you need a
DeepSeek API key.

    cd facecontrol
    make -s run DEEPSEEK_API_TOKEN=sk-...    # http://localhost:1337/

### supportjs (ios / pwn)

Handout: `dist/CyhubSupport.ipa`. You need a Mac with Xcode and `xcodegen`, and
a vphone (CoreDevice virtual iPhone) for the support bot. Use a host address
the vphone can reach.

    cd supportjs
    make -s run AGENT_TOKEN=secret                           # chat server on :1337
    app/build_ipa.sh http://<host-ip>:1337 | grep -v DELTA   # builds the IPA
    SERVER_URL=http://<host-ip>:1337 AGENT_TOKEN=secret FLAG='cyhub{test}' \
      DEVICE=<vphone udid> APP_PATH=dist/Payload/CyhubSupport.app \
      bot/reader_vphone.sh                                   # the support bot

During the CTF the server address wasn't published. It was only inside the IPA.

## Challenges (spoilers)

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
