#!/usr/bin/env bash
# Cyhub Support — reader bot (the "support agent").
#
# Runs the Cyhub Support iOS client in an iOS Simulator on an Apple-silicon
# macOS host and previews each interactive card users send. A malicious card's
# XSS delivers a QuickJS exploit that calls GetFlag (reading the flag from this
# device's Keychain) and exfiltrates it — that is the intended solution.
#
# Model: ONE FRESH APP PROCESS PER CARD. We pull the server's render queue, and
# for each pending card we (re)launch the app pointed at that one conversation,
# give it a render/exfil window, kill it, and mark the card viewed. A failed
# exploit only crashes that one short-lived process; the next card is unaffected.
#
# SECURITY: the Simulator is NOT a sandbox — a Simulator app is an ordinary
# macOS process running as this user. Run this ONLY inside a throwaway macOS VM
# that holds no secrets, on a network that can reach the internet (for exfil)
# and the challenge server and nothing else. See bot/README.md.
#
# This script defines the app's launch contract (the SIMCTL_CHILD_* env below).
# The iOS client must honor it.
set -euo pipefail

# ---- config (override via env) --------------------------------------
SERVER_URL=${SERVER_URL:-http://127.0.0.1:1337}   # chat server base URL
AGENT_TOKEN=${AGENT_TOKEN:?set AGENT_TOKEN (shared secret with the server)}
FLAG=${FLAG:?set FLAG (provisioned into the agent Keychain on first launch)}
APP_PATH=${APP_PATH:?set APP_PATH (path to the built Cyhub Support .app)}
BUNDLE_ID=${BUNDLE_ID:-com.cyhub.support}
SIM_UDID=${SIM_UDID:-booted}                       # target Simulator ("booted" = current)
RENDER_SECS=${RENDER_SECS:-20}                     # per-card render/exfil window
POLL_SECS=${POLL_SECS:-3}                           # queue poll interval when idle
HYGIENE_EVERY=${HYGIENE_EVERY:-25}                 # full app-data wipe every N cards

PY=/usr/bin/python3
jobs_count=0

log() { printf '[reader %s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }

agent_curl() { curl -fsS -H "x-agent-token: ${AGENT_TOKEN}" "$@"; }

# Pull the queue, emit "messageId<TAB>convId" for each pending INTERACTIVE card.
fetch_jobs() {
  agent_curl "${SERVER_URL}/api/agent/queue?limit=20" \
    | "$PY" -I -c 'import sys,json
d=json.load(sys.stdin)
for j in d.get("jobs",[]):
    if j.get("type")=="interactive":
        print("%s\t%s" % (j["messageId"], j["convId"]))'
}

mark_viewed() { # messageId status
  agent_curl -X POST -H 'content-type: application/json' \
    --data "$("$PY" -I -c 'import json,sys; print(json.dumps({"messageId":sys.argv[1],"status":sys.argv[2]}))' "$1" "$2")" \
    "${SERVER_URL}/api/agent/viewed" >/dev/null || true
}

ensure_installed() {
  xcrun simctl install "$SIM_UDID" "$APP_PATH"
}

wipe_app_data() {
  log "hygiene: erasing app state"
  xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl uninstall "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  ensure_installed
}

render_card() { # convId messageId
  local conv="$1" msg="$2"
  xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  # Launch a fresh agent-mode process aimed at exactly this conversation/card.
  SIMCTL_CHILD_SERVER_URL="$SERVER_URL" \
  SIMCTL_CHILD_AGENT_TOKEN="$AGENT_TOKEN" \
  SIMCTL_CHILD_FLAG="$FLAG" \
  SIMCTL_CHILD_SUPPORT_MODE="agent" \
  SIMCTL_CHILD_SUPPORT_TARGET_CONV="$conv" \
  SIMCTL_CHILD_SUPPORT_TARGET_MSG="$msg" \
    xcrun simctl launch --terminate-running-process "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || {
      log "launch failed for $msg (will mark errored)"; return 1; }
  sleep "$RENDER_SECS"
  xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  return 0
}

log "starting; server=$SERVER_URL sim=$SIM_UDID bundle=$BUNDLE_ID"
ensure_installed

# bash 3.2 compatible (macOS default): no mapfile. Pull jobs into a temp file,
# then iterate — avoids running render_card in a pipeline subshell.
JOBS_TMP="$(mktemp -t cyhub-reader)"
trap 'rm -f "$JOBS_TMP"' EXIT
while true; do
  fetch_jobs > "$JOBS_TMP" 2>/dev/null || true
  if [ ! -s "$JOBS_TMP" ]; then sleep "$POLL_SECS"; continue; fi
  while IFS=$'\t' read -r msg conv; do
    [ -z "$msg" ] && continue
    log "rendering card $msg (conv $conv)"
    if render_card "$conv" "$msg"; then mark_viewed "$msg" "rendered"; else mark_viewed "$msg" "error"; fi
    jobs_count=$((jobs_count+1))
    if [ $((jobs_count % HYGIENE_EVERY)) -eq 0 ]; then wipe_app_data; fi
  done < "$JOBS_TMP"
done
