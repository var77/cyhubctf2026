#!/usr/bin/env bash
# Build the shipped iphoneos Release app and package it as an IPA.
#
#   ./build_ipa.sh <chat-server-url> [out.ipa]
#
# The URL is baked into Info.plist (CyhubServerURL): players recover it by
# reversing the handout. Build the reader bot from the same output so both run
# one binary. The app is ad-hoc signed with the Keychain entitlement the vphone
# guest accepts (see vphone.entitlements).
#
# Prints the TEXT DELTA = &GetFlag - &js_parseInt for this build. The reference
# solver solve/exploit_ios.js must bake that value (fixed-width, 16 hex digits).
set -euo pipefail
cd "$(dirname "$0")"

SERVER_URL=${1:-${SERVER_URL:-}}
if [ -z "$SERVER_URL" ]; then
    echo "usage: $0 <chat-server-url> [out.ipa]" >&2
    echo "   e.g. $0 http://chall.example.ctf:1337 dist/CyhubSupport.ipa" >&2
    exit 2
fi
OUT=${2:-../dist/CyhubSupport.ipa}
CONFIG=Release
DERIVED=${DERIVED:-build_release}
ENT=vphone.entitlements
PLIST=CyhubSupport/Info.plist

mkdir -p "$(dirname "$OUT")"

# Bake the deployed URL into the handout, restoring the source afterwards.
cp "$PLIST" /tmp/cyhub-Info.plist.$$
trap 'cp /tmp/cyhub-Info.plist.$$ "$PLIST"; rm -f /tmp/cyhub-Info.plist.$$' EXIT
/usr/libexec/PlistBuddy -c "Set :CyhubServerURL $SERVER_URL" "$PLIST"

# ATS: the app's own URLSession must reach a plain-HTTP challenge server.
# Add a scoped exception for the deployed host (no broad arbitrary-loads).
SCHEME=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.urlparse(sys.argv[1]).scheme)' "$SERVER_URL")
HOST=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.urlparse(sys.argv[1]).hostname or "")' "$SERVER_URL")
if [ "$SCHEME" = "http" ] && [ -n "$HOST" ]; then
    /usr/libexec/PlistBuddy -c "Delete :NSAppTransportSecurity:NSExceptionDomains" "$PLIST" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSExceptionDomains dict" "$PLIST"
    /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSExceptionDomains:$HOST dict" "$PLIST"
    /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSExceptionDomains:$HOST:NSExceptionAllowsInsecureHTTPLoads bool true" "$PLIST"
    /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSExceptionDomains:$HOST:NSIncludesSubdomains bool true" "$PLIST"
    echo "ATS exception:    http allowed for $HOST"
fi

xcodegen generate >/dev/null
xcodebuild -project CyhubSupport.xcodeproj -scheme CyhubSupport \
    -sdk iphoneos -arch arm64 -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" ENABLE_DEBUG_DYLIB=NO \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build >/dev/null

APP="$DERIVED/Build/Products/$CONFIG-iphoneos/CyhubSupport.app"
BIN="$APP/CyhubSupport"

# Ad-hoc sign the bundle with the Keychain entitlement (vphone/AMFI shape).
codesign --force --sign - --timestamp=none --generate-entitlement-der \
    --entitlements "$ENT" "$APP"

# Report the per-build TEXT delta for the solver.
DELTA=$(python3 - "$BIN" <<'PY'
import subprocess, sys
b = sys.argv[1]
s = {}
for line in subprocess.check_output(['nm', b], text=True).splitlines():
    p = line.split()
    if len(p) == 3 and p[2] in ('_GetFlag', '_js_parseInt'):
        s[p[2]] = int(p[0], 16)
print('%016x' % (s['_GetFlag'] - s['_js_parseInt']))
PY
)

# Package Payload/CyhubSupport.app -> IPA.
DIST=$(dirname "$OUT")
rm -rf "$DIST/Payload"
mkdir -p "$DIST/Payload"
cp -R "$APP" "$DIST/Payload/"
( cd "$DIST" && rm -f "$(basename "$OUT")" && zip -qry "$(basename "$OUT")" Payload )

echo "IPA:              $OUT"
echo "baked server URL: $SERVER_URL"
echo "DELTA:            0x$DELTA   (bake this into solve/exploit_ios.js)"
