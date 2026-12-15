#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
swiftc -O -module-cache-path "$PWD/dist/modules" -target arm64-apple-macosx15.0 Sources/Insertion.swift Sources/Context.swift Sources/Segments.swift Sources/DictationFlow.swift Sources/MenuIcon.swift Sources/ControlGesture.swift Tests/main.swift -o dist/tests
dist/tests
"${PYTHON:-python3}" -B Tests/test_phonetics.py
