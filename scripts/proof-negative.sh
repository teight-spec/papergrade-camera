#!/bin/sh
# Compile locally with Apple's system frameworks; no package downloads, and no native photos access.
set -eu
test "$#" -eq 2 || { echo 'usage: scripts/proof-negative.sh SOURCE OUTPUT.png' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -O -module-cache-path "$tmp/module-cache" "$root/ios/Papergrade/PapergradeFilm.swift" "$root/tools/FilmProof.swift" -o "$tmp/proof"
"$tmp/proof" "$1" "$2"
