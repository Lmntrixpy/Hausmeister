#!/bin/sh
# Builds the app once for the simulator and installs + relaunches it on every booted
# simulator (e.g. an iPhone and an iPad).  Usage: scripts/update-simulators.sh
set -eu
cd "$(dirname "$0")/.."

derived="build/simulators"
booted=$(xcrun simctl list devices booted -j | /usr/bin/python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["state"] == "Booted": print(d["udid"], d["name"].replace(" ", "_"))
')
if [ -z "$booted" ]; then
    echo "No booted simulator. Boot one in Xcode or with: xcrun simctl boot <device>" >&2
    exit 1
fi

echo "Building for the simulator…"
xcodebuild -project Hausmeister.xcodeproj -scheme Hausmeister -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
    -quiet build

app="$derived/Build/Products/Debug-iphonesimulator/Hausmeister.app"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")

echo "$booted" | while read -r udid name; do
    echo "→ $name"
    xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
    xcrun simctl install "$udid" "$app"
    xcrun simctl launch "$udid" "$bundle_id" >/dev/null
done
echo "Done: $bundle_id on $(echo "$booted" | wc -l | tr -d ' ') simulator(s)."
