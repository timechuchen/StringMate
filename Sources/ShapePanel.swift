import SwiftUI

/// A separate transport keeps chord auditions and isolated two-grip exercises
/// from changing the song's position, route, mix or A–B interval.
struct ShapePanel: View {
    let line: Timeline
    let tick: Int
    var targetTick: Int? = nil
    @EnvironmentObject private var studio: Studio
    @StateObject private var demo = AudioPlayer()
    @Local private var selected: Int?
    @Local private var bpm: Double = 60
    @Local private var slow = false
    @Local private var repeating = false
    @Local private var issue: String?
    @Local private var started: TimeInterval?
    @Local private var recordedBPM: Double = 0
    @Environment(\.scenePhase) private var phase

    private var options: HandOptions {
        var value = studio.state.hand
        value.single = false
        value.whole = false
        value.locked = false
        return value
    }
    // In a chord exercise, browsing either grip must not change the pair being played.
    private var origin: Int { targetTick == nil ? (selected ?? tick) : tick }
    private var speed: Double { min(300, max(20, bpm.rounded())) * (slow ? 0.5 : 1) }
    private var first: HandShape { HandAnalysis.shape(line, tick: origin, options: options) }
    private var second: HandShape? {
        (targetTick ?? first.next).map { HandAnalysis.shape(line, tick: $0, options: options) }
    }
    private var showingSecond: Bool {
        if demo.playing { return demo.tick >= 2 * ppq }
        return targetTick != nil && selected == second?.tick
    }
    private var current: HandShape {
        if showingSecond, let second { return second }
        return first
    }
    private var previousTick: Int? { targetTick == nil ? current.previous : (showingSecond ? tick : nil) }
    private var nextTick: Int? { targetTick == nil ? current.next : (showingSecond ? nil : targetTick) }
    private var measure: Bar { line.bars[line.index(current.attackTick)] }
    private var saved: Int? {
        studio.state.marks.firstIndex { mark in
            mark.hand && mark.short == line.short && mark.track == line.track && mark.start == current.tick
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            SheetTitle(targetTick == nil ? "手型练习" : "和弦转换练习")
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(current.name.isEmpty ? "第 \(measure.number) 小节" : current.name)
                                .font(.title.bold())
                            Text("\(line.score.title) · 第 \(measure.number) 小节 · 第 \(measure.pass) 遍")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            toggleFavorite()
                        } label: {
                            Label(saved == nil ? "收藏难点" : "已收藏", systemImage: saved == nil ? "star" : "star.fill")
                                .foregroundStyle(saved == nil ? Color.sky : .orange)
                        }.disabled(current.points.isEmpty)
                    }
                    // Keep the arrows pointing from the starting grip to the goal for the whole exercise.
                    let fixedPair = targetTick != nil && options.teaching != true
                    HandBoard(
                        timeline: line, tick: fixedPair ? tick : current.attackTick, options: .constant(options),
                        targetTick: targetTick.map { !fixedPair && showingSecond ? tick : $0 },
                        atTarget: fixedPair && showingSecond, onHand: navigate
                    ).frame(height: 194)
                    if targetTick != nil, let second, !first.points.isEmpty {
                        exercise(second)
                        Divider()
                    }
                    HStack {
                        Toggle(
                            "三维关节教学 · 实验",
                            isOn: Binding(
                                get: { studio.state.hand.teaching == true },
                                set: { enabled in
                                    studio.state.hand.teaching = enabled
                                    if enabled { studio.state.hand.single = false }
                                }
                            )
                        ).toggleStyle(.switch)
                        if options.teaching == true {
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { options.opacity ?? 0.62 }, set: { studio.state.hand.opacity = $0 }),
                                in: 0.15...0.95
                            ) { Text("透明度") }.frame(maxWidth: 178)
                        }
                    }.font(.subheadline)
                    HStack {
                        Button("上一个", systemImage: "chevron.left") {
                            if let t = previousTick { navigate(t) }
                        }.disabled(previousTick == nil)
                        Spacer()
                        Button("试听", systemImage: "speaker.wave.2.fill") {
                            let shape = current
                            navigate(shape.attackTick)
                            demo.audition(previewTones(shape))
                        }.buttonStyle(.borderedProminent).disabled(current.points.isEmpty)
                        Spacer()
                        Button("下一个", systemImage: "chevron.right") {
                            if let t = nextTick { navigate(t) }
                        }.disabled(nextTick == nil)
                    }
                    Divider()
                    instructions
                    if targetTick == nil, let second, !first.points.isEmpty {
                        Divider()
                        exercise(second)
                    }
                    if let issue {
                        Text(issue).font(.footnote).foregroundStyle(.orange)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .modal(600, 560)
        .onAppear {
            studio.player.pause()
            bpm = min(300, max(20, studio.state.audio.bpm.rounded()))
            demo.configure(configuration)
            demo.onError = { issue = $0 }
        }
        .onChange(of: configuration) { _, config in
            if demo.playing {
                account()
                begin()
            }
            demo.configure(config)
        }
        .onChange(of: demo.playing) { _, playing in
            if playing { begin() } else { account() }
        }
        .onChange(of: phase) { _, value in
            if value == .background {
                demo.pause()
                account()
            }
        }
        .onDisappear {
            demo.pause()
            account()
            demo.onError = nil
            studio.persist()
        }
    }

    @ViewBuilder private var instructions: some View {
        if current.points.isEmpty {
            Text(current.attack.notes.isEmpty ? "此处休止，可前往下一个手型。" : "此处缺少可靠弦品，暂不提供按弦建议。")
                .foregroundStyle(.secondary)
        } else {
            HStack {
                Text("按弦说明").font(.headline)
                Spacer()
                if current.points.contains(where: { studio.state.hand.fingers[$0.id] != nil }) {
                    Button("恢复默认用指") {
                        for p in current.points { studio.state.hand.fingers.removeValue(forKey: p.id) }
                    }
                }
            }
            ForEach(current.points) { p in
                HStack(spacing: 10) {
                    Text(p.tone.f == 0 ? "○" : p.hand)
                        .font(.body.bold()).foregroundStyle(Color.sky)
                        .frame(width: 28, height: 28).background(Color.azure.opacity(0.13), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.tone.f == 0 ? "\(p.tone.s) 弦 · 空弦" : "\(p.tone.s) 弦 · \(p.tone.f) 品 · \(p.fingerName)")
                            .font(.subheadline.weight(.medium))
                        Text("\(p.instruction) · \(decimal(p.beats)) 拍 · \(p.source)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if p.tone.f > 0 && !p.tone.harmonic {
                        Menu("用指") {
                            ForEach(1...5, id: \.self) { finger in
                                Button(["1 食指", "2 中指", "3 无名指", "4 小指", "T 拇指"][finger - 1]) {
                                    studio.state.hand.fingers[p.id] = finger
                                }
                            }
                            Divider()
                            Button("恢复原谱或系统建议") { studio.state.hand.fingers.removeValue(forKey: p.id) }
                        }.fixedSize().disabled(demo.playing)
                    }
                }
            }
            Text("个人用指只用于这首曲子的当前音轨、演奏位置和弦品。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func exercise(_ next: HandShape) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("手型转换").font(.headline)
                Spacer()
                Text("\(first.name.isEmpty ? "当前" : first.name) → \(next.name.isEmpty ? "下一型" : next.name)")
                    .font(.headline).foregroundStyle(.secondary)
            }
            HStack {
                TextField("速度", value: $bpm, format: .number.precision(.fractionLength(0)))
                    .frame(width: 56).textFieldStyle(.roundedBorder)
                    .onSubmit { bpm = min(300, max(20, bpm.rounded())) }
                Text("BPM").font(.subheadline)
                Slider(value: $bpm, in: 20...300, step: 1)
                Stepper("速度", value: $bpm, in: 20...300).labelsHidden()
            }
            HStack {
                Toggle("半速", isOn: $slow)
                Spacer()
                Toggle("循环", isOn: $repeating)
            }.toggleStyle(.switch)
            Text("每个手型保持两拍 · \(decimal(speed)) BPM\(demo.playing ? " · 已完成 \(demo.laps) 遍" : "")")
                .font(.caption).foregroundStyle(.secondary)
            Button {
                if demo.playing { demo.pause() } else { demonstrate(first, next) }
            } label: {
                Label(demo.playing ? "停止示范" : "播放转换", systemImage: demo.playing ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var configuration: AudioConfig {
        var config = AudioConfig()
        config.fixed = true
        config.bpm = speed
        config.reference = false
        config.timbre = studio.state.audio.timbre
        config.volume = studio.state.audio.volume
        config.a = 0
        config.b = 4 * ppq
        config.repeats = repeating ? 0 : 1
        return config
    }

    private func previewTones(_ shape: HandShape) -> [Tone] {
        shape.points.map { p in
            var n = p.tone
            n.duration = nil
            n.from = false
            n.to = false
            n.ring = false
            n.tech = ""
            n.dest = ""
            return n
        }
    }
    private func demonstrate(_ current: HandShape, _ next: HandShape) {
        issue = nil
        let attacks = [
            Attack(t: 0, d: 2 * ppq, notes: previewTones(current), c: current.name, arp: true),
            Attack(t: 2 * ppq, d: 2 * ppq, notes: previewTones(next), c: next.name, arp: true),
        ]
        let bar = Bar(number: 1, ticks: 4 * ppq, bpm: configuration.bpm, meter: "4/4", tab: attacks, mel: [])
        var track = line.score.tracks[line.track]
        track.bars = [bar]
        track.muted = false
        let route = Score(
            id: line.score.id + "-transition", title: "手型转换", artist: "", key: line.score.key,
            shapeKey: line.score.shapeKey, bpm: configuration.bpm, tracks: [track], order: [0],
            practice: [], sections: [], shortSections: [])
        demo.load(Timeline(score: route))
        demo.configure(configuration)
        demo.play()
    }
    private func navigate(_ t: Int) {
        demo.pause()
        selected = targetTick == nil ? t : HandAnalysis.shape(line, tick: t, options: options).tick
    }
    private func toggleFavorite() {
        if let saved {
            studio.state.marks.remove(at: saved)
            return
        }
        let name = current.name.isEmpty ? "手型" : current.name
        let mark = RangeMark(
            label: "\(name) · 第 \(measure.number) 小节第 \(measure.pass) 遍",
            start: current.tick, end: current.next ?? line.total, short: line.short, track: line.track, hand: true)
        studio.state.marks.append(mark)
    }
    private func begin() {
        started = ProcessInfo.processInfo.systemUptime
        recordedBPM = configuration.bpm
    }
    private func account() {
        guard let start = started else { return }
        started = nil
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard elapsed > 0.1 else { return }
        studio.record(seconds: elapsed, bpm: recordedBPM)
    }
}
