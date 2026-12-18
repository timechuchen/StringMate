# 弦伴 StringMate

在 Mac 上整理曲谱，在 iPad 上边看边弹。弦伴内置 19 首曲目和随谱参考录音，支持导入 Guitar Pro 和 MusicXML 文件，离线看谱、变速跟练和记录进度。

**[下载 Mac 版 1.0.1](https://github.com/timechuchen/StringMate/releases/download/1.0.1/StringMate-1.0.1-macOS-arm64.zip)**　·　[发布说明](https://github.com/timechuchen/StringMate/releases/tag/1.0.1)　·　[安装与续签](Docs/安装与续签.md)　·　[图文使用指南](Docs/使用指南.md)　·　[备份与同步](Docs/使用指南.md#备份与同步)

![《远方》第 53 小节，Am 换到 B7 时保留无名指，左下角可直接调节 BPM](Preview/chord-change.png)

## 1.0.1 更新

- **边弹边调速**　在播放栏点「−」或「＋」微调 1 BPM，长按可连续调整。点速度数字可直接输入目标值。
- **看清下一次换和弦**　上图中，Am 换到 B7 时，无名指留在 3 弦 2 品。跟着箭头移动食指和中指，再按下小指。点「练这次转换」可半速或循环练这两个手型，也可以随时切回动态指板。
- **自动找到歌词**　跟练轨和简谱轨可以分开选。导入预览会提示歌词所在的音轨和起始小节，反复段与不同结尾会切换对应的歌词。
- **修正 Guitar Pro 简谱八度**　按原谱的记谱音高标出高低音点，播放保留实际音高。已有曲目会从本机保存的原谱更新，无需重新导入。

## 下载与安装

更新前请从「我的 → 备份、恢复与原格式导出」保存重要记录。

| 设备 | 1.0.1 下载 | 安装方式 |
| --- | --- | --- |
| Apple 芯片 Mac · macOS 14 及以上 | [下载 ZIP](https://github.com/timechuchen/StringMate/releases/download/1.0.1/StringMate-1.0.1-macOS-arm64.zip) · [SHA-256 校验文件](https://github.com/timechuchen/StringMate/releases/download/1.0.1/SHA256SUMS.txt) | 退出旧版，解压后拖入「应用程序」。本地签名，未经 Apple 公证。 |
| iPad · iPadOS 17 及以上 | [下载源码](https://github.com/timechuchen/StringMate/archive/refs/tags/1.0.1.zip) | 用 Mac 上的 Xcode [为自己的 iPad 签名安装](Docs/安装与续签.md#换设备或更换-mac)。 |

1.0.1 不公开分发绑定设备的 IPA。已通过个人团队安装的 iPad 用户，请保留原应用，按[续签步骤](Docs/安装与续签.md#给-ipad-续签)更新。

## 第一次练琴

1. 在「曲谱库」找到《真的爱你》，点曲名打开谱面。点右侧播放键可先试听。
2. 切换「指弹谱」或「简谱＋和弦」。点歌词或音符跳到要练的位置，点左下角 BPM 降到 60。
3. 点「循环 → 当前小节 → 开始练习」。弹稳后，试试[从 60 逐步练到 75 BPM](Docs/使用指南.md#把难点从-60-练到-75-bpm)。

| 想做什么 | 从这里开始 |
| --- | --- |
| 加入自己的谱子 | [导入文件、选择音轨、创建歌单](Docs/使用指南.md#导入与歌单) |
| 看清每一小节 | [简谱、六线谱、字号与翻页](Docs/使用指南.md#看谱) |
| 练会一个难点 | [循环、伴奏、节拍器](Docs/使用指南.md#播放与循环) · [指板与手型](Docs/使用指南.md#指板与手型) |
| 安排每日练习 | [调音、弹奏识别与练习日历](Docs/使用指南.md#调音与练习记录) |
| 在两台设备上接着练 | [备份、恢复与手动同步](Docs/使用指南.md#备份与同步) |
| 查找操作 | [Mac 快捷键](Docs/使用指南.md#快捷键) · [常见问题](Docs/使用指南.md#常见问题) |

## 工程与资源

- [构建、签名与打包](Apple/README.md) · [开发与测试记录](Docs/开发与测试.md) · [导入测试](Tests/ImportNotes.md) · [同步测试](Tests/SyncChecks.md)
- 原生 Swift 工程位于 [StringMate.xcodeproj](StringMate.xcodeproj)，界面与播放逻辑在 [Sources](Sources)，曲谱及音频在 [Assets](Assets)，构建和续签工具在 [Tools](Tools)。
- Guitar Pro 解析使用 [alphaTab](Assets/Parser/NOTICE.txt)，乐器采样使用 [Sonivox](Assets/Sounds/NOTICE.txt)。第三方许可随资源提供。请勿提交个人签名配置、设备描述文件或练习备份。
