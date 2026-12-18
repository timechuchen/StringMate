import SwiftUI

enum PracticeSheet: String, Identifiable {
    case tempo, mix, loop, view, hand, help, feedback
    var id: String { rawValue }
}

struct PracticeScreen: View {
    @EnvironmentObject var studio: Studio
    let line: Timeline
    @ObservedObject var player: AudioPlayer
    @Local private var panel: PracticeSheet?
    @Local private var immersion = false
    @Local private var choosing = false
    @Local private var anchor: Int?
    @Local private var handAt = 0
    @Local private var handTarget: Int?
    @Local private var drag: Double?
    @Local private var resume = false
    private var cfg: AudioConfig { studio.state.audio }
    private var tick: Int { drag.map { Int($0) } ?? player.tick }
    private var i: Int { line.index(tick) }
    private var section: Int { line.sectionIndex(tick) }
    private var bar: Bar { line.bars[i] }
    private var song: Score { line.score }
    private var track: Track { song.tracks[line.track] }
    private var canCompare: Bool { studio.state.paper.board && line.hasChords && !immersion }
    private var tempoText: String {
        let local = line.originalBPM(tick)
        if cfg.fixed || local == song.bpm { return "\(decimal(cfg.bpm)) BPM" }
        return "当前 \(decimal(cfg.bpm * local / song.bpm)) BPM"
    }
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 720
            let flat = geo.size.height < 520
            let small = geo.size.height < 730
            VStack(spacing: flat ? 1 : 6) {
                header(wide, flat)
                if !immersion && !flat {
                    HStack {
                        sections
                        if canCompare {
                            Picker("手型提示", selection: $studio.state.hand.showChanges) {
                                Text("和弦转换").tag(true)
                                Text("动态指板").tag(false)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: wide ? 178 : 148)
                        }
                    }
                }
                if studio.state.paper.board && !immersion {
                    HandBoard(
                        timeline: line, tick: tick, options: $studio.state.hand, a: cfg.a, b: cfg.b,
                        finalLap: cfg.repeats > 0 && player.laps + 1 >= cfg.repeats,
                        onTransition: canCompare && studio.state.hand.showChanges ? practiceTransition : nil,
                        onHand: showHand
                    )
                    .frame(height: flat ? 110 : small ? 124 : 150)
                }
                if choosing { chooseBanner } else if !flat && !immersion { status }
                ScorePaper(
                    timeline: line, tick: tick, options: $studio.state.paper, a: cfg.a, b: cfg.b,
                    highlight: studio.state.hand.currentColor, onSeek: seek, onHand: showHand
                )
                .background(.background, in: RoundedRectangle(cornerRadius: 14))
                .clipShape(.rect(cornerRadius: 14))
                .overlay {
                    if player.count > 0 || player.resting {
                        Text(player.resting ? "休息" : "\(player.count)")
                            .font(.largeTitle.bold()).padding(20).pane().allowsHitTesting(false)
                    }
                }
                controls(wide, flat, width: geo.size.width)
            }.padding(.horizontal, wide ? 19 : 7).padding(.bottom, 5).padding(.top, flat ? 0 : 4)
        }
        .onAppear {
            if let at = studio.handRequest {
                studio.handRequest = nil
                showHand(at)
            }
        }
        .onChange(of: panel) { _, item in if item != nil { studio.stopTiming() } }
        .onDisappear { studio.stopTiming() }
        .sheet(item: $panel) { sheet in
            switch sheet {
            case .hand: ShapePanel(line: line, tick: handAt, targetTick: handTarget)
            case .loop:
                LoopPanel(line: line, tick: tick) {
                    player.pause()
                    anchor = nil
                    choosing = true
                    panel = nil
                }
            case .tempo: SpeedPanel(original: song.bpm, config: $studio.state.audio)
            case .view: DisplayPanel()
            case .mix: MixPanel()
            case .help: HelpPanel()
            case .feedback: FeedbackPanel(line: line)
            }
        }
        #if os(macOS)
            .background {
                Group {
                    Button("上一小节") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button("下一小节") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                    Button("节拍器") { studio.state.audio.click.toggle() }.keyboardShortcut("m", modifiers: [])
                    Button("小节循环") {
                        if cfg.a != nil { clearLoop() } else { setLoop(line.starts[i], line.starts[i] + bar.ticks) }
                    }.keyboardShortcut("r", modifiers: [])
                }.frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
            }
        #endif
    }
    func header(_ wide: Bool, _ flat: Bool) -> some View {
        let stack =
            wide || flat || immersion ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
        return stack {
            HStack(spacing: 6) {
                RoundButton(icon: "chevron.down", label: "返回并收起", size: 33) {
                    studio.stopTiming()
                    studio.persist()
                    studio.expanded = false
                }
                if studio.timing {
                    Button {
                        studio.stopTiming()
                    } label: {
                        Label(clockText(studio.timedSeconds), systemImage: "stop.circle.fill")
                            .monospacedDigit().foregroundStyle(Color.sky)
                    }.buttonStyle(.plain).help("停止自由计时")
                } else if !immersion {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(studio.title(song)).lineLimit(1).font(.system(size: wide ? 20 : 17, weight: .bold))
                        if !flat {
                            Text(
                                "\(studio.artist(song)) · \(song.key) 调 · \(song.shapeKey) 指法 · \(track.capo==0 ? "不夹":"夹 \(track.capo) 品") · \(bar.meter) · \(tempoText)"
                            )
                            .font(.caption).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                if !flat && !immersion {
                    RoundButton(icon: studio.state.favorite ? "heart.fill" : "heart", label: "收藏", size: 32) {
                        studio.favorite(song)
                    }
                }
                more
            }
            HStack(spacing: 6) {
                Picker("谱面", selection: $studio.state.simple) {
                    Text("指弹谱").tag(false)
                    Text("简谱＋和弦").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: wide || flat ? 204 : .infinity)
                if song.practice != song.order && !song.practice.isEmpty && !flat && !immersion {
                    Button {
                        studio.changeVersion()
                        choosing = false
                        anchor = nil
                    } label: {
                        HStack(spacing: 4) {
                            Text(line.short ? "练习版" : "完整演奏")
                            Image(systemName: "arrow.left.arrow.right")
                        }
                        .font(.caption.weight(.semibold)).padding(.horizontal, 9).frame(height: 34).pane(12)
                    }.buttonStyle(.plain)
                }
                RoundButton(
                    icon: immersion ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: "沉浸模式", size: 32
                ) {
                    immersion.toggle()
                }
            }
        }
    }
    var more: some View {
        Menu {
            Button("谱面与指板设置", systemImage: "textformat.size") { panel = .view }
            if canCompare {
                Button(studio.state.hand.showChanges ? "显示动态指板" : "显示和弦转换", systemImage: "arrow.left.arrow.right") {
                    studio.state.hand.showChanges.toggle()
                }
            }
            Button("练这个手型", systemImage: "hand.raised") { showHand(tick) }
            Button("音轨与混音", systemImage: "slider.horizontal.3") { panel = .mix }
            Button("节拍器与准备拍", systemImage: "metronome") { panel = .mix }
            Button(studio.timing ? "结束自由练习计时" : "自由看谱 · 开始计时", systemImage: "timer") {
                if studio.timing { studio.stopTiming() } else { studio.startTiming() }
            }
            Button("弹奏识别", systemImage: "mic") {
                player.pause()
                panel = .feedback
            }
            Button("从头播放", systemImage: "backward.end.fill") {
                clearLoop()
                studio.reading = false
                player.seek(0)
                player.play()
            }
            Button("上一段落") { jump(-1) }
            Button("下一段落") { jump(1) }
            if song.practice != song.order && !song.practice.isEmpty {
                Button(line.short ? "切换到完整演奏" : "切换到练习版") { studio.changeVersion() }
            }
            Button("跟练帮助", systemImage: "questionmark.circle") { panel = .help }
            #if os(macOS)
                Button("窗口全屏") { NSApp.keyWindow?.toggleFullScreen(nil) }
            #endif
            Button("结束跟练", role: .destructive) { studio.close() }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title2).frame(width: 34, height: 40)
        }
        .iconMenu().fixedSize().help("更多操作")
    }
    var sections: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(line.sections.indices, id: \.self) { j in
                        let s = line.sections[j]
                        Button {
                            seek(s.tick)
                        } label: {
                            Text(s.name).font(.subheadline.weight(j == section ? .semibold : .regular))
                                .foregroundStyle(j == section ? Color.white : Color.primary)
                                .padding(.horizontal, 13).frame(height: 30)
                                .background(j == section ? Color.sky : .secondary.opacity(0.07), in: Capsule())
                        }.buttonStyle(.plain).id(j)
                            .contextMenu {
                                Button("循环这段") {
                                    setLoop(
                                        s.tick, j + 1 < line.sections.count ? line.sections[j + 1].tick : line.total)
                                }
                                Button(studio.state.mastered.contains(s.name) ? "取消掌握标记" : "标记已掌握") {
                                    if !studio.state.mastered.insert(s.name).inserted {
                                        studio.state.mastered.remove(s.name)
                                    }
                                }
                            }
                    }
                }
            }.onChange(of: section, initial: true) { _, j in
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(j, anchor: .center) }
            }
        }
    }
    var status: some View {
        HStack(spacing: 8) {
            Text("第 \(bar.number) 小节 · \(i+1)/\(line.bars.count)").monospacedDigit().font(.caption)
            if studio.state.paper.lyrics { LyricLine(line: line, tick: tick, seek: seek) }
            Spacer(minLength: 0)
            if !line.hasChords { Text("原谱未标注和弦").font(.caption) }
            if player.beat > 0 && cfg.click {
                Text("拍 \(player.beat)").font(.caption.bold()).foregroundStyle(Color.sky)
            }
            Text(track.source).lineLimit(1).font(.caption2)
        }.foregroundStyle(.secondary).padding(.horizontal, 5).frame(height: 22)
    }
    var chooseBanner: some View {
        HStack {
            Text(anchor == nil ? "点选循环起点" : "点选循环末音，选到的末音也会播放").font(.subheadline)
            Spacer()
            Button("取消") {
                choosing = false
                anchor = nil
            }
        }
    }
    func controls(_ wide: Bool, _ flat: Bool, width: CGFloat) -> some View {
        let spacious = width >= 900
        let compact = width < 370
        let spacing: CGFloat = spacious ? 10 : 1
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(clockText(line.seconds(tick, bpm: cfg.bpm, fixed: cfg.fixed)))
                Slider(value: Binding(get: { Double(tick) }, set: { drag = $0 }), in: 0...Double(max(1, line.total))) {
                    moving in
                    if moving {
                        resume = player.playing
                        player.pause()
                    } else {
                        let t = tick
                        drag = nil
                        seek(t)
                        if resume { player.play() }
                    }
                }.overlay(alignment: .bottom) {
                    GeometryReader { g in
                        let w = max(1, g.size.width - 16) / CGFloat(line.total)
                        ForEach(line.sections.dropFirst(), id: \.self) { mark in
                            Capsule().fill(.secondary).frame(width: 1, height: 5).offset(x: 8 + w * CGFloat(mark.tick))
                        }
                        if let a = cfg.a, let b = cfg.b {
                            Capsule().fill(.orange).frame(width: w * CGFloat(b - a), height: 3).offset(
                                x: 8 + w * CGFloat(a))
                        }
                    }.frame(height: 4).allowsHitTesting(false)
                }
                Text(
                    clockText(
                        line.seconds(line.total, bpm: cfg.bpm, fixed: cfg.fixed)
                            + ((line.short ? 0 : song.tail) * song.bpm / cfg.bpm)))
            }.font(.caption.monospacedDigit()).padding(.horizontal, 8)
            HStack(spacing: spacing) {
                HStack(spacing: spacing) {
                    PracticeTempo(bpm: $studio.state.audio.bpm, original: song.bpm, compact: compact) { panel = .tempo }
                    if wide {
                        RoundButton(icon: "metronome", label: "节拍器", bright: cfg.click, size: 34) {
                            studio.state.audio.click.toggle()
                        }
                        RoundButton(icon: "speaker.wave.2", label: "音轨与混音", size: 34) { panel = .mix }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if wide { RoundButton(icon: "backward.end.fill", label: "上一段", size: 32) { jump(-1) } }
                RoundButton(icon: "backward.frame.fill", label: "上一小节", size: 36) { step(-1) }
                RoundButton(
                    icon: player.playing ? "pause.fill" : "play.fill", label: player.playing ? "暂停" : "播放",
                    bright: true, size: flat ? 39 : 50
                ) { studio.toggle() }.keyboardShortcut(.space, modifiers: [])
                RoundButton(icon: "forward.frame.fill", label: "下一小节", size: 36) { step(1) }
                if wide { RoundButton(icon: "forward.end.fill", label: "下一段", size: 32) { jump(1) } }
                HStack(spacing: spacing) {
                    if wide {
                        Button("准备拍 \(cfg.countIn == 0 ? "关":"\(cfg.countIn)")") { panel = .mix }.buttonStyle(.plain)
                        RoundButton(icon: "slider.horizontal.3", label: "谱面设置", size: 34) { panel = .view }
                    }
                    Button {
                        panel = .loop
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "repeat").font(.headline)
                            Text(cfg.a == nil ? "循环" : "已练 \(player.laps) 遍").font(.caption2)
                                .lineLimit(1).minimumScaleFactor(0.68)
                        }.frame(minWidth: wide ? 56 : 44, minHeight: 44)
                            .foregroundStyle(cfg.a == nil ? Color.primary : Color.sky)
                    }.buttonStyle(.plain)
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }.padding(.horizontal, spacious ? 22 : compact ? 3 : 7).padding(.vertical, flat ? 0 : 6).pane(23)
    }
    func showHand(_ t: Int) {
        player.pause()
        handAt = t
        handTarget = nil
        panel = .hand
    }
    func practiceTransition(_ from: Int, _ to: Int) {
        player.pause()
        handAt = from
        handTarget = to
        panel = .hand
    }
    func jump(_ step: Int) { seek(line.sections[min(max(0, section + step), line.sections.count - 1)].tick) }
    func step(_ step: Int) { seek(line.starts[max(0, min(i + step, line.starts.count - 1))]) }
    func clearLoop() {
        studio.state.audio.a = nil
        studio.state.audio.b = nil
        studio.state.audio.step = 0
    }
    func setLoop(_ a: Int, _ b: Int) {
        var loop = cfg
        loop.a = a
        loop.b = b
        studio.state.audio = loop
        player.seek(a)
        choosing = false
        anchor = nil
    }
    func seek(_ t: Int) {
        if choosing {
            if let anchor {
                let a = min(anchor, t)
                let z = max(anchor, t)
                let j = line.index(z)
                let p = line.starts[j]
                let end = line.bars[j].tab.first(where: { $0.t > z - p })?.t ?? line.bars[j].ticks
                setLoop(a, p + end)
            } else {
                anchor = t
            }
        } else {
            if let a = cfg.a, let b = cfg.b, t < a || t >= b { clearLoop() }
            player.seek(t)
        }
    }
}
struct LyricLine: View {
    let line: Timeline
    let tick: Int
    let seek: (Int) -> Void
    var body: some View {
        let words = line.lyrics(at: tick)
        let active = words.lastIndex { $0.time <= tick }
        if !words.isEmpty {
            HStack(spacing: 0) {
                ForEach(words.indices, id: \.self) { index in
                    Button(words[index].word) { seek(words[index].time) }.buttonStyle(.plain)
                        .foregroundStyle(index == active ? Color.sky : Color.primary)
                        .font(.subheadline.weight(index == active ? .bold : .regular))
                }
            }.lineLimit(1).minimumScaleFactor(0.64).frame(maxWidth: .infinity)
        }
    }
}
