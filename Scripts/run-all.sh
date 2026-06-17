#!/usr/bin/env bash
#
# run-all.sh — build and launch all three Agentic Terminal apps at once:
#   • macOS app  (AgenticTerminal)            -> this Mac
#   • iOS app    (AgenticTerminalRemote)      -> your connected iPhone
#   • watchOS app(AgenticTerminalWatch)       -> your connected Apple Watch
#
# It auto-selects the REAL devices that are actively connected to Xcode
# (devicectl tunnelState == "connected"), so simulators and sleeping devices
# are ignored. If you have more than one connected iPhone/Watch, pass a name
# substring to disambiguate:
#
#   ./Scripts/run-all.sh                 # auto-detect the one connected iPhone + Watch
#   ./Scripts/run-all.sh "Idan" "Idan"   # pick by name substring  (iphone, watch)
#
# Prerequisites:
#   • iPhone + Watch unlocked, trusted for development, on the same Wi-Fi as the Mac.
#   • Signing team already set (it is: automatic, team N3N3LX399B).
#   • Pairing the iPhone to the Mac (the 6-digit code) is still manual — do it once
#     after the apps launch; the Watch then mirrors through the iPhone.
#
set -uo pipefail

# ---- config -----------------------------------------------------------------
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
PROJECT="AgenticTerminal.xcodeproj"
CONFIG="Debug"
DD="$ROOT/build"                       # derived data -> predictable product paths

MAC_SCHEME="AgenticTerminal";          MAC_APP_ID="com.idanmoshe.AgenticTerminal"
IOS_SCHEME="AgenticTerminalRemote";    IOS_APP_ID="com.idanmoshe.AgenticTerminalRemote"
WATCH_SCHEME="AgenticTerminalWatch";   WATCH_APP_ID="com.idanmoshe.AgenticTerminalRemote.watchkitapp"

IPHONE_FILTER="${1:-}"
WATCH_FILTER="${2:-}"

bold() { printf "\033[1m%s\033[0m\n" "$1"; }
warn() { printf "\033[33m⚠ %s\033[0m\n" "$1"; }
die()  { printf "\033[31m✖ %s\033[0m\n" "$1"; exit 1; }

# ---- resolve the connected real devices -------------------------------------
DEV_JSON="$(mktemp)"
trap 'rm -f "$DEV_JSON"' EXIT
xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 \
  || die "devicectl could not list devices. Is Xcode installed and a device connected?"

# resolve <deviceClass> <name-filter> -> prints UDID on stdout, name on stderr,
# or one of NONE / MULTIPLE on stderr (and exits non-zero) for the caller to handle.
resolve() {
  /usr/bin/python3 - "$DEV_JSON" "$1" "$2" <<'PY'
import json, sys
path, klass, flt = sys.argv[1], sys.argv[2], sys.argv[3]
devs = json.load(open(path)).get("result", {}).get("devices", [])
hits = []
for d in devs:
    h = d.get("hardwareProperties", {}); c = d.get("connectionProperties", {}); p = d.get("deviceProperties", {})
    if h.get("deviceType") != klass:        continue
    if c.get("tunnelState") != "connected": continue          # real, live devices only
    name = p.get("name", "")
    if flt and flt.lower() not in name.lower(): continue
    # Use the hardware UDID (not devicectl's UUID identifier): it is accepted by BOTH
    # `xcodebuild -destination id=…` and `devicectl --device …`.
    hits.append((name, h.get("udid") or d.get("identifier")))
if len(hits) == 1:
    print(hits[0][1]); print(hits[0][0], file=sys.stderr); sys.exit(0)
if not hits:
    print("NONE", file=sys.stderr); sys.exit(2)
print("MULTIPLE", file=sys.stderr)
for n, _ in hits: print("    - " + n, file=sys.stderr)
sys.exit(3)
PY
}

bold "▸ Resolving connected devices…"
IPHONE_NAME_FILE="$(mktemp)"; WATCH_NAME_FILE="$(mktemp)"
trap 'rm -f "$DEV_JSON" "$IPHONE_NAME_FILE" "$WATCH_NAME_FILE"' EXIT

IPHONE_UDID="$(resolve iPhone "$IPHONE_FILTER" 2>"$IPHONE_NAME_FILE")" || {
  cat "$IPHONE_NAME_FILE"; die "Could not pick a single connected iPhone (pass a name substring as arg 1)."; }
WATCH_UDID="$(resolve appleWatch "$WATCH_FILTER" 2>"$WATCH_NAME_FILE")" || {
  cat "$WATCH_NAME_FILE"; warn "Could not pick a single connected Apple Watch (pass a name substring as arg 2). Watch steps will be skipped."; WATCH_UDID=""; }

echo "  iPhone: $(cat "$IPHONE_NAME_FILE")  ($IPHONE_UDID)"
[ -n "$WATCH_UDID" ] && echo "  Watch:  $(cat "$WATCH_NAME_FILE")  ($WATCH_UDID)"

# ---- build ------------------------------------------------------------------
build() { # <scheme> <destination>
  bold "▸ Building $1…"
  xcodebuild -project "$PROJECT" -scheme "$1" -configuration "$CONFIG" \
    -destination "$2" -derivedDataPath "$DD" -allowProvisioningUpdates \
    build >/dev/null || die "Build failed for $1 (run the same xcodebuild without >/dev/null to see why)."
}

build "$MAC_SCHEME"   "platform=macOS"
build "$IOS_SCHEME"   "id=$IPHONE_UDID"
[ -n "$WATCH_UDID" ] && build "$WATCH_SCHEME" "id=$WATCH_UDID"

# ---- launch -----------------------------------------------------------------
# macOS: just open the built app (it is the server the others connect to).
bold "▸ Launching macOS app…"
open "$DD/Build/Products/$CONFIG/$MAC_SCHEME.app" || warn "Could not open the macOS app."

# iOS: install + launch on the iPhone. This also delivers the embedded Watch app
# and the widget to the paired Watch (auto-install must be on in the Watch app).
bold "▸ Installing & launching iOS app on the iPhone…"
xcrun devicectl device install app --device "$IPHONE_UDID" \
  "$DD/Build/Products/$CONFIG-iphoneos/$IOS_SCHEME.app" >/dev/null || die "iOS install failed."
xcrun devicectl device process launch --device "$IPHONE_UDID" "$IOS_APP_ID" >/dev/null \
  || warn "iOS launch failed (the app is installed; open it from the Home Screen)."

# watchOS: best-effort direct install + launch. The reliable delivery path is the
# auto-install above; a direct devicectl install to the Watch can be flaky.
if [ -n "$WATCH_UDID" ]; then
  bold "▸ Installing & launching watch app on the Apple Watch…"
  xcrun devicectl device install app --device "$WATCH_UDID" \
    "$DD/Build/Products/$CONFIG-watchos/$WATCH_SCHEME.app" >/dev/null \
    || warn "Direct Watch install failed — it should still arrive via the iPhone auto-install."
  xcrun devicectl device process launch --device "$WATCH_UDID" "$WATCH_APP_ID" >/dev/null \
    || warn "Watch launch failed — open the app from the Watch directly."
fi

bold "✓ Done."
echo "Next: in the iOS app, connect to this Mac and enter the pairing code (one-time)."
