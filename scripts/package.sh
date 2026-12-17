#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ $1 == "v$version" ]] || { echo "Expected tag v$version" >&2; exit 1; }
file="Koe-$version-arm64.zip"
ditto -c -k --keepParent dist/Koe.app "$file"
shasum -a 256 "$file" > "$file.sha256"
ditto -x -k "$file" unpacked
codesign --verify --strict unpacked/Koe.app
lipo unpacked/Koe.app/Contents/MacOS/Koe -verify_arch arm64
[[ $(plutil -extract CFBundleShortVersionString raw unpacked/Koe.app/Contents/Info.plist) == "$version" ]]
cat "$file.sha256"
