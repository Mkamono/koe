#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Koe.app/Contents
icons=dist/Koe.iconset
mkdir -p "$app/MacOS" "$app/Resources" "$icons"
cp -R Resources/silero-vad "$app/Resources/"
cp Resources/Info.plist "$app/"
cp Resources/{worker.py,speech_gate.py,phonetics.py,run.sh,model.sha256,requirements.txt} "$app/Resources/"
for n in 16 32 128 256 512; do
    sips -s format png -z "$n" "$n" Resources/Icon.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -s format png -z "$((2*n))" "$((2*n))" Resources/Icon.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Resources/Koe.icns"
cp Engine/HaasCoreML/LICENSE "$app/Resources/Haas-LICENSE"
swiftc -parse-as-library -swift-version 5 -O -whole-module-optimization -module-cache-path "$PWD/dist/modules" \
    -target arm64-apple-macosx15.0 Engine/*.swift Engine/HaasCoreML/*.swift -o "$app/MacOS/HaasEngine"
codesign --force --sign - "$app/MacOS/HaasEngine"
swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "$PWD/dist/modules" -O Sources/*.swift -o "$app/MacOS/Koe"
codesign --force --sign - dist/Koe.app
codesign --verify --deep --strict dist/Koe.app
