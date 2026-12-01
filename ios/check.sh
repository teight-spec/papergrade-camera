#!/bin/bash
# Offline Apple-native checks. Does not start a camera, open a window, sign, or contact Photos.
set -euo pipefail
cd "$(dirname "$0")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/papergrade-check.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT
CACHE="${PAPERGRADE_MODULE_CACHE:-$WORK/module-cache}"
mkdir -p "$CACHE"
python3 make_project.py --check
plutil -lint Papergrade/Info.plist Papergrade/PrivacyInfo.xcprivacy Papergrade.xcodeproj/project.pbxproj
python3 - <<'PY'
import json, plistlib, subprocess, pathlib, xml.etree.ElementTree as ET
p=pathlib.Path("Papergrade.xcodeproj")
scheme=ET.parse(p/"xcshareddata/xcschemes/Papergrade.xcscheme")
project=plistlib.loads(subprocess.check_output(["plutil","-convert","xml1","-o","-",str(p/"project.pbxproj")]))
objects=project["objects"]
for ref in scheme.iter("BuildableReference"):
    assert objects[ref.attrib["BlueprintIdentifier"]]["name"] == ref.attrib["BlueprintName"]
app=next(v for v in objects.values() if v.get("isa")=="PBXNativeTarget" and v["name"]=="Papergrade")
phases=[objects[k] for k in app["buildPhases"]]
def filenames(phase):
    return {objects[objects[b]["fileRef"]]["path"] for b in phase["files"]}
assert filenames(next(p for p in phases if p["isa"]=="PBXSourcesBuildPhase"))=={f.name for f in pathlib.Path("Papergrade").glob("*.swift")}
assert filenames(next(p for p in phases if p["isa"]=="PBXResourcesBuildPhase"))=={"PrivacyInfo.xcprivacy","Assets.xcassets"}
icons=pathlib.Path("Papergrade/Assets.xcassets/AppIcon.appiconset"); entries=json.loads((icons/"Contents.json").read_text())
assert all((icons/e["filename"]).is_file() for e in entries["images"] if "filename" in e)
print("PASS  shared scheme resolves to app/test targets; Swift sources, resources and icon references intact")
PY
SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -O -swift-version 5 -parse-as-library -module-cache-path "$CACHE" -sdk "$SDK" \
  Papergrade/Archive.swift Papergrade/CameraPortrait.swift Papergrade/CameraControls.swift Papergrade/Darkroom.swift Papergrade/FinderFeed.swift Papergrade/FinderGeometry.swift Papergrade/Ink.swift Papergrade/PapergradeFilm.swift Papergrade/ProofRegion.swift Papergrade/ProofRegionView.swift Papergrade/StudioJourney.swift Papergrade/TonalProof.swift Papergrade/TonalProofPanel.swift Tests/ArchiveChecks.swift -o "$WORK/archive-checks"
"$WORK/archive-checks"
# Mac Catalyst overlays include real UIKit/SwiftUI/AVFoundation/PhotoKit API signatures.
# This compatibility check is NOT an iPhoneOS / simulator build or physical test.
ARCH="$(uname -m)"
if [[ -d "$SDK/System/iOSSupport/System/Library/Frameworks/UIKit.framework" ]]; then
  xcrun swiftc -swift-version 5 -typecheck -D DEBUG -module-name Papergrade -module-cache-path "$CACHE" \
    -target "$ARCH-apple-ios16.0-macabi" -sdk "$SDK" -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -I "$SDK/System/iOSSupport/usr/include" -I "$SDK/System/iOSSupport/usr/lib/swift" Papergrade/*.swift
  echo "PASS  complete app Swift type-check on Mac Catalyst 16 API surface (NOT an iOS device build)"
else
  echo "SKIP  no Catalyst UIKit overlay in this macOS SDK" >&2
fi
