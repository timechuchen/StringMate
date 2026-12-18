import SwiftUI

struct PracticeTempo: View {
    @Binding var bpm: Double
    let original: Double
    let compact: Bool
    let showSettings: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            adjust(-1)
            Button(action: showSettings) {
                VStack(spacing: 1) {
                    Text(compact ? decimal(bpm) : "\(decimal(bpm)) BPM").font(.subheadline.bold())
                    Text(compact ? "BPM" : "\(decimal(bpm / original))×")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                .frame(width: compact ? 48 : 68, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("练习速度")
            .accessibilityValue("\(decimal(bpm)) BPM")
            .help("练习速度 · 输入 BPM、选择倍速或恢复原速")
            adjust(1)
        }
        .buttonStyle(.plain)
        .background {
            Capsule(style: .circular).fill(Color.sky.opacity(0.10))
                .overlay(Capsule(style: .circular).strokeBorder(Color.sky.opacity(0.28), lineWidth: 0.75))
                .frame(height: 38)
        }
    }

    private func adjust(_ step: Double) -> some View {
        let faster = step > 0
        let label = faster ? "加速" : "减速"
        return Button {
            bpm = min(300, max(20, bpm + step))
        } label: {
            Image(systemName: faster ? "plus" : "minus")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.sky)
                .frame(width: compact ? 32 : 44, height: 44).contentShape(Rectangle())
        }
        .buttonRepeatBehavior(.enabled)
        .disabled(faster ? bpm >= 300 : bpm <= 20)
        .accessibilityLabel(label)
        .accessibilityHint("每次调整 1 BPM，长按连续调整")
        .help("\(label) 1 BPM，长按连续调整")
        #if os(macOS)
            .keyboardShortcut(faster ? .upArrow : .downArrow, modifiers: [])
        #endif
    }
}

struct BPMField: View {
    @Binding var value: Double
    @Local private var input = ""
    @Local private var taps = [Date]()
    @Local private var held: Task<Void, Never>?
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                nudge(-5)
                nudge(-1)
                VStack(spacing: 0) {
                    TextField("BPM", text: $input).textFieldStyle(.plain)
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
                        .onChange(of: input) { _, text in
                            if let n = Int(text), (20...300).contains(n), Double(n) != value { value = Double(n) }
                        }.onSubmit { input = decimal(value) }
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                    Text("BPM").font(.caption).foregroundStyle(.secondary)
                }
                nudge(1)
                nudge(5)
            }
            if input != decimal(value) { Text("请输入 20 至 300 的整数").font(.caption).foregroundStyle(.orange) }
            Slider(value: Binding(get: { min(max(value, 20), 300) }, set: { value = $0 }), in: 20...300, step: 1)
            HStack {
                Button("点击测速 · TAP") {
                    let now = Date()
                    if let last = taps.last, now.timeIntervalSince(last) > 3 { taps = [] }
                    taps.append(now)
                    taps = Array(taps.suffix(7))
                    if taps.count > 1 { set(60 * Double(taps.count - 1) / max(0.1, now.timeIntervalSince(taps[0]))) }
                }.buttonStyle(.bordered).controlSize(.large)
                Spacer()
                ZStack {
                    Circle().fill(Color.sky.opacity(0.1))
                    Circle().trim(from: 0, to: min(max((value - 20) / 280, 0), 1)).stroke(
                        Color.sky, style: .init(lineWidth: 4, lineCap: .round)
                    ).rotationEffect(.degrees(-90))
                    Image(systemName: "dial.medium").font(.title2).foregroundStyle(Color.sky)
                }.frame(width: 58, height: 58).contentShape(Circle()).gesture(
                    DragGesture(minimumDistance: 0).onChanged { gesture in
                        let p = gesture.location
                        let a = atan2(p.x - 29, 29 - p.y)
                        set(20 + (a < 0 ? a + 2 * Double.pi : a) * 280 / (2 * Double.pi))
                    }
                ).accessibilityLabel("速度旋钮")
            }
        }.padding(.vertical, 6)
            .onChange(of: value, initial: true) { _, v in input = decimal(v) }
            .onDisappear { held?.cancel() }
    }
    private func set(_ v: Double) {
        value = min(300, max(20, v.rounded()))
        input = decimal(value)
    }
    private func nudge(_ step: Int) -> some View {
        Text(step > 0 ? "+\(step)" : "\(step)").font(.headline).frame(width: 39, height: 44).background(
            .thinMaterial, in: Circle()
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { _ in
                guard held == nil else { return }
                set(value + Double(step))
                held = Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    while !Task.isCancelled {
                        set(value + Double(step))
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
            }.onEnded { _ in
                held?.cancel()
                held = nil
            }
        )
        .accessibilityAddTraits(.isButton).accessibilityAction { set(value + Double(step)) }
    }
}
struct SpeedPanel: View {
    let original: Double
    @Binding var config: AudioConfig
    let rates: [Double] = [0.25, 0.5, 0.6, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 2]
    var body: some View {
        VStack {
            SheetTitle("练习速度")
            ScrollView {
                VStack(spacing: 18) {
                    BPMField(value: $config.bpm)
                    HStack {
                        Text("原速 \(decimal(original)) BPM  ·  \(decimal(config.bpm/original))×")
                        Spacer()
                        Button("恢复原速") {
                            config.bpm = original
                            config.fixed = false
                            config.step = 0
                        }
                    }
                    Picker("速度模式", selection: $config.fixed) {
                        Text("保留原谱变速").tag(false)
                        Text("固定 BPM").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74))]) {
                        ForEach(rates, id: \.self) { rate in
                            Button {
                                config.bpm = original * rate
                            } label: {
                                Text(decimal(rate) + "×").frame(maxWidth: .infinity, minHeight: 35)
                            }.buttonStyle(.bordered).tint(
                                abs(config.bpm - original * rate) < 0.01 ? Color.sky : Color.secondary)
                        }
                    }
                    Text("速度实时生效。循环提速可在「循环」中设置。").font(.caption).foregroundStyle(.secondary)
                }.padding(23)
            }
        }.modal(460, 565)
    }
}
struct DisplayPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack {
            SheetTitle("谱面与指板")
            Form {
                Section(studio.state.simple ? "简谱＋和弦" : "指弹谱") {
                    Toggle("显示歌词", isOn: $studio.state.paper.lyrics)
                    if !studio.state.simple {
                        Toggle("显示数字简谱", isOn: $studio.state.paper.numbers)
                        Toggle("显示和弦", isOn: $studio.state.paper.chords)
                    }
                    Toggle("显示手型提示", isOn: $studio.state.paper.board)
                    Toggle("自动滚谱", isOn: $studio.state.paper.follow)
                    if studio.state.paper.follow { Toggle("整页翻谱", isOn: $studio.state.paper.pageTurn) }
                    Picker("每行小节数", selection: $studio.state.paper.columns) {
                        Text("自动").tag(0)
                        ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                    }.pickerStyle(.segmented)
                    LabeledContent("字号 \(Int(studio.state.paper.size*100))%") {
                        Slider(value: $studio.state.paper.size, in: 0.75...1.6, step: 0.05)
                    }
                    LabeledContent("行距") { Slider(value: $studio.state.paper.spacing, in: 0...44) }
                }
                Section("动态手型") {
                    if studio.timeline?.hasChords == true {
                        Picker("手型提示", selection: $studio.state.hand.showChanges) {
                            Text("和弦转换").tag(true)
                            Text("动态指板").tag(false)
                        }
                    }
                    HandSettings(options: $studio.state.hand)
                }
            }.formStyle(.grouped)
        }.modal(480, 650)
    }
}

struct MixPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack {
            SheetTitle("音轨与节拍")
            if let t = studio.timeline {
                Form {
                    Section("显示音轨") {
                        Picker("跟练轨", selection: Binding(get: { t.track }, set: studio.selectTrack)) {
                            ForEach(t.score.tracks.indices, id: \.self) { i in
                                Text("\(i+1) · \(t.score.tracks[i].name)").tag(i)
                            }
                        }
                        melodyPicker(t)
                        Text(t.score.tracks[t.track].source).font(.caption).foregroundStyle(.secondary)
                    }
                    Section("播放") {
                        if t.score.audio != nil {
                            Picker("音源", selection: $studio.state.audio.reference) {
                                Text("参考录音").tag(true)
                                Text("按谱发声").tag(false)
                            }.pickerStyle(.segmented)
                        }
                        LabeledContent("总音量") { Slider(value: $studio.state.audio.volume, in: 0...1) }
                        if !studio.state.audio.reference {
                            Picker("吉他音色", selection: $studio.state.audio.timbre) {
                                Text("钢弦木吉他").tag(0)
                                Text("尼龙弦").tag(1)
                                Text("电吉他").tag(2)
                            }
                            Picker("混音", selection: $studio.state.audio.mix) {
                                Text("跟练轨").tag(0)
                                Text("全部音轨").tag(1)
                                Text("旋律").tag(2)
                                Text("低音").tag(3)
                                Text("静音看谱").tag(4)
                                if t.score.tracks.count > 1 { Text("伴奏").tag(5) }
                            }
                            ForEach(t.score.tracks.indices, id: \.self) { i in
                                let tr = t.score.tracks[i]
                                HStack {
                                    Text("\(i+1) · \(tr.name)").lineLimit(1)
                                    Slider(
                                        value: Binding(
                                            get: { studio.state.audio.levels[i] ?? (tr.muted && i != t.track ? 0 : 1) },
                                            set: { studio.state.audio.levels[i] = $0 }), in: 0...1)
                                    Button(studio.state.audio.solo == i ? "取消独奏" : "独奏") {
                                        studio.state.audio.solo = studio.state.audio.solo == i ? nil : i
                                    }
                                }
                            }
                        } else {
                            Text("切换到按谱发声后，可调音色、独奏与分轨音量。").font(.caption)
                        }
                        Button("静音看谱") {
                            studio.state.audio.reference = false
                            studio.state.audio.mix = 4
                            studio.state.audio.click = false
                        }
                        Button("只听节拍器") {
                            studio.state.audio.reference = false
                            studio.state.audio.mix = 4
                            studio.state.audio.click = true
                        }
                    }
                    Section("跟随原谱拍号") {
                        Toggle("节拍器", isOn: $studio.state.audio.click)
                        Picker("准备拍", selection: $studio.state.audio.countIn) {
                            Text("关闭").tag(0)
                            ForEach([1, 2, 4], id: \.self) { Text("\($0) 小节").tag($0) }
                        }
                        ClickSettings(config: $studio.state.audio)
                    }
                }.formStyle(.grouped)
            }
        }.modal(500, 650)
    }
    func melodyPicker(_ t: Timeline) -> some View {
        let tracks = t.score.tracks
        let automatic = t.score.defaultMelody(for: t.track)
        return Picker(
            "简谱轨",
            selection: Binding<Int?>(
                get: { studio.state.automaticMelody == true ? nil : t.melody }, set: studio.selectMelody)
        ) {
            Text("自动 · 第 \(automatic+1) 轨\(tracks[automatic].hasLyrics ? "（含歌词）" : "")").tag(nil as Int?)
            ForEach(tracks.indices, id: \.self) { i in
                Text("\(i+1) · \(tracks[i].name)\(tracks[i].hasLyrics ? "（含歌词）" : "")").tag(Optional(i))
            }
        }
        .disabled(tracks.count == 1)
    }
}
struct ClickSettings: View {
    @Binding var config: AudioConfig
    var body: some View {
        Picker("细分", selection: $config.subdivision) {
            Text("每拍").tag(1)
            Text("二等分").tag(2)
            Text("三连音").tag(3)
            Text("四等分").tag(4)
        }
        Picker("节拍音色", selection: $config.clickTone) {
            Text("木鱼").tag(0)
            Text("电子").tag(1)
            Text("沙锤").tag(2)
        }
        LabeledContent("节拍音量") { Slider(value: $config.clickVolume, in: 0...1) }
    }
}

struct LoopPanel: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    let line: Timeline
    let tick: Int
    let select: () -> Void
    @Local var start = 0
    @Local var end = 0
    @Local var label = ""
    var config: AudioConfig { studio.state.audio }
    var body: some View {
        let sec = line.sectionIndex(tick)
        let i = line.index(tick)
        VStack {
            SheetTitle("循环练习")
            Form {
                Section("选择范围") {
                    Button("当前小节 · 第 \(line.bars[i].number) 小节") { range(i, i) }
                    Button("当前段落 · " + line.sections[sec].name) {
                        apply(
                            line.sections[sec].tick,
                            sec + 1 < line.sections.count ? line.sections[sec + 1].tick : line.total)
                    }
                    Button("整曲循环") { apply(0, line.total) }
                    Button("在谱上点选 A–B", action: select)
                    Stepper("起点 · 演奏第 \(start+1) 小节", value: $start, in: 0...end)
                    Stepper("终点 · 演奏第 \(end+1) 小节", value: $end, in: start...(line.bars.count - 1))
                    Button("应用小节范围") { range(start, end) }
                }.buttonStyle(.borderless)
                Section("每轮设置") {
                    Stepper(
                        config.repeats == 0 ? "无限循环" : "总共 \(config.repeats) 遍", value: $studio.state.audio.repeats,
                        in: 0...999)
                    Stepper("间隔 \(Int(config.rest)) 秒", value: $studio.state.audio.rest, in: 0...120)
                    Toggle("每轮使用准备拍", isOn: $studio.state.audio.loopCountIn)
                    Toggle(
                        "渐进提速",
                        isOn: Binding(
                            get: { config.step > 0 },
                            set: { flag in
                                studio.state.audio.step = flag ? 5 : 0
                                if flag {
                                    if config.a == nil { apply(0, line.total) }
                                    studio.state.audio.target = min(300, max(Int(config.bpm) + 5, 120))
                                }
                            }))
                    if config.step > 0 {
                        Stepper("开始 \(decimal(config.bpm)) BPM", value: $studio.state.audio.bpm, in: 20...300)
                        Stepper("目标 \(config.target) BPM", value: $studio.state.audio.target, in: 20...300)
                        Stepper("每次增加 \(config.step) BPM", value: $studio.state.audio.step, in: 1...30)
                        Stepper("每档 \(config.every) 遍", value: $studio.state.audio.every, in: 1...50)
                        Text("达到目标后保持速度，按总遍数结束。").font(.caption)
                    }
                }
                if let a = config.a, let b = config.b {
                    Section("已选演奏第 \(line.index(a)+1) 至 \(line.index(b-1)+1) 小节") {
                        TextField("区间名称", text: $label)
                        Button("保存到常练区间") {
                            let name = label.isEmpty ? line.sections[line.sectionIndex(a)].name : label
                            studio.state.marks.append(
                                RangeMark(label: name, start: a, end: b, short: line.short, track: line.track))
                            dismiss()
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Button("关闭循环") {
                    studio.state.audio.a = nil
                    studio.state.audio.b = nil
                    studio.state.audio.step = 0
                    dismiss()
                }
                Spacer()
                Button("开始练习") {
                    if config.a == nil { range(start, end) }
                    studio.player.seek(config.a ?? 0)
                    studio.reading = false
                    studio.player.play()
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }.padding()
        }.modal(490, 640).onAppear {
            start = line.index(config.a ?? tick)
            end = max(start, line.index((config.b ?? tick + 1) - 1))
        }
    }
    func apply(_ a: Int, _ b: Int) {
        var c = config
        c.a = a
        c.b = b
        studio.state.audio = c
        start = line.index(a)
        end = line.index(b - 1)
        studio.player.seek(a)
    }
    func range(_ i: Int, _ j: Int) { apply(line.starts[i], line.starts[j] + line.bars[j].ticks) }
}
struct HelpPanel: View {
    var body: some View {
        VStack(alignment: .leading) {
            SheetTitle("跟练帮助")
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("看谱").font(.headline)
                    Text("最上方是 1 弦。六线谱中的数字是品位，0 为空弦。竖线连接同时拨响的弦。括号里的延音不用再拨。H 击弦，P 勾弦，S 滑音。")
                    Text("换和弦").font(.headline)
                    Text("选「和弦转换」查看换和弦的拍点。绿色的手指可以保留，箭头指向新位置。「回位」表示中途会离开，换和弦时再按回原位。点「练这次转换」可以单独循环这两个手型。")
                    Text("看指板").font(.headline)
                    Text("圆圈数字是手指编号，1 至 4 依次为食指至小指，T 为拇指。蓝色表示保持，金色为当前拨响，虚线圈提示下一位置。点标记看详情，点和弦图单练。")
                    Text("调速度").font(.headline)
                    Text("点左下角的 − 或 ＋，每次调整 1 BPM，长按可连续调整。点数字可输入速度、选择倍速或恢复原速。")
                    Text("练难点").font(.headline)
                    Text("点音符或歌词跳转。循环中选「在谱上点选 A–B」，依次选择首尾音。节拍器、准备拍和静音练习在音轨与混音面板内。")
                    #if os(macOS)
                        Text("空格播放或暂停，左右键跳小节，上下键调速度，M 开关节拍器，R 循环当前小节。")
                    #endif
                }.padding(22)
            }
        }.modal(440, 470)
    }
}
