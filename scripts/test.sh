#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
swiftc -O -g -module-cache-path "$PWD/dist/modules" -target arm64-apple-macosx15.0 Sources/Draft.swift Sources/DraftPosition.swift Sources/Insertion.swift Sources/InputSource.swift Sources/Context.swift Sources/Segments.swift Sources/DictationFlow.swift Sources/MenuIcon.swift Sources/ControlGesture.swift Tests/main.swift -o dist/tests
if ! NSUnbufferedIO=YES dist/tests; then
    # Surface Swift traps that terminate before a test assertion runs.
    if [[ ${GITHUB_ACTIONS:-} == true ]]; then
        xcrun lldb -b -o run -k 'thread backtrace' -- dist/tests || true
    fi
    exit 1
fi
"${PYTHON:-python3}" -B Tests/test_phonetics.py
