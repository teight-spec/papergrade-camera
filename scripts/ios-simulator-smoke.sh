#!/bin/bash
# CI only: boot a disposable iPhone, install our just-built simulator app, and verify the same
# process survives startup and produces a nonempty frame. No signing team and no real phone.
set -euo pipefail
app=${1:?supply the simulator Papergrade.app}; tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
devices=$(xcrun simctl list devices available --json)
id=$(python3 -c 'import json,sys
s=json.load(sys.stdin)["devices"]
for k in sorted(s,reverse=True):
 if ".iOS-" not in k: continue
 for d in s[k]:
  if d.get("isAvailable") and d["name"].startswith("iPhone"):
   print(d["udid"]);sys.exit(0)
sys.exit("No available iOS simulator runtime")' <<<"$devices")
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
xcrun simctl boot "$id" || xcrun simctl list devices booted | grep -q "$id"
xcrun simctl bootstatus "$id" -b
xcrun simctl install "$id" "$app"
xcrun simctl privacy "$id" grant camera "$bundle"
# A simulator may have no supported camera; the UI must degrade instead of crash.
first=$(xcrun simctl launch "$id" "$bundle" | awk '{print $NF}')
sleep 3
second=$(xcrun simctl launch "$id" "$bundle" | awk '{print $NF}')
[[ "$first" =~ ^[0-9]+$ && "$first" == "$second" ]]
xcrun simctl io "$id" screenshot "$tmp/screen.png"
test "$(stat -f%z "$tmp/screen.png")" -gt 4096
echo "Simulator process $first survived launch, and rendered a frame. Not a physical camera test."
xcrun simctl terminate "$id" "$bundle"
# Ad-hoc on the runner only: XCTest is not a distribution identity or a device build.
xcodebuild -project ios/Papergrade.xcodeproj -scheme Papergrade -configuration Debug \
  -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO \
  -derivedDataPath "${RUNNER_TEMP:-$tmp}/PG-simulator-tests" test
xcrun simctl shutdown "$id"
