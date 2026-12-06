#!/usr/bin/env bash
# Cyhub Support — reader bot for a CoreDevice (virtual iPhone / "vphone").
#
# Drives the Cyhub Support iOS client on a connected virtual device via
# devicectl. For each pending interactive card it (re)launches the app in agent
# mode, pointed at that one conversation/message, with AGENT_TOKEN and FLAG in
# the environment. The app provisions FLAG into the device Keychain, renders the
# card (the XSS → QuickJS → GetFlag path), and the bot marks the card viewed.
#
# The flag lives only in this device's Keychain; the server never sees it. A
# crashing exploit only kills that one launch; the next card gets a fresh one.
#
# SECURITY: run this on a throwaway Apple-silicon host/VM that holds no secrets.
# The vphone needs outbound internet (players exfil to their own server) and
# reachability to the challenge server, and nothing else.
#
# Required env:
#   SERVER_URL   chat server base URL (e.g. https://chall.example.ctf)
#   AGENT_TOKEN  shared secret with the server
#   FLAG         value provisioned into the Keychain (CYHUB{...})
#   DEVICE       CoreDevice UDID (xcrun devicectl list devices)
# Optional:
#   APP_PATH     .app to install before starting (else the app must be installed)
#   BUNDLE_ID    default com.cyhub.support
#   RENDER_SECS  per-card render/exfil window (default 20)
#   POLL_SECS    idle poll interval (default 3)
#   HYGIENE_EVERY full reinstall every N cards (default 25; 0 disables)
set -euo pipefail

SERVER_URL=${SERVER_URL:-http://127.0.0.1:1337}
AGENT_TOKEN=${AGENT_TOKEN:?set AGENT_TOKEN (shared secret with the server)}
FLAG=${FLAG:?set FLAG (provisioned into the agent Keychain per launch)}
DEVICE=${DEVICE:?set DEVICE (CoreDevice UDID)}
APP_PATH=${APP_PATH:-}
BUNDLE_ID=${BUNDLE_ID:-com.cyhub.support}
RENDER_SECS=${RENDER_SECS:-20}
POLL_SECS=${POLL_SECS:-3}
HYGIENE_EVERY=${HYGIENE_EVERY:-25}

log() { printf '[reader-vphone %s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
agent_curl() { curl -fsS -H "x-agent-token: ${AGENT_TOKEN}" "$@"; }

# Pending interactive cards as "messageId<TAB>convId".
fetch_jobs() {
    agent_curl "${SERVER_URL}/api/agent/queue?limit=20" | /usr/bin/python3 -I -c '
import sys, json
for j in json.load(sys.stdin).get("jobs", []):
    if j.get("type") == "interactive":
        print("%s\t%s" % (j["messageId"], j["convId"]))'
}

mark_viewed() { # messageId status
    /usr/bin/python3 -I -c \
        'import json,sys; print(json.dumps({"messageId": sys.argv[1], "status": sys.argv[2]}))' \
        "$1" "$2" \
    | agent_curl -X POST -H 'content-type: application/json' --data-binary @- \
        "${SERVER_URL}/api/agent/viewed" >/dev/null || true
}

install_app() {
    [ -n "$APP_PATH" ] || return 0
    log "installing $APP_PATH (up to 120s)"
    if xcrun devicectl device --timeout 120 install app \
        --device "$DEVICE" "$APP_PATH" >/dev/null; then
        log "installed; entering queue loop"
    else
        log "install failed/timed out; continuing with the installed app"
    fi
}

launch_agent() { # conv msg
    local conv="$1" msg="$2" envjson
    envjson=$(/usr/bin/python3 -I -c '
import json, sys
print(json.dumps({
    "SUPPORT_MODE": "agent",
    "SERVER_URL": sys.argv[1],
    "AGENT_TOKEN": sys.argv[2],
    "FLAG": sys.argv[3],
    "SUPPORT_TARGET_CONV": sys.argv[4],
    "SUPPORT_TARGET_MSG": sys.argv[5],
}))' "$SERVER_URL" "$AGENT_TOKEN" "$FLAG" "$conv" "$msg")
    xcrun devicectl device process launch --device "$DEVICE" \
        --terminate-existing --environment-variables "$envjson" "$BUNDLE_ID" >/dev/null
}

render_card() { # conv msg
    launch_agent "$1" "$2" || { log "launch failed for $2"; return 1; }
    sleep "$RENDER_SECS"
    return 0
}

wipe_and_install() {
    log "hygiene: reinstalling app"
    xcrun devicectl device uninstall app --device "$DEVICE" "$BUNDLE_ID" >/dev/null 2>&1 || true
    install_app
}

log "starting; server=$SERVER_URL device=$DEVICE bundle=$BUNDLE_ID"
install_app

jobs_count=0
idle=0
JOBS_TMP="$(mktemp -t cyhub-reader-vphone)"
trap 'rm -f "$JOBS_TMP"' EXIT

while true; do
    fetch_jobs > "$JOBS_TMP" 2>/dev/null || true
    if [ ! -s "$JOBS_TMP" ]; then
        idle=$((idle + 1))
        if [ $((idle % 10)) -eq 0 ]; then
            log "idle — no interactive cards queued (server=$SERVER_URL)"
        fi
        sleep "$POLL_SECS"; continue
    fi
    idle=0
    while IFS=$'\t' read -r msg conv; do
        [ -z "$msg" ] && continue
        log "rendering card $msg (conv $conv)"
        if render_card "$conv" "$msg"; then
            mark_viewed "$msg" "rendered"
        else
            mark_viewed "$msg" "error"
        fi
        jobs_count=$((jobs_count + 1))
        if [ "$HYGIENE_EVERY" -gt 0 ] && [ $((jobs_count % HYGIENE_EVERY)) -eq 0 ]; then
            wipe_and_install
        fi
    done < "$JOBS_TMP"
done
