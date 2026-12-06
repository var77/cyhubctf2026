# Cyhub Support — reader bot

The "support agent" is the Cyhub Support iOS client running in **agent mode** in
an iOS Simulator on an Apple-silicon macOS host. `reader.sh` drives it: it pulls
the server's render queue and, for each pending interactive card, launches a
fresh app process aimed at that one conversation, gives it a render/exfil
window, kills it, and marks the card viewed. A malicious card's XSS delivers the
QuickJS exploit that calls `GetFlag` (reading the flag from this device's
Keychain) and exfiltrates it to the player's server — the intended solution.

One fresh process per card means a failed exploit only crashes that short-lived
process; the next card is unaffected. The render queue carries **only
interactive cards** — plain text messages stay in the conversation (answer them
from the manual support inbox's reply UI).

## Why a Mac host and not Docker

The client is a native iOS app. It cannot run in the linux/amd64 server
container. The chat server is dockerized (see `../docker/Dockerfile`); the
reader runs separately on a Mac.

## SECURITY — read this

The iOS Simulator is **not** a sandbox. A Simulator app is an ordinary macOS
process running as your user; code execution in the app is code execution as
that user on the host. Therefore:

- Run the reader **only inside a throwaway macOS VM** (e.g. Tart on Apple
  silicon) built from a clean snapshot, holding no credentials or other
  challenge material. Restore the snapshot periodically and after anything odd.
- Put the VM on a network that can reach **only** the internet (players need
  egress for exfil) and the chat server. Not CTFd, not Docker hosts, not
  organizer machines. With NAT the VM can usually reach the host — block that
  with the host firewall or run nothing sensitive on the host.
- Apple's license allows at most 2 macOS VMs per Mac, which caps parallelism.
- One reader = one serial queue. The server rate-limits cards per user; keep it.

## One-time host setup

1. Install Xcode + an iOS Simulator runtime. Boot a device:

       xcrun simctl boot "iPhone 16"      # or a specific UDID
       open -a Simulator

2. Build the app for the arm64 Simulator and note the `.app` path and bundle id
   (see `../app`). The handed-out `.app` must be the exact one the bot runs.

3. The flag and the agent token are provisioned at launch via env (below), never
   baked into the handout `.app`. Players get an app with no flag and no agent
   credential, so they cannot run agent mode or read the flag directly.

## Run

    export SERVER_URL=http://<chat-server-host>:1337
    export AGENT_TOKEN=<same value the server container was given>
    export FLAG='cyhub{...}'                 # static; provisioned into the Keychain
    export APP_PATH=/path/to/Cyhub Support.app
    export BUNDLE_ID=com.cyhub.support        # match the built app
    export SIM_UDID=booted                    # or a specific device UDID
    ./reader.sh

Tunables (env): `RENDER_SECS` (per-card window, default 20), `POLL_SECS`
(idle poll, default 3), `HYGIENE_EVERY` (full app-data wipe every N cards,
default 25).

## CoreDevice ("vphone") reader

If the agent is a connected virtual iPhone (CoreDevice) instead of a Simulator,
use `reader_vphone.sh`; it drives the same app through `devicectl`. The app
runs inside the device VM and receives the launch contract through
`devicectl --environment-variables`.

    export SERVER_URL=https://chall.example.ctf
    export AGENT_TOKEN=<same secret as the server>
    export FLAG='cyhub{...}'
    export DEVICE=<CoreDevice UDID>             # xcrun devicectl list devices
    export APP_PATH=/path/to/dist/Payload/CyhubSupport.app   # optional install
    ./reader_vphone.sh

Build that `.app` with `app/build_ipa.sh` (iphoneos **Release**, ad-hoc signed
with the Keychain entitlement). It is the exact app inside the handed-out IPA,
so the reference solver's `DELTA` matches the bot's binary. Each card is a fresh
`--terminate-existing` launch, so cards stay serialized and a crashing exploit
only loses that launch.
