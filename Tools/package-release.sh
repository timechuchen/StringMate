#!/bin/bash
# Package the built Mac application and signed Release iPad application. No upload.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(awk '$1=="MARKETING_VERSION" {print $3}' Apple/Build.xcconfig)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
mac=dist/StringMate.app
pad=.build/PadDerived/Build/Products/Release-iphoneos/StringMate.app
for plist in "$mac/Contents/Info.plist" "$pad/Info.plist"; do
    [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "com.stringmate.StringMate" ]]
    [[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
done
[[ -f "$pad/embedded.mobileprovision" ]]
arch=$(lipo -archs "$mac/Contents/MacOS/StringMate")
[[ "$arch" == "arm64" || "$arch" == "x86_64" ]]
dest="dist/releases/$version"
mkdir -p "$dest"
tmp=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
maczip="StringMate-$version-macOS-$arch.zip"
ipa="StringMate-$version-iPadOS.ipa"
ditto --norsrc --noextattr "$pad" "$tmp/Payload/StringMate.app"
ditto -c -k --norsrc --noextattr --keepParent "$mac" "$tmp/$maczip"
ditto -c -k --norsrc --noextattr --keepParent "$tmp/Payload" "$tmp/$ipa"
for item in "$maczip" "$ipa"; do
    unzip -tq "$tmp/$item"
    ditto -x -k "$tmp/$item" "$tmp/unpacked"
done
for app in "$tmp/unpacked/StringMate.app" "$tmp/unpacked/Payload/StringMate.app"; do
    codesign --verify --deep --strict --verbose=1 "$app"
done
diff -qr Assets "$tmp/unpacked/StringMate.app/Contents/Resources/Assets"
diff -qr Assets "$tmp/unpacked/Payload/StringMate.app/Assets"
( cd "$tmp" && shasum -a 256 "$maczip" "$ipa" > SHA256SUMS.txt )
mv "$tmp/$maczip" "$tmp/$ipa" "$tmp/SHA256SUMS.txt" "$dest"
( cd "$dest" && shasum -a 256 -c SHA256SUMS.txt )
echo "$dest"
