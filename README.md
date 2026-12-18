# 弦伴 StringMate

在 Mac 上整理曲谱，在 iPad 上边看边弹。弦伴内置 19 首曲目和随谱参考录音，支持导入 Guitar Pro 和 MusicXML 文件，离线看谱、变速跟练和记录进度。

**[下载 1.0.0](https://github.com/timechuchen/StringMate/releases/tag/1.0.0)**　·　[安装与续签](Docs/安装与续签.md)　·　[图文使用指南](Docs/使用指南.md)　·　[备份与同步](Docs/使用指南.md#备份与同步)

![《真的爱你》的指弹谱、歌词、和弦与同步指板](Preview/reader.png)

## 下载与安装

使用有仓库访问权限的 GitHub 账户登录后下载。更新前请从「我的 → 备份、恢复与原格式导出」保存重要记录。

| 设备 | 1.0.0 安装包 | 安装方式 |
| --- | --- | --- |
| Apple 芯片 Mac · macOS 14 及以上 | [下载 ZIP](https://github.com/timechuchen/StringMate/releases/download/1.0.0/StringMate-1.0.0-macOS-arm64.zip) | 解压，拖入「应用程序」。本地签名，未经 Apple 公证。 |
| 已登记的 iPad · iPadOS 17 及以上 | [下载 IPA](https://github.com/timechuchen/StringMate/releases/download/1.0.0/StringMate-1.0.0-iPadOS.ipa) | 在 Mac 上使用 Xcode 安装。仅适用于签名授权的 iPad。 |

**iPad 开发包的签名截至 2026 年 12 月 25 日 18:38（北京时间）。** 到期后，重新下载同一个 IPA 无法延长有效期。请保留 iPad 上的弦伴，在原 Mac 上运行「弦伴一键续签」。详见[续签步骤](Docs/安装与续签.md#给-ipad-续签)。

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
- Guitar Pro 解析使用 [alphaTab](Assets/Parser/NOTICE.txt)，乐器采样使用 [Sonivox](Assets/Sounds/NOTICE.txt)。第三方许可随资源提供。仓库和安装包供个人使用，含曲谱、录音和设备绑定的签名信息，请保持私有。
