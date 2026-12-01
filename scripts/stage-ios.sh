#!/bin/bash
# Produce an unsigned, inspectable archive; never exports an IPA or contacts a store.
set -euo pipefail
cd "$(dirname "$0")/.."
archive=${1:?supply a NEW absolute destination for the unsigned Papergrade.xcarchive}
[[ "$archive" == /* && ! -e "$archive" ]] || { echo 'Use an absolute path that does not exist.' >&2; exit 2; }
xcodebuild -project ios/Papergrade.xcodeproj -scheme Papergrade -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive
app="$archive/Products/Applications/Papergrade.app"
test -f "$archive/Info.plist"; test -x "$app/Papergrade"; test ! -e "$app/embedded.mobileprovision"
python3 scripts/audit-package.py apple "$app"
echo 'Unsigned Xcode archive verified. It is not a signed IPA or an App Store upload.'
