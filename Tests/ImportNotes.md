# 导入和播放测试

从项目根目录运行 `Tools/ImportChecks.sh` 可测试合成的 MusicXML 正反例，覆盖变调夹、弦品、重复路线和分段、歌词轮次、速度变化、三连音、推算和无法推算的音符。

八格式测试需要自备可读的八份原谱。示例使用本机四份 GP 曲谱和 alphaTab 上游测试目录的四份文件。测试样本不随应用发布。以下命令中的 `fixtures` 指向上游提交 [febdb663 的 test-data](https://github.com/CoderLine/alphaTab/tree/febdb6633cd9be1817e16406f4ea3de50ea02c8a/packages/alphatab/test-data) 所对应的本地文件夹。

```zsh
fixtures=/private/tmp/SM-AlphaTab
samples=(
  "../../AI/真的爱你/真的爱你 - Beyond.gp"
  ../../gp谱/初学练习/{虫儿飞独奏.gp3,生日歌.gp4,心愿.gp5}
  "$fixtures/guitarpro6/serenade.gpx"
  "$fixtures/musicxml-musescore4/03d-Rhythm-DottedDurations-Factors.musicxml"
  "$fixtures/musicxml-samples/Chant.mxl"
  "$fixtures/musicxml-samples/Dichterliebe01.xml"
)
Tools/ImportChecks.sh "${samples[@]}"
Tools/test.sh intake "${samples[@]}"
Tools/ImportPlayback.sh "${samples[@]}"
```

| 上游文件 | SHA-256 |
| --- | --- |
| serenade.gpx | 36b415d317838e8a1132488ff52eb52ecabc24af0428742f1fcf597bc901a014 |
| 03d-Rhythm-DottedDurations-Factors.musicxml | f186b014e3cde5e7a1c4899e671c2d43c51ab487810697df12b31c84aad539c3 |
| Chant.mxl | a59b59d8ace4fab6fd4ec328b5e7092985f0f4bc4f1f6a2a83901d02d8853c20 |
| Dichterliebe01.xml | ab32898a8000da9d1f9bd165023af83f3ab8afe0d179dc3604fffa5018a52d8a |

播放测试先保存原件和解析结果，再通过新的 SQLite 连接读取，比较字节，逐轨选取可演奏区间进行离线 PCM 渲染。检查样本有限、振幅范围、每次循环非静音、实时变速时谱面位置连续、三次 A–B 循环准确停止。测试不需要扬声器。音频非静音测试无法证明乐曲全程和原乐谱听感一致。
