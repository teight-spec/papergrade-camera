#!/bin/bash
# Public hosted CI only. Never grant permissions to an existing emulator or an actual phone.
set -euo pipefail
app=${1:?supply the simulator Papergrade.app}
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
  echo "Disposable hosted runner required for photo-library acceptance." >&2; exit 2;
}
tmp=$(mktemp -d); id=''
finish() {
  if [[ -n "$id" ]]; then
    xcrun simctl shutdown "$id" >/dev/null 2>&1 || true
    xcrun simctl delete "$id" >/dev/null 2>&1 || true
  fi
  rm -rf -- "$tmp"
}
trap finish EXIT
devices=$(xcrun simctl list devices available --json)
sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
pair=$(python3 -c 'import json,re,sys
s=json.load(sys.stdin)["devices"]; sdk=tuple(map(int,sys.argv[1].split(".")))
choices=[]
for runtime,ds in s.items():
 m=re.search(r"\.iOS-(\d+(?:-\d+)*)$",runtime)
 if not m: continue
 vers=tuple(map(int,m.group(1).split("-")))
 if vers[:2]>sdk[:2]: continue
 for d in ds:
  typ=d.get("deviceTypeIdentifier","")
  if d.get("isAvailable") and d["name"].startswith("iPhone") and typ:
   choices.append((vers[:2]==sdk[:2],vers,d["name"],typ,runtime))
if not choices: sys.exit("No available iPhone simulator type/runtime matching the active SDK")
print(*max(choices)[-2:],sep="|")' "$sdk" <<<"$devices")
IFS='|' read -r device_type runtime <<<"$pair"
# Do not mutate/reuse any pre-existing simulator. Only this freshly generated UUID is cleaned up.
id=$(xcrun simctl create "Papergrade acceptance ${GITHUB_RUN_ID:?}" "$device_type" "$runtime")
[[ "$id" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
[[ "$bundle" == studio.papergrade.camera ]]
echo "Booting a newly created ${device_type##*.} ($runtime) on the hosted runner."
xcrun simctl boot "$id"
xcrun simctl bootstatus "$id" -b
xcrun simctl install "$id" "$app"
xcrun simctl privacy "$id" grant camera "$bundle"
# No physical lens is expected; the app must gracefully display its unavailable state.
first=$(xcrun simctl launch "$id" "$bundle" | awk '{print $NF}')
sleep 3
second=$(xcrun simctl launch "$id" "$bundle" | awk '{print $NF}')
[[ "$first" =~ ^[0-9]+$ && "$first" == "$second" ]]
xcrun simctl io "$id" screenshot "$tmp/screen.png"
test "$(stat -f%z "$tmp/screen.png")" -gt 4096
echo "Simulator process $first survived launch, and rendered a frame. Not a physical camera test."
xcrun simctl terminate "$id" "$bundle"
# Build and install the exact Debug test host before granting the add-only permission.
# Simulator launch of the unsigned Release app above is a separate acceptance gate.
derived="${RUNNER_TEMP:-$tmp}/PG-simulator-tests"
args=(-project ios/Papergrade.xcodeproj -scheme Papergrade -configuration Debug
      -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -derivedDataPath "$derived")
export TEST_RUNNER_PAPERGRADE_UNIT_TEST_HOST=1 TEST_RUNNER_PAPERGRADE_DISPOSABLE_CI_SIMULATOR="$id"
xcodebuild "${args[@]}" build-for-testing
xcrun simctl install "$id" "$derived/Build/Products/Debug-iphonesimulator/Papergrade.app"
# Never grant 'photos' or whole-library access to make an add-only test convenient.
xcrun simctl privacy "$id" grant photos-add "$bundle"
python3 ios/Tests/simulator_photo_readback.py snapshot "$id" > "$tmp/photos-before.json"
xcodebuild "${args[@]}" -resultBundlePath "$tmp/Native.xcresult" test-without-building
xcrun xcresulttool get test-results tests --path "$tmp/Native.xcresult" > "$tmp/tests.json"
python3 - "$tmp/tests.json" <<'PY'
import json,sys
def walk(x):
    if isinstance(x,list):
        for v in x: yield from walk(v)
    if isinstance(x,dict):
        yield x
        for v in x.values(): yield from walk(v)
required="testCommitsOneGeneratedPrintWithAddOnlyPhotos"
nodes=[x for x in walk(json.load(open(sys.argv[1]))) if required in str(x.get("name",""))]
if not any(n.get("result","").lower()=="passed" for n in nodes):
    raise SystemExit(f"Disposable PhotoKit integration must really pass, not skip: {[(x.get('name'),x.get('result')) for x in nodes]}")
print("Confirmed the named hosted XCTest passed, not skipped: real add-only PhotoKit commit on disposable simulator.")
PY
python3 ios/Tests/simulator_photo_readback.py verify "$id" "$bundle" "$tmp/photos-before.json"
