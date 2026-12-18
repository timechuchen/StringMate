# 弦伴的 Apple 工程

[项目首页](../README.md) · [安装与续签](../Docs/安装与续签.md) · [开发与测试记录](../Docs/开发与测试.md)

使用 Xcode 16 或更新版本打开 [StringMate.xcodeproj](../StringMate.xcodeproj)，选择共享的 StringMate 方案。原生目标支持 iOS 17、iPadOS 17 与 macOS 14 及以上。工程使用 Swift 5 语言模式，支持 iPhone、iPad、模拟器和原生 Mac。

## 构建

在项目根目录执行以下命令可分别构建模拟器与本机调试版本。只构建模拟器和未签名 Mac 包时，无需选择签名团队。

```sh
xcodebuild -project StringMate.xcodeproj -scheme StringMate -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project StringMate.xcodeproj -scheme StringMate -configuration Debug \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

## 真机与发布包

1. 开始前在 Xcode 登录 Apple 账户，连接并信任 iPad，开启开发者模式。选择自动签名，保留原团队及 Bundle ID `com.stringmate.StringMate`。
2. [Build.xcconfig](Build.xcconfig) 统一设置 Mac 与 iPad 的版本号和构建号。原 Mac 已在忽略的 `Apple/Signing.local.xcconfig` 中配置团队。新机器可创建同名文件，写一行 `DEVELOPMENT_TEAM = 你的十位团队标识`，将等号右边替换为实际值。也可直接在 Xcode 的 Signing & Capabilities 中选择团队，提交前检查工程差异，避免提交个人签名选项。
3. 从工程根目录运行下列命令。第一次构建时把占位符替换为 Xcode 设备窗口显示的 iPad Identifier。已注册设备可改用 `-destination 'generic/platform=iOS'`。

```sh
Tools/build-mac.sh
xcodebuild -project StringMate.xcodeproj -scheme StringMate -configuration Release \
  -destination 'platform=iOS,id=你的设备标识' -derivedDataPath "$PWD/.build/PadDerived" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
Tools/package-release.sh
```

打包脚本核对两端的版本号、解压校验签名、比对资源并生成 SHA-256 摘要。结果位于 `dist/releases/版本号/`。Mac ZIP 使用本机处理器架构。公开发布时，只上传 Mac ZIP 和仅含该 ZIP 摘要的 `SHA256SUMS.txt`。iPad IPA 包含开发描述文件，须留在本机。切勿上传个人签名配置、私钥、练习数据库或本机绑定的续签工具。

## 续签工具

日常操作见 [给 iPad 续签](../Docs/安装与续签.md#给-ipad-续签)。工具在 Mac 上按需运行，使用 Xcode 中的现有账户。无需在工具内输入密码，也不会创建后台任务。

源码在 [Tools/Renewal](../Tools/Renewal)。以下命令从工程根目录执行。打包需要已有的已签名真机版 `.build/PadDerived/Build/Products/Release-iphoneos/StringMate.app`。如果描述文件授权多台设备，打包前用环境变量 `STRINGMATE_IPAD_UDID` 指定目标 iPad。配置记录工程路径、团队、应用标识和设备标识的 SHA-256 摘要。移动工程后需重新打包并更新桌面快捷方式。

```sh
Tools/build-renewal.sh
Tools/test-renewal.sh
dist/弦伴一键续签.app/Contents/MacOS/RenewStringMate --check
dist/弦伴一键续签.app/Contents/MacOS/RenewStringMate --dry-run
```

测试脚本使用模拟的设备响应、本机已签名安装包及其临时副本，另会在 `.build` 生成窗口截图。`--check` 读取设备信息和到期日。`--dry-run` 还会调用 Xcode 编译并校验签名，允许 Xcode 更新描述文件。两者均不会在 iPad 上安装应用。双击应用会走完整流程，符合条件时直接覆盖安装，最后再次读取 iPad 上的应用版本和到期日。

## 文件与资源

- [Sources](../Sources) 采用 Xcode 的同步文件夹，新增 Swift 文件自动加入目标。[Tests](../Tests) 与 [Tools](../Tools) 中的命令行入口不会一起打包。参见 [Apple 的工程文件夹说明](https://developer.apple.com/documentation/xcode/managing-files-and-folders-in-your-xcode-project)。
- [Assets](../Assets) 作为一个完整文件夹加入 Copy Bundle Resources，保留 `Audio`、`Parser`、`Sounds` 子目录和 `catalog.sqlite`。解析器源码及许可一起进入安装包。构建过程中无需联网下载依赖。
- [Brand.xcassets](Brand.xcassets) 含原 Logo 的 iOS 单尺寸图标和 macOS 十个规格。iOS 图标的透明部分填充白色，Mac 图标保留原透明通道。原始 Logo 文件保持不变。命令行构建可直接使用 [StringMate.icns](StringMate.icns)。
- [Info.plist](Info.plist) 用 Viewer 身份声明八个扩展名，文件通过系统“打开方式”送到应用的 `onOpenURL`。普通 XML 与地理位置 GPX 仍须通过曲谱结构校验。系统打开入口和独立的分享扩展是两项不同的能力，当前工程配置了前者。参见 [Apple 文档类型声明](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledocumenttypes)。
- 通过 [SwiftUI 文件选择器](https://developer.apple.com/documentation/swiftui/view/fileimporter%28ispresented%3Aallowedcontenttypes%3Aallowsmultipleselection%3Aoncompletion%3A%29) 选择已启用的 iCloud Drive 或本地文件，读取完成后释放授权。[Mac.entitlements](Mac.entitlements) 启用应用沙盒、麦克风和[用户所选文件的读写](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.files.user-selected.read-write)，写权限供用户指定的备份和导出路径使用。此工程没有配置 CloudKit 同步容器。
- iOS 声明后台音频及麦克风用途。调音与音高跟练需在运行时获取用户同意。

## 已验证与待验证

以下三项检查已通过。静态验证覆盖工程对象间引用、目标与方案、资源目录、19 个录音、八个文件格式与图标尺寸。本机已通过 Xcode 编译、签名并安装到 iPad Pro。iPhone 真机和过期后的实际续签仍待验证。

```sh
plutil -lint StringMate.xcodeproj/project.pbxproj Apple/Info.plist Apple/Mac.entitlements
xmllint --noout StringMate.xcodeproj/xcshareddata/xcschemes/StringMate.xcscheme
swift -module-cache-path /private/tmp/StringMateImportCache Apple/verify.swift
```
