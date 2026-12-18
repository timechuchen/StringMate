#!/bin/zsh
# Run from anywhere. Pass the eight local score files to exercise real imports.
# Without arguments, run only the synthetic positive/negative boundary tests.
set -eu
cd "${0:A:h:h}"
build=$(mktemp -d "${TMPDIR:-/private/tmp}/StringMateImports.XXXXXX")
swiftc -swift-version 5 -module-cache-path /private/tmp/StringMateImportCache \
  Sources/{Model,Timeline,ImportArchive,ImportGP,ImportScore,ImportMusicXML}.swift \
  Tests/ImportChecks.swift -o "$build/ImportChecks"
"$build/ImportChecks" "$@"
