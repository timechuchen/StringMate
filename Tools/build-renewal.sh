#!/bin/bash
# Repackage the native utility using the local development build as a binding.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
product="$PWD/.build/PadDerived/Build/Products/Release-iphoneos/StringMate.app"
app="$PWD/dist/弦伴一键续签.app"
if [[ ! -e "$product/embedded.mobileprovision" ]]; then
    echo '需要先用 Xcode 构建已签名的弦伴 iPad 版。' >&2
    exit 1
fi
python3 - "$product" <<'PY'
from pathlib import Path
import hashlib, os, sys, plistlib
app=Path(sys.argv[1])
settings=plistlib.loads((app/'Info.plist').read_bytes())
cms=(app/'embedded.mobileprovision').read_bytes()
data=plistlib.loads(cms[cms.index(b'<?xml'):cms.index(b'</plist>')+8])
devices=data['ProvisionedDevices']
# When the profile contains multiple devices, explicitly pass the iPad UDID.
udid=os.environ.get("STRINGMATE_IPAD_UDID") or (devices[0] if len(devices)==1 else None)
if not udid or udid not in devices:
    sys.exit("请用 STRINGMATE_IPAD_UDID 指定描述文件中授权的一台 iPad。")
if settings['CFBundleIdentifier']!='com.stringmate.StringMate' or 2 not in settings['UIDeviceFamily']:
    sys.exit('请选择原弦伴的 iPad 安装包。')
target=dict(project=str(Path.cwd()),bundleID=settings['CFBundleIdentifier'],
    team=data['TeamIdentifier'][0],deviceHash=hashlib.sha256(udid.upper().encode()).hexdigest(),
    model='iPad Pro' if not os.environ.get('STRINGMATE_IPAD_UDID') else 'iPad')
info=dict(CFBundleName='弦伴一键续签',CFBundleDisplayName='弦伴一键续签',
    CFBundleIdentifier='com.stringmate.renewal.mac',CFBundleExecutable='RenewStringMate',
    CFBundlePackageType='APPL',CFBundleIconFile='StringMate.icns',CFBundleShortVersionString='1.0',
    CFBundleVersion='1',LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,
    NSPrincipalClass='NSApplication',CFBundleDevelopmentRegion='zh-Hans',
    NSDocumentsFolderUsageDescription='需要读取文稿中的弦伴工程，才能调用 Xcode 为你的 iPad 重新签名。')
for name,value in [('RenewTarget',target),('RenewInfo',info)]:
    Path('.build',name+'.plist').write_bytes(plistlib.dumps(value))
PY
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$PWD/.build/Modules" \
    -O -whole-module-optimization Tools/Renewal/*.swift -o .build/RenewStringMate
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -S -m755 .build/RenewStringMate "$app/Contents/MacOS/RenewStringMate"
cp -X .build/RenewInfo.plist "$app/Contents/Info.plist"
cp -X .build/RenewTarget.plist "$app/Contents/Resources/Target.plist"
cp -X Apple/StringMate.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "$app"
