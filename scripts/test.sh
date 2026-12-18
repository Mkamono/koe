#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
swiftc -O -g -module-cache-path "$PWD/dist/modules" -target arm64-apple-macosx15.0 Sources/Draft.swift Sources/DraftPosition.swift Sources/Insertion.swift Sources/InputSource.swift Sources/Context.swift Sources/ScreenVocabulary.swift Sources/Segments.swift Sources/DictationFlow.swift Sources/LiveReturn.swift Sources/MenuIcon.swift Sources/ControlGesture.swift Tests/main.swift -o dist/tests
if ! NSUnbufferedIO=YES dist/tests; then
    # Surface Swift traps that terminate before a test assertion runs.
    if [[ ${GITHUB_ACTIONS:-} == true ]]; then
        xcrun lldb -b -o run -k 'thread backtrace' -- dist/tests || true
    fi
    exit 1
fi
"${PYTHON:-python3}" -B -m unittest discover -s Tests -p 'test_*.py'
swiftc -module-cache-path "$PWD/dist/modules" Engine/Kana.swift Tests/KanaTests.swift -o dist/kana-tests
dist/kana-tests
swiftc -parse-as-library -module-cache-path "$PWD/dist/modules" Sources/Polish.swift Tests/PolishTests.swift -o dist/polish-tests
dist/polish-tests
