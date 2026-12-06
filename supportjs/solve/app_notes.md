# supportjs — app-build exploit constants

`solve/exploit_app.js` is `solve/exploit.js` re-baked against the **iOS
Simulator app build** (`app/`, arm64, Debug, `ENABLE_DEBUG_DYLIB=NO`). Same
CVE-2025-62494 chain; the exploit now **leaks the arena base at runtime**
(Stage 0 in `NOTES.md`), so only a handful of *relative* offsets and the
per-binary TEXT `DELTA` are baked. `solve/exploit_ios.js` is the same payload
with the **Release iphoneos** build's `DELTA` — that is the binary inside the
handout IPA built by `app/build_ipa.sh`, i.e. the one the reader runs.

## Constants

All heap addresses are `anchor − constant`, where `anchor` is the address of an
oversized BigInt recovered by the leak. Only these constants are baked:

| constant | debug harness | app (release layout) |
|----------|---------------|----------------------|
| `CTRL_DATA    = anchor −` | `0x1cac0` | `0x1cac0` |
| `VICTIM_VALS  = anchor −` | `0x143f0` | `0x143f0` |
| `MASTER_DATA  = anchor −` | `0x100e0` | `0x100e0` |
| `PARSEINT_OBJ = anchor −` | `0x3f040` | `0x3f5b0` |
| `DELTA = &GetFlag − &js_parseInt` | `0x23c24` | `0x12250` (Debug Simulator), `0xa68c` (Release iphoneos — shipped IPA) |

Every literal is fixed-width (16 hex digits), so re-baking never changes the
script text (and therefore never moves the layout again).

### Why three offsets are identical and one differs by `0x570`

The debug harness registers `addrof`/`dbg_read`/`dbg_write` on the global object
after `JS_NewContext` but before `JS_Eval`. That shifts every *script*
allocation uniformly by **+0x570** relative to a no-helper build. `anchor`,
`ctrl`, `victim` and `master` are all script allocations, so their differences
cancel the shift. `parseInt`'s `JSObject` is allocated during `JS_NewContext`,
*before* the helpers, so it is unshifted — its anchor-relative offset differs by
exactly `+0x570` between the dev harness and the app/release layout.

The release harness has no helpers and therefore matches the app. That the
layout is insensitive to optimization was verified directly: an `-O0` build
(the Xcode Debug level) and the `-O2` dev build produce **byte-for-byte
identical** addresses.

## How the constants were measured (reproducible)

1. **`DELTA` — from the app binary.** `app/build_ipa.sh` prints this for the
   Release device build automatically. By hand:
   ```sh
   # Simulator (Debug) payload: solve/exploit_app.js
   APP=app/build/Build/Products/Debug-iphonesimulator/CyhubSupport.app/CyhubSupport
   nm "$APP" | grep -E '_GetFlag$|_js_parseInt$'
   #  _GetFlag     = 0x1000bb830
   #  _js_parseInt = 0x1000a95e0   ->  DELTA = 0x12250

   # Release iphoneos payload: solve/exploit_ios.js (shipped IPA)
   APP=app/build_release/Build/Products/Release-iphoneos/CyhubSupport.app/CyhubSupport
   nm "$APP" | grep -E '_GetFlag$|_js_parseInt$'
   #  _GetFlag     = 0x10006a830
   #  _js_parseInt = 0x1000601a4   ->  DELTA = 0xa68c
   ```
   Re-measure after every rebuild (the symbol table is intentionally kept in the
   handout; see `app/build_ipa.sh` / `project.yml`).

2. **`anchor` / `CTRL_DATA` / `VICTIM_VALS` / `MASTER_DATA` — from a no-helper
   arena trace.** `measure/arena_trace.c` is a copy of `quickjs/sj_arena.c` with
   an allocation trace (gated on `$SJ_TRACE`); `measure/sj_measure` links it
   with the real engine sources **without** `SJ_DEBUG_HELPERS`, so its heap
   layout equals the app's. Running `exploit.js` through it prints, in order:
   ```
   malloc  size=4096  -> 0x12000002c730      # ctrl backing      = CTRL_DATA
   realloc size=17056 -> 0x120000034e00      # victim values[]   = VICTIM_VALS
   malloc  size=65536 -> 0x120000039110      # master backing    = MASTER_DATA
   malloc  size=25016 -> 0x1200000491f0      # anchorVal         = anchor
   ```
   The `25016` allocation is `1n << BigInt(200000)` (the oversized anchor
   BigInt); it immediately follows `master`. Deltas are `target − anchor`.
   (The run may crash *after* the leak if the payload's baked `DELTA` is not
   this harness build's — all four allocations above are already printed by
   then, so the trace is still valid.)
   Build + run:
   ```sh
   cd supportjs
   clang -O2 -fno-strict-aliasing -DCONFIG_VERSION='"2025-04-26"' -D_GNU_SOURCE -arch arm64 \
     -I quickjs quickjs/quickjs.c quickjs/libregexp.c quickjs/libunicode.c \
     quickjs/cutils.c quickjs/dtoa.c quickjs/sj_engine.c \
     solve/measure/arena_trace.c quickjs/harness.c -o solve/measure/sj_measure -lm -lpthread
   SJ_TRACE=1 FLAG='CYHUB{...}' solve/measure/sj_measure solve/exploit.js 2>trace.txt
   ```

3. **`PARSEINT_OBJ`** — engine-init (before the helpers), so it is
   `0x120000009c40` in both the dev harness and the app; only its offset from
   `anchor` changes (`−0x3f040` debug, `−0x3f5b0` app).

## Validation

`solve/exploit_app.js` (app constants) runs through the **release** harness
`quickjs/sj_harness` — same no-helper layout as the app — and prints the flag:

```sh
# sj_harness's own DELTA is 0x1a7bc; swap it in for the harness run. Same digit
# count => layout unchanged.
sed 's/0x0000000000012250n/0x000000000001a7bcn/' solve/exploit_app.js > /tmp/x.js
FLAG='CYHUB{...}' quickjs/sj_harness /tmp/x.js        # -> prints the flag

# Same check for the Release iphoneos payload (the shipped one).
sed 's/0x000000000000a68cn/0x000000000001a7bcn/' solve/exploit_ios.js > /tmp/y.js
FLAG='CYHUB{...}' quickjs/sj_harness /tmp/y.js        # -> prints the flag
```

## Random-base validation

To prove the payload no longer depends on the fixed mapping, build a harness
whose arena always `mmap(NULL)`s instead of requesting `SJ_FIXED_BASE` (e.g.
copy `sj_arena.c` and replace the `MAP_FIXED` mmap with a `NULL` mmap). Run the
release-layout payload with that build's freshly measured `DELTA`. It returns
the flag on every run while the arena lands at a different random base
(`fixed_ok=0`, e.g. `0x1052f8000`, `0x107bbc000`, `0x105004000`).

## On-device validation (real vphone)

Validated on the CoreDevice virtual iPhone (`iPhone99,11`, arm64), first with
the Debug app and then with the clean **Release** IPA:

- the arena was mapped at a kernel-chosen base (`~0xb54d…`), **not** the fixed
  `0x120000000000` — the device refuses the fixed slot, and the leak handled it;
- a safe probe recovered `&js_parseInt` from the device (`0x102acffcc`, slide
  `0x2a24000`) before the hijack;
- the full chain returned the Keychain flag, e.g.
  `CYHUB{release_vphone_ok}`, through the WKWebView→QuickJS bridge with agent
  mode (`SUPPORT_MODE=agent`, `AGENT_TOKEN`, `FLAG`, target conv/msg).

The shipped `.app`/IPA is built by `app/build_ipa.sh` (iphoneos **Release**,
ad-hoc signed with the Keychain entitlement). The reader bot must run that
exact app so its `DELTA` matches `exploit_ios.js`.
