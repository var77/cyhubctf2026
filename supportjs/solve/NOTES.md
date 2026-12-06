# supportjs — exploit notes

## Engine under attack

- QuickJS **2025-04-26**, compiled directly into the app (no separate
  framework), plain **arm64** (no arm64e / no pointer authentication), so
  QuickJS C-function pointers are forgeable.
- Standard intrinsics only; `quickjs-libc` (`std`/`os`) is **not** linked, so
  there is no file/exec surface. Confirmed from JS: `std`, `os`, `print`,
  `require` are all `undefined`.
- Each interactive message runs in a fresh `JSRuntime` on a fresh deterministic
  arena (`sj_arena.c`). Heap layout is therefore identical on the author's Mac,
  the dev harness, and the deployed reader — the exploit does not depend on the
  host allocator.

### Version fingerprint (players identify the N-day from JS alone)

    typeof WeakRef               === "function"   // present in 2025-04-26
    typeof FinalizationRegistry  === "function"
    typeof Float16Array          === "undefined"  // added only in 2025-09-13
    typeof RegExp.escape         === "undefined"

2025-09-13 is the fixed release, so those last two being absent pins the build
to the vulnerable 2025-04-26.

## CVE-2025-62494 — type confusion in `localvar += x` (CONFIRMED)

Root cause (interpreter `OP_add_loc`, quickjs.c ~line 18002): the fast path for
`localvar += x` checks that the local holds a string **before** coercing `x`.
Coercing `x` runs attacker JS (`valueOf`), which reassigns the local to a
non-string. The engine then calls
`JS_ConcatStringInPlace(ctx, JS_VALUE_GET_STRING(*pv), op2)` on the **new**
value, reinterpreting it as a `JSString*`.

### Trigger requirements (both matter)

1. Destination must be a **`var`**, not `let`. `let` emits TDZ `_check`
   opcodes (`get_loc_check`/`put_loc_check`) that don't match the `add_loc`
   peephole (quickjs.c ~line 33025), so the fast path — and the bug — never
   fire. With `var` it does.
2. The `valueOf` callback reassigns the captured local. QuickJS keeps a captured
   local in the frame's `var_buf` (accessed via `get_loc`/`put_loc`) and aliases
   it into the closure via a var_ref, so the callback's write lands on the exact
   slot `add_loc` re-reads.

### Proof

`solve/poc_trigger.js` sets the local to a float whose bits are
`0x4141414141414141`. Under a SIGSEGV handler the fault address is exactly
`0x4141414141414141` — the engine dereferenced our chosen pointer as a
`JSString*`. Reproduce:

    cd ../quickjs && make
    ./sj_harness ../solve/poc_trigger.js      # exits 139 (SIGSEGV)

### Primitive

`JS_ConcatStringInPlace` (quickjs.c ~line 4099) on the confused `p1`:

- reads `p1->header.ref_count` (must be 1), `p1->is_wide_char`, `p1->len` from
  the victim's memory, then
- `memcpy(p1->u.str8 + p1->len, op2->str8, op2->len)` and `p1->len += op2->len`.

So pointing the confused value at a controlled buffer (shape a victim object
whose first bytes read as `ref_count==1`, a chosen `len`, `is_wide_char==0`)
yields a **controlled relative write** of attacker bytes (the right-hand
string's contents) at `victim + offset(u.str8) + len`.

## Exploit plan to GetFlag (device-independent, ASLR-aware)

1. **Heap-base leak** from the same type confusion: use a freshly allocated
   `BigInt` as the "string" so the in-place concat corrupts its limb count,
   turning later BigInt reads into an out-of-bounds heap read; recover a real
   heap pointer (see Stage 0 below). No fixed mapping is assumed.
2. **Controlled write** with a fake `JSString` header in a buffer whose address
   is now *derived* from the leaked pointer.
3. **Fakeobj** from the write; forge a `BigUint64Array` for arbitrary reads.
4. Leak a built-in C-function object's `JSCFunction*` → defeat TEXT ASLR
   (QuickJS + `GetFlag` share one image, one slide).
5. Overwrite/forge a C-function object's `.u.cfunc.c_function` to point at
   **`GetFlag`** and call it. `GetFlag` has the exact
   `JSCFunction(ctx, this, argc, argv)` ABI, so the hijacked call is
   well-formed and returns the flag as a JS string.
6. The script's completion value (the flag) is returned by
   `sj_eval_interactive` back through the WKWebView bridge; the XSS stage then
   `fetch()`es it to the attacker's server.

## Full chain — CONFIRMED working (`solve/exploit.js`)

`solve/exploit.js` runs the whole chain off the single CVE and returns the flag
as its completion value (which the XSS stage fetch()es out). It works whether
the arena lands at the fixed base or at a kernel-chosen address.

### Stage 0 — heap-base info leak (no fixed mapping)

A `JSBigInt` begins `{ int32 ref_count; uint32 len; limbs[] }` — the same
first 8 bytes as a `JSString` header (`ref_count`, then `len:31 | is_wide:1`).
Treating a real `BigInt` as the confused string therefore reaches
`JS_ConcatStringInPlace` with attacker-chosen header fields:

- Inside `valueOf`, create a **fresh** BigInt: `sh = BigInt(1023)` (opaque, so
  it is not constant-folded), `big = 1n << sh`. The shift gives `len = 17`
  limbs and `ref_count = 1`.
- Return a 108-byte RHS string. Check:
  `usable(=round16(8+17*8)=144) >= 16 + 17 + 108 + 1 = 144` → in-place concat
  succeeds. It writes the 108 bytes *inside* the BigInt allocation and executes
  `p1->len += 108`, so `big->len` becomes **125 limbs** while the allocation
  holds 17.
- Reading the BigInt afterwards (`big >> 64*k & MASK`) makes QuickJS walk ~1 KiB
  past the allocation and exposes raw arena bytes as limbs.
- To make the window predictable, 128 drain BigInts empty the 144-byte size
  class first (so the leak BigInt is a **bump** allocation, with the following
  allocations physically after it), then an object-element array of 2000
  entries is allocated right after it. Its values storage contains
  `[&anchorVal, JS_TAG_BIG_INT, &anchorVal, ...]`; scanning the leaked limbs
  for that signature recovers `&anchorVal`.
- `anchorVal` is itself an oversized BigInt (`1n << BigInt(200000)`, ~25 KiB),
  i.e. a bump allocation, so its address moves by the same slide as the other
  bump allocations and the anchor-relative offsets below stay constant.

### Stages 1–4

1. **Write primitive.** `localvar += o` with `o.valueOf` reassigning the local
   to a float whose bits are a chosen pointer `A`. `JS_ConcatStringInPlace`
   then treats `A` as a `JSString*` and `memcpy`s the right-hand string's bytes
   to `A + 16 + len`, gated by `*(A)==1` (ref_count), `*(A+4)` (len,
   is_wide=0) and `js_malloc_usable_size(A)`. We aim it by pointing `A` inside a
   controlled `Uint8Array` (`ctrl`) where we plant a fake header: a huge
   usable-size lie at `A-16`, `ref_count=1` at `A`, and `len = T-(A+16)` at
   `A+4`. Result: **controlled write of controlled bytes to any T above ctrl.**
   (`victim` is grown past 1024 entries so its final values buffer is an
   oversized bump allocation and is guaranteed to sit above `ctrl` — the write
   is forward-only.)
2. **Fakeobj.** The write plants a 16-byte `JSValue {ptr, tag=JS_TAG_OBJECT}`
   into a fast array's values storage; reading that element yields a reference
   to an object at `ptr` of our choosing (objects crafted inside `master`).
3. **Defeat TEXT ASLR.** Forge a `BigUint64Array` (class 29) in `master`
   (`class_id`@6, `count`@64, data ptr@56), fakeobj it, and read
   `parseInt`'s `c_function` (`&js_parseInt`, TEXT) at `PARSEINT_OBJ+56`, plus
   its `realm` (`JSContext*`) at `+48`.
4. **Hijack + call.** Forge a `JS_CLASS_C_FUNCTION` object in `master`
   (`class_id=12`, `cproto=JS_CFUNC_generic`, `length=0`, `realm`, and
   `c_function = &GetFlag`), fakeobj it, and call it. `js_call_c_function`
   invokes `GetFlag(realm, this, 0, argv)`; no shape/prop needed.

### Per-build constants (anchor-relative, re-measured per build)

None of the heap addresses are baked any more; the exploit computes them from
the runtime-leaked `anchor`. What is baked are the *relative* offsets and the
build-specific TEXT delta:

| constant | debug harness | app (release layout) |
|---|---|---|
| `CTRL_DATA   = anchor −` | `0x1cac0` | `0x1cac0` |
| `VICTIM_VALS = anchor −` | `0x143f0` | `0x143f0` |
| `MASTER_DATA = anchor −` | `0x100e0` | `0x100e0` |
| `PARSEINT_OBJ= anchor −` | `0x3f040` | `0x3f5b0` |
| `DELTA = &GetFlag − &js_parseInt` | `0x23c24` | `0x12250` (Debug Simulator) / `0xa68c` (Release iphoneos — shipped IPA) |

- The three heap offsets are identical in both builds: `anchor` and the target
  buffers are all script allocations and the debug helpers shift every script
  allocation uniformly by `+0x570` (measured; also verified that the layout is
  identical at `-O0` and `-O2`, so the Xcode Debug app matches the release
  harness).
- `PARSEINT_OBJ` is allocated during `JS_NewContext`, *before* the helpers are
  registered, so it is unshifted; its anchor-relative offset therefore differs
  between the dev harness and the app by exactly `+0x570`.
- `DELTA` is still build-specific: **recompute from the shipped binary after
  every rebuild** — `nm <binary> | grep -E '_GetFlag$|_js_parseInt$'`.
  `app/build_ipa.sh` prints it for the Release handout. A stale DELTA lands the
  hijacked call mid-instruction and crashes.
- The shipped handout is the **Release iphoneos** build from
  `app/build_ipa.sh`; `solve/exploit_ios.js` bakes its `0xa68c`. The Simulator
  payload is `solve/exploit_app.js` (`0x12250`).
- Keep every baked literal fixed-width (16 hex digits); re-baking then never
  changes the script text, so the layout does not move again.

### Measurement

The dev harness exposes `addrof`/`dbg_read` (SJ_DEBUG_HELPERS), absent from the
app. The exploit never calls them during normal operation — the
`if (typeof addrof !== "undefined")` block is a drift self-check that throws the
correct anchor-relative deltas when the baked ones are wrong:

    cd ../quickjs && make dbg
    FLAG='CYHUB{...}' ./sj_harness_dbg ../solve/exploit.js   # prints the flag

For the app/release layout, run the same script through the traced, no-helper
arena (`solve/measure/sj_measure`, see `app_notes.md`) and read the addresses of:
`malloc 4096` (ctrl), the final `realloc 17056` (victim), `malloc 65536`
(master) and `malloc 25016` right after master (anchorVal). `parseInt` is the
fixed engine-init address `0x9c40`. Deltas are `target − anchor`.

Validate the payloads on the release harness by swapping only `DELTA`
(same digit count, layout unchanged):

    sed 's/0x0000000000012250n/0x000000000001a7bcn/' ../solve/exploit_app.js > /tmp/x.js
    FLAG='CYHUB{...}' ./sj_harness /tmp/x.js        # Simulator payload

    sed 's/0x000000000000a68cn/0x000000000001a7bcn/' ../solve/exploit_ios.js > /tmp/y.js
    FLAG='CYHUB{...}' ./sj_harness /tmp/y.js        # Release iphoneos payload

### Random-base proof

Build a harness whose arena always `mmap(NULL)`s (no `MAP_FIXED`), so every run
gets a different base, and run the release-layout payload (with that build's
`DELTA`). Confirmed: the flag is returned with `fixed_ok=0` at three distinct
random bases. This is the property the leak buys us.

The real device behaves the same way: on the vphone the arena came up at
`~0xb54d…` (the fixed slot is refused) and the chain still returned the
Keychain flag, including on the clean Release IPA. See `app_notes.md`.

