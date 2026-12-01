#!/bin/bash
# CI only: boot a disposable iPhone, install our just-built simulator app, and verify the same
# process survives startup and produces a nonempty frame. No signing team and no real phone.
set -euo pipefail
app=${1:?supply the simulator Papergrade.app}; tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
devices=$(xcrun simctl list devices available --json)
sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
id=$(python3 -c 'import json,re,sys
s=json.load(sys.stdin)["devices"]; sdk=tuple(map(int,sys.argv[1].split(".")))
choices=[]
for runtime,ds in s.items():
 m=re.search(r"\.iOS-(\d+(?:-\d+)*)$",runtime)
 if not m: continue
 vers=tuple(map(int,m.group(1).split("-")))
 # Prefer the runtime matching the active Xcode SDK, not the newest simulator belonging to a different Xcode.
 if vers[:2]>sdk[:2]: continue
 for d in ds:
  if d.get("isAvailable") and d["name"].startswith("iPhone"):
   choices.append((vers[:2]==sdk[:2],vers,d["name"],d["udid"]))
if not choices: sys.exit("No available iPhone simulator for the active Xcode SDK")
print(max(choices)[-1])' "$sdk" <<<"$devices")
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
