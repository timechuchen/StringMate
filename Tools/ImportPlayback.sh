#!/bin/zsh
# Pass local files covering all eight extensions. See Tests/ImportNotes.md.
set -eu
cd "${0:A:h:h}"
build=$(mktemp -d "${TMPDIR:-/private/tmp}/StringMatePlayback.XXXXXX")
swiftc -swift-version 5 -module-cache-path /private/tmp/StringMateImportCache \
  Sources/{Model,Timeline,Database,ImportArchive,ImportGP,ImportScore,ImportMusicXML}.swift \
  Sources/Audio*.swift Tests/ImportPlayback.swift -o "$build/ImportPlayback"
"$build/ImportPlayback" "$@"
