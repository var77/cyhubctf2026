# Cyhub Support

**ios / pwn, hard.** An iOS customer-support chat app. Players got only
`CyhubSupport.ipa` (arm64, for a virtual iPhone). You register, chat with
support and can send "interactive cards". A support bot runs the same app and
previews every card. The flag is in the bot device's Keychain. Flag format
`cyhub{...}`.

## Chain

1. **Find the server.** There is no web client and the URL wasn't published.
   The chat server's address is `CyhubServerURL` in the app's `Info.plist`, and
   the API is in the binary.
2. **Stored XSS.** `animate-text` cards render in a `WKWebView`, and
   `CardRenderer` puts the card text into the HTML unescaped. Your HTML runs in
   the bot's app when it previews the card.
3. **Native bridge.** The card page can post scripts to the `sjbridge` message
   handler, which runs them in an embedded QuickJS and hands the completion
   value back to the page. `WeakRef` exists but `Float16Array` and
   `RegExp.escape` don't, which pins the engine to QuickJS 2025-04-26.
4. **CVE-2025-62494.** For `var s; s += o`, QuickJS's `OP_add_loc` checks that
   `s` is a string before calling `o.valueOf()`. If `valueOf` reassigns `s`,
   `JS_ConcatStringInPlace` treats the new value as a `JSString*`.
5. **Heap leak.** Aim the confusion at a fresh BigInt. Its header looks like a
   string header, so the in-place concat bumps its limb count, and reading the
   BigInt then walks past its allocation. Scanning the leaked words for a known
   pattern gives a heap address.
6. **Read and write.** Use a fake string header inside a `Uint8Array` to get a
   forward write, plant a fake object pointer, and forge a `BigUint64Array` for
   arbitrary reads. Reading `parseInt`'s C function pointer defeats ASLR for the
   app binary.
7. **Call GetFlag.** The binary contains `GetFlag`, a QuickJS C function that
   reads the flag from the Keychain but is never exposed to JS. The app is plain
   arm64 (no PAC) and keeps its symbols. Forge a C function object pointing at
   `&js_parseInt + DELTA`, where `DELTA = GetFlag - js_parseInt`, and call it.
8. **Exfiltrate.** The script's completion value is the flag. The bridge returns
   it to the page and the XSS `fetch()`es it to your server.

`solve/NOTES.md` covers the exploit in detail. The QuickJS payloads are
`solve/exploit_ios.js` (the shipped IPA), `solve/exploit_app.js` (a Debug
Simulator build) and `solve/exploit.js` (the `quickjs/` debug harness). They
differ only in build-specific offsets such as `DELTA`.

## Running it

The IPA is build output and isn't checked in.

- **Server** (Docker): `make run AGENT_TOKEN=<secret>` serves the API on :1337.
  `make logs` shows the support account's login.
- **App:** `app/build_ipa.sh <server URL>` builds the Release IPA and prints its
  `DELTA`. See `app/README.md`.
- **Bot:** `bot/reader_vphone.sh` (virtual iPhone) or `bot/reader.sh`
  (Simulator). Code execution in the app is code execution on the host, so run
  it in a throwaway macOS VM. See `bot/README.md`.

To try payloads without a device, use the engine harness:

    make -C quickjs dbg
    FLAG='cyhub{test}' quickjs/sj_harness_dbg solve/exploit.js

If your harness build differs from the author's, take `DELTA` from
`nm quickjs/sj_harness_dbg | grep -E '_GetFlag$|_js_parseInt$'`.
