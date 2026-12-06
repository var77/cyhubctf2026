# Cyhub Support -- iOS client

The customer-support chat client. One instance runs in **agent mode** on a
reader device (an iOS Simulator, "vphone") as the support bot; the flag lives
only in that device's Keychain and is reachable solely by executing code inside
this app. See `../solve/NOTES.md` and `../solve/app_notes.md` for the exploit.

## The vulnerability (by design)

1. Chat bubbles render in a `WKWebView`. The `animate-text` interactive card
   drops the sender's `text` into the card HTML **unsanitized** -> stored XSS
   (`CardRenderer.swift`, look for `animate-target`).
2. When the card animates it posts a script to the native bridge
   `window.webkit.messageHandlers.sjbridge`, which runs it through the
   sandboxed QuickJS engine (`sj_eval_interactive`) and returns the completion
   value to JS (`EngineBridge.swift`). The bridge trusts its caller.
3. The XSS posts the QuickJS exploit (CVE-2025-62494) to that same bridge,
   which runs it, `GetFlag` reads the Keychain flag, and the result flows back
   to the page where the XSS `fetch()`es it out.

## Layout

```
app/
  project.yml                         xcodegen spec (QuickJS compiled into the app target)
  CyhubSupport/
    Info.plist                        ATS (arbitrary loads in web content), server URL default, scene manifest
    Bridge/
      sj_prefix.h                     CONFIG_VERSION + _GNU_SOURCE for the QuickJS C sources
      CyhubSupport-Bridging-Header.h  exposes sj_eval_interactive / FlagStore to Swift
      FlagStore.h / FlagStore.m       Keychain flag store + sj_host_get_flag() override
    Sources/
      AppConfig.swift                 launch config (env / launch args / Info.plist)
      ApiClient.swift                 chat server client
      CardRenderer.swift              bubble/card HTML  <-- the stored XSS lives here
      ChatTheme.swift                 shared chat UI design system
      EngineBridge.swift              WKScriptMessageHandlerWithReply -> QuickJS  <-- the bridge
      AgentViewController.swift       agent reader-bot mode (render-once + queue fallback)
      UserViewController.swift        user chat mode (sign-in, chat, composer)
      SupportInboxViewController.swift support inbox (flag + live card preview)
      AppDelegate.swift               app entry point (UIScene lifecycle)
      SceneDelegate.swift             builds the window; routes to agent/user by launch mode
  build_ipa.sh                      Release iphoneos handout IPA builder
  vphone.entitlements               Keychain entitlement used only for the IPA sign
```

The QuickJS 2025-04-26 engine (`../quickjs/{quickjs,libregexp,libunicode,cutils,dtoa,sj_arena,sj_engine}.c`)
is compiled **directly into the app target**, plain **arm64** (never arm64e, no
pointer authentication), so its C-function pointers stay forgeable. `GetFlag`
stays in the binary (`__attribute__((used))`) and is not stripped.

## Build

Requires Xcode 27.2 and `xcodegen` (`brew install xcodegen`).

```sh
cd supportjs/app
xcodegen generate            # regenerate CyhubSupport.xcodeproj from project.yml
xcodebuild -project CyhubSupport.xcodeproj -scheme CyhubSupport \
           -sdk iphonesimulator -arch arm64 -configuration Debug \
           -derivedDataPath build ENABLE_DEBUG_DYLIB=NO build
```

`ENABLE_DEBUG_DYLIB=NO` keeps the engine in a single Mach-O (otherwise Xcode 27
splits debuggable code into `CyhubSupport.debug.dylib`; the exploit works either
way since `GetFlag` and `js_parseInt` share one image, but a single binary is
cleaner to hand off and to measure).

Verify the build constraints:

```sh
APP=build/Build/Products/Debug-iphonesimulator/CyhubSupport.app/CyhubSupport
lipo -archs "$APP"                                   # -> arm64  (never arm64e)
nm "$APP" | grep -E '_GetFlag$|_js_parseInt$'        # both present -> DELTA source
```

### Handout IPA (Release iphoneos)

The device handout is built and packaged in one step; it bakes the deployed
server URL, compiles Release (NDEBUG, no debug info), ad-hoc signs with the
Keychain entitlement, and prints the `DELTA` to bake into
`solve/exploit_ios.js`:

```sh
cd supportjs/app
./build_ipa.sh https://chall.example.ctf      # -> ../dist/CyhubSupport.ipa
```

## Run (agent / reader bot)

The reader bot launches the app via `xcrun simctl launch`, passing the launch
contract as child env vars:

```sh
SIM=<booted iOS 27 simulator udid>
xcrun simctl install "$SIM" build/Build/Products/Debug-iphonesimulator/CyhubSupport.app

SIMCTL_CHILD_SUPPORT_MODE=agent \
SIMCTL_CHILD_SERVER_URL=http://127.0.0.1:1337 \
SIMCTL_CHILD_AGENT_TOKEN=<AGENT_TOKEN> \
SIMCTL_CHILD_FLAG='cyhub{...}' \
SIMCTL_CHILD_SUPPORT_TARGET_CONV=<convId> \
SIMCTL_CHILD_SUPPORT_TARGET_MSG=<messageId> \
xcrun simctl launch "$SIM" com.cyhub.support
```

On launch the app provisions `FLAG` into the Keychain, fetches
`GET {SERVER_URL}/api/agent/conversation/{conv}` with `x-agent-token`, renders
the target `animate-text` card in the WebView (triggering the exploit if the
card is malicious), and stays alive. The bot kills the process and calls
`/api/agent/viewed` itself. If `SUPPORT_TARGET_CONV` is unset the app falls back
to a self-driven queue loop (poll `/api/agent/queue`, render, mark viewed).

On a **CoreDevice virtual iPhone ("vphone")** the same contract is passed with
`xcrun devicectl device process launch --environment-variables '{...}'`; use
`../bot/reader_vphone.sh` rather than the simctl commands above.

Config keys (env, then `-Key value` launch args, then Info.plist):
`SUPPORT_MODE`/`CYHUB_MODE`, `SERVER_URL`/`CYHUB_SERVER` (Info.plist
`CyhubServerURL`), `AGENT_TOKEN`, `FLAG`, `SUPPORT_TARGET_CONV`,
`SUPPORT_TARGET_MSG`. Default mode is `user`; default server
`http://127.0.0.1:1337`.

## Run (user)

Launch with no `SUPPORT_MODE` (or `SUPPORT_MODE=user`) for the normal chat
client: sign in / create an account, view the conversation in a chat-style
thread, and compose a text message. Tap **+** to switch the composer to
`animate-text` card mode (an **Animate** chip appears); sending a card whose
text is the XSS is how an attacker delivers the exploit to the support agent.

## Run (support inbox, manual)

For a hand-driven end-to-end test, log in with the server's support credentials
(printed once at boot: `[support] login ready — username="support_…"
password="…"`; override with `SUPPORT_USER`/`SUPPORT_PASSWORD`). Type that
username + password on the login screen. The app calls `GET /api/me`; role
`support` opens the **support inbox** (`SupportInboxViewController`), role
`user` opens the normal compose view.

The inbox:
- **Flag input:** type a flag and tap *Set flag* -> written straight to the
  Keychain `GetFlag` reads (`FlagStoreProvision`); no server call, the flag never
  leaves the device. (A `FLAG` launch env is still honored and provisions on
  open via the same code path.)
- **Conversations & replies:** *Choose* lists players' conversations (unread
  count + last-message preview); the transcript refreshes every ~4 s. Type a
  reply and send — it is appended as a support text message and the player's
  client shows it on its next poll. The reader bot and manual replies coexist.
- **Live queue:** polls `GET /api/agent/queue` with the support **login bearer**
  token, renders each interactive card's text through the same
  `CardRenderer` + `sjbridge` WebView path as agent mode (one card per load for
  crash isolation), then `POST /api/agent/viewed {status:"rendered"}`. A log
  pane shows what it rendered.

Optional headless auto-login for smoke tests (manual typing still works when
absent): launch with `LOGIN_USER` + `LOGIN_PASS` (and optionally `FLAG`), e.g.

```sh
SIMCTL_CHILD_SERVER_URL=http://127.0.0.1:1337 \
SIMCTL_CHILD_LOGIN_USER=support SIMCTL_CHILD_LOGIN_PASS='…' \
SIMCTL_CHILD_FLAG='cyhub{…}' \
xcrun simctl launch "$SIM" com.cyhub.support
```

## Notes

- **ATS:** `NSAllowsArbitraryLoadsInWebContent` lets the exploit's exfil
  `fetch()` leave the WebView; players should prefer HTTPS exfil endpoints.
  `NSAllowsLocalNetworking` lets the app reach the chat server over local HTTP.
- **Signing / Keychain:** the build uses Xcode's default **ad-hoc** simulator
  signing (`CODE_SIGN_IDENTITY = "-"`), which needs no developer identity. This
  matters: an *unsigned* app (`CODE_SIGNING_ALLOWED=NO`) has no Keychain access
  group, so `SecItemAdd` fails with `errSecMissingEntitlement (-34018)` and the
  flag never provisions. Conversely, do **not** add a custom
  `keychain-access-groups`/`application-identifier` entitlements file: the
  Simulator rejects an ad-hoc app that claims those restricted entitlements and
  the app fails to launch (`<invalid>`). Default ad-hoc signing with no custom
  entitlements is exactly right -- the Simulator grants the signed app a default
  Keychain access group.
- **Scene lifecycle:** iOS 27 fatally requires UIScene adoption, so the app
  ships a scene manifest + `SceneDelegate` (not the legacy app-delegate window).
