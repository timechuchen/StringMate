#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
arch=$(uname -m)
app="dist/StringMate.app"
swiftc -target "$arch-apple-macos14.0" -swift-version 5 -module-cache-path "$PWD/.build/Modules" \
    -O -whole-module-optimization -num-threads 6 Sources/*.swift -o .build/StringMate
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -S -m 755 .build/StringMate "$app/Contents/MacOS/StringMate"
ditto --norsrc --noextattr Assets "$app/Contents/Resources/Assets"
cp -X Apple/StringMate.icns "$app/Contents/Resources/"
python3 - "$app/Contents/Info.plist" <<'PLIST'
import plistlib,sys
with open("Apple/Build.xcconfig") as f:
    settings=dict(line.strip().split(" = ",1) for line in f if " = " in line)
with open("Apple/Info.plist","rb") as src:
    info=plistlib.load(src)
info={k:v for k,v in info.items() if not k.startswith("UI")}
info.update(CFBundleName="StringMate",CFBundleExecutable="StringMate",
    CFBundleIdentifier="com.stringmate.StringMate", CFBundleShortVersionString=settings["MARKETING_VERSION"],
    CFBundleVersion=settings["CURRENT_PROJECT_VERSION"], CFBundleIconFile="StringMate.icns", LSMinimumSystemVersion="14.0",
    NSPrincipalClass="NSApplication",CFBundleSupportedPlatforms=["MacOSX"])
with open(sys.argv[1],"wb") as output:
    plistlib.dump(info,output)
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
du -sh "$app"
