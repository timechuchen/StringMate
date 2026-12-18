#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build Preview
compile=(swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -module-cache-path "$PWD/.build/Modules" -j 6)
core=(Sources/{Model,Timeline,Database}.swift)
audio=("${core[@]}" Sources/Audio*.swift)
test_one() {
    local target="$1"
    shift
    "${compile[@]}" "$@" "Tests/$target.swift" -o ".build/$target"
    ".build/$target"
}
case "${1:-quick}" in
    quick)
        test_one Core "${core[@]}"
        test_one Notation "${core[@]}" Sources/{Hand*,Notation*}.swift
        test_one AudioPitch "${audio[@]}" Sources/Pitch*.swift
        test_one State -D SNAPSHOT Sources/*.swift
        test_one SyncChecks -D SNAPSHOT Sources/*.swift
        Tools/ImportChecks.sh
        ;;
    audio)
        shift
        "${compile[@]}" -O "${audio[@]}" Tests/Audio.swift -o .build/Audio
        .build/Audio "$@"
        ;;
    state|sync|intake)
        kind=State
        if [[ "$1" == sync ]]; then kind=SyncChecks; fi
        if [[ "$1" == intake ]]; then kind=IntakeFlow; fi
        shift
        "${compile[@]}" -D SNAPSHOT Sources/*.swift "Tests/$kind.swift" -o ".build/$kind"
        ".build/$kind" "$@"
        ;;
    preview)
        test_one StudioViews -D SNAPSHOT Sources/*.swift
        ;;
    *) echo "Use quick | audio [--live] [--full] | state [--live] [files...] | sync [files...] | intake files... | preview"; exit 2 ;;
esac
