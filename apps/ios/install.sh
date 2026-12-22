#!/bin/bash
# Builds the real Margin and puts it on your iPhone, on top of the version that's there. Nothing on the phone is lost.
# Connect the iPhone by cable (or be on the same Wi-Fi once it has worked by cable) and unlock it first.
set -euo pipefail
cd "$(dirname "$0")"
list=$(mktemp)
trap 'rm -f "$list"' EXIT
xcrun devicectl list devices --json-output "$list" >/dev/null 2>&1
phone=$(python3 - "$list" <<'P'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    if d["hardwareProperties"].get("deviceType") == "iPhone" and d["connectionProperties"].get("tunnelState") != "unavailable":
        print(d["identifier"])
        break
P
)
[ -n "$phone" ] || { echo "No iPhone found. Connect it by cable, unlock it, and try again."; exit 1; }
xcodegen --quiet
log=build/install.log
mkdir -p build
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath build/device -allowProvisioningUpdates -allowProvisioningDeviceRegistration build >"$log" 2>&1 ||
	{ grep "error:" "$log" | sort -u || tail -20 "$log"; exit 1; }
app=build/device/Build/Products/Release-iphoneos/Margin.app
xcrun devicectl device install app --device "$phone" "$app" >"$log" 2>&1 || { grep -v '^ *$' "$log" | tail -6; exit 1; }
security cms -D -i "$app/embedded.mobileprovision" 2>/dev/null | python3 -c '
import plistlib, sys
print("✓ Margin is on your iPhone. It opens until", plistlib.loads(sys.stdin.buffer.read())["ExpirationDate"].strftime("%-d %B") + ". Install it again before or after that; your notes stay.")'
