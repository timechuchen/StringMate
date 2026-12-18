import SwiftUI

private struct TuningScale: View {
    var cents: Double?
    var tint: Color
    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                Canvas { context, size in
                    for i in -10...10 {
                        let x = size.width * CGFloat(i + 10) / 20
                        let mark = CGRect(
                            x: x - 0.9, y: i == 0 ? 0 : i % 5 == 0 ? 9 : 16,
                            width: i == 0 ? 2.8 : 1.8, height: i == 0 ? 35 : i % 5 == 0 ? 23 : 12)
                        context.fill(
                            Path(roundedRect: mark, cornerRadius: 1.5),
                            with: .color(i == 0 ? .green : .secondary.opacity(0.55)))
                    }
                }
                if let cents {
                    Circle().fill(tint.gradient).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(.white, lineWidth: 1.5)).shadow(radius: 3)
                        .position(x: width * (0.5 + CGFloat(max(-50, min(50, cents))) / 100), y: 21)
                        .animation(.easeOut(duration: 0.09), value: cents)
                }
            }.frame(height: 39).padding(.horizontal, 9)
            HStack {
                Text("−50")
                Spacer()
                Text("0")
                Spacer()
                Text("+50")
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.accessibilityHidden(true)
    }
}

private struct ListeningStatus: View {
    @ObservedObject var input: PitchInput
    var body: some View {
        if !input.message.isEmpty {
            Text(input.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 7) {
                Image(systemName: input.active ? "waveform" : "mic")
                Text(input.active ? "正在听音 · 仅在设备上分析" : "开启后仅在设备上分析，不保存录音")
                if input.active {
                    ProgressView(value: min(1, Double(input.latest?.level ?? 0) * 10))
                        .progressViewStyle(.linear).frame(width: 54)
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TunerPanel: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @StateObject private var input = PitchInput()
    @StateObject private var player = AudioPlayer()
    @Local private var manual: Int?
    @Local private var preview = false
    @Local private var selected = 0
    @Local private var toneError = ""
    @AppStorage("StringMate.tuning") private var tuning = "40,45,50,55,59,64"

    private var pitches: [Int] {
        let parsed = tuning.split(separator: ",").compactMap { Int($0) }.filter { (30...84).contains($0) }
        return parsed.count == 6 ? parsed : [40, 45, 50, 55, 59, 64]
    }
    private var matching: Int {
        if let manual { return manual }
        guard let hz = input.latest?.frequency else { return selected }
        let value = Pitch.midi(hz)
        let notes = pitches
        return notes.indices.min { abs(Double(notes[$0]) - value) < abs(Double(notes[$1]) - value) } ?? selected
    }
    private var cents: Double? {
        input.latest?.frequency.map { (Pitch.midi($0) - Double(pitches[matching])) * 100 }
    }
    private var tint: Color {
        guard let cents else { return .sky }
        return abs(cents) < 5 ? .green : .orange
    }
    private var instruction: String {
        guard let cents else { return input.active ? "轻拨一根空弦" : "开启听音或试听标准音" }
        let direction = abs(cents) < 5 ? "音准合适" : cents > 0 ? "偏高" : "偏低"
        return direction + "  " + String(format: "%+.0f 音分", cents)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle("吉他调音器")
            ScrollView {
                VStack(spacing: 17) {
                    VStack(spacing: 7) {
                        Text("\(6 - matching) 弦 · 目标 " + String(format: "%.2f Hz", Pitch.hz(pitches[matching])))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(Pitch.name(pitches[matching])).font(.system(size: 53, weight: .bold, design: .rounded))
                        Text(instruction).font(.headline.monospacedDigit()).foregroundStyle(tint)
                        TuningScale(cents: cents, tint: tint).padding(.top, 6)
                        Text(input.latest?.frequency.map { String(format: "实测 %.1f Hz", $0) } ?? "实测 — Hz")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }.padding(.horizontal, 20).padding(.vertical, 16).pane()
                    HStack(spacing: 5) {
                        ForEach(0..<6, id: \.self) { i in
                            Button {
                                manual = i
                                selected = i
                            } label: {
                                VStack(spacing: 4) {
                                    Text("\(6 - i) 弦").font(.caption)
                                    Text(Pitch.name(pitches[i])).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                                }.frame(maxWidth: .infinity).padding(.vertical, 9)
                                    .foregroundStyle(i == matching ? Color.white : .primary)
                                    .background(
                                        i == matching ? Color.sky : .secondary.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Button(manual == nil ? "✓ 自动选弦" : "自动选弦") { manual = nil }
                            .foregroundStyle(Color.sky).buttonStyle(.plain)
                        Spacer()
                        Button(preview ? "停止试听" : "试听标准音", systemImage: preview ? "stop.fill" : "speaker.wave.2") {
                            if preview { endPreview() } else { playReference() }
                        }.controlSize(.large)
                    }
                    Button {
                        if input.active || input.pending {
                            input.stop()
                        } else {
                            endPreview()
                            input.start()
                        }
                    } label: {
                        Label(
                            input.pending ? "取消" : input.active ? "停止听音" : "开启麦克风调音",
                            systemImage: input.active ? "pause.fill" : "mic.fill"
                        ).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                    ListeningStatus(input: input)
                    if !toneError.isEmpty { Text(toneError).font(.caption).foregroundStyle(.orange) }
                    DisclosureGroup("自定义调弦") {
                        ForEach(0..<6, id: \.self) { i in
                            Stepper(
                                "\(6 - i) 弦    " + Pitch.name(pitches[i]),
                                value: Binding(
                                    get: { pitches[i] },
                                    set: { value in
                                        var notes = pitches
                                        notes[i] = value
                                        tuning = notes.map(String.init).joined(separator: ",")
                                        manual = i
                                    }), in: 30...84)
                        }
                        Button("恢复标准调弦") { tuning = "40,45,50,55,59,64" }
                    }.padding(.horizontal, 4)
                    Text("标准音高 A4 = 440 Hz。请逐弦调音，先制住其他琴弦。试听会暂停麦克风。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 22).padding(.vertical, 15)
            }
        }.background(Backdrop()).modal(460, 650)
            .onAppear {
                studio.player.pause()
                player.onError = {
                    toneError = $0
                    preview = false
                }
            }
            .onDisappear {
                input.stop()
                endPreview()
                player.onError = nil
            }
            .onChange(of: phase) { _, phase in
                if phase == .background {
                    input.stop()
                    endPreview()
                }
            }
            .onChange(of: manual) { _, _ in if preview { endPreview() } }
            .task(id: preview) {
                guard preview else { return }
                do {
                    try await Task.sleep(for: .seconds(3.7))
                    endPreview()
                } catch {}
            }
    }

    private func playReference() {
        let i = matching
        selected = i
        input.stop()
        toneError = ""
        preview = true
        player.audition([Tone(s: 6 - i, f: 0, midi: pitches[i], effects: ["reference-pitch"])])
    }
    private func endPreview() {
        player.pause()
        preview = false
    }
}

struct FeedbackPanel: View {
    let line: Timeline
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @StateObject private var input = PitchInput()
    @Local private var timed = false
    @Local private var drill: PitchSession?
    @Local private var start = 0
    @Local private var saved = false
    @Local private var clock: Double?
    @Local private var lastSound: Double?

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle("弹奏识别")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("练习模式", selection: $timed) {
                        Text("等待弹对").tag(false)
                        Text("按拍检测").tag(true)
                    }.pickerStyle(.segmented).disabled(input.active || input.pending)
                    Text(timed ? "首个正确音对齐速度，超时未检出的音会单独记录。" : "音高吻合后自动前进，节奏偏差按相邻两次命中计算。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let drill {
                        if let goal = drill.current {
                            target(goal, drill)
                        } else if drill.goals.isEmpty {
                            Label("当前位置之后没有可识别的音符", systemImage: "music.note")
                            Button("从区间开头检查") {
                                start = studio.state.audio.a ?? 0
                                prepare()
                            }
                        } else {
                            Label("已完成本段", systemImage: "checkmark.circle.fill").font(.title3.bold())
                        }
                        if !drill.goals.isEmpty {
                            HStack {
                                Button {
                                    if input.active || input.pending {
                                        finish()
                                    } else {
                                        if saved || drill.current == nil { prepare() }
                                        input.start()
                                    }
                                } label: {
                                    Label(
                                        input.pending ? "取消" : input.active ? "结束并保存" : saved ? "再练一次" : "开始听音",
                                        systemImage: input.active ? "stop.fill" : "mic.fill"
                                    )
                                    .frame(maxWidth: .infinity)
                                }.buttonStyle(.borderedProminent).controlSize(.large)
                                if drill.current != nil && input.active {
                                    Button("跳过", systemImage: "forward.end.fill") { skip() }.controlSize(.large)
                                }
                            }
                            ListeningStatus(input: input)
                            statistics(drill.result)
                        }
                    }
                    Text("仅识别单音。多音同拨时请单独弹最高音。无法判断同音异弦、完整和弦或所有快速连奏。未检出也可能来自噪声，得分只反映本次匹配。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let previous = studio.journal.feedback?.last(where: { $0.song == line.score.id }) {
                        DisclosureGroup("最近记录 · \(previous.date.formatted(date: .numeric, time: .shortened))") {
                            statistics(previous)
                        }
                    }
                }.padding(20)
            }
        }.background(Backdrop()).modal(500, 690)
            .onAppear {
                studio.player.pause()
                start = studio.player.tick
                prepare()
            }
            .onChange(of: timed) { _, _ in prepare() }
            .onChange(of: phase) { _, phase in if phase == .background { finish() } }
            .onChange(of: input.active) { _, isActive in
                if isActive, let first = drill?.current {
                    studio.player.seek(first.tick)
                } else if !isActive && !saved {
                    finish()
                }
            }
            .onReceive(input.$latest) { frame in if let frame, input.active { receive(frame) } }
            .onDisappear { finish() }
    }

    private func target(_ goal: PitchTarget, _ session: PitchSession) -> some View {
        VStack(spacing: 11) {
            HStack {
                Text("第 \(goal.number) 小节")
                Spacer()
                Text(decimal(goal.tempo) + " BPM")
                Spacer()
                Text("\(session.index + 1) / \(session.goals.count)")
            }.font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            ProgressView(value: Double(session.index), total: Double(session.goals.count))
            HStack {
                pitchLabel(goal.multi ? "目标最高音" : "目标音", Pitch.name(goal.note.midi))
                Image(systemName: "waveform").font(.title2).foregroundStyle(Color.sky)
                pitchLabel("听到", input.latest?.frequency.map { Pitch.name(Int(Pitch.midi($0).rounded())) } ?? "—")
            }
            if goal.note.s > 0 && goal.note.f >= 0 {
                Text(
                    "\(goal.note.s) 弦 · " + (goal.note.f == 0 ? "空弦" : "\(goal.note.f) 品")
                        + (goal.note.inferred ? " · 推算指法" : "")
                ).font(.subheadline)
            }
            Text(saved ? "本次练习已保存" : session.feedback).font(.headline).foregroundStyle(Color.sky)
            if session.index + 1 < session.goals.count {
                HStack {
                    Text("接下来")
                    ForEach((session.index + 1)..<min(session.index + 5, session.goals.count), id: \.self) { i in
                        Text(Pitch.name(session.goals[i].note.midi)).bold()
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(17).pane()
    }

    private func pitchLabel(_ title: String, _ note: String) -> some View {
        VStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(note).font(.system(size: 34, weight: .bold, design: .rounded))
        }.frame(maxWidth: .infinity)
    }

    private func statistics(_ r: PitchResult) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("匹配得分").font(.headline)
                Spacer()
                Text(r.score.map { "\($0) / 100" } ?? "—").font(.title3.bold().monospacedDigit())
            }
            Text("命中 \(r.correct)  ·  未检出 \(r.missed)  ·  多弹或错音 \(r.extra)  ·  跳过 \(r.skipped)")
            if let completion = r.completion, let targets = r.targets {
                Text("区间完成度 \(Int(completion * 100))%  ·  命中 \(r.correct) / \(targets) 音")
            }
            Text("平均节拍偏差 " + (r.meanOffset.map { "\($0) ms" } ?? "—"))
            if let cents = r.meanPitchError { Text("命中音平均音高偏差 \(cents) 音分") }
            if r.timed {
                Text("本次最高稳定速度 " + (r.stableBPM.map { decimal($0) + " BPM" } ?? "尚未达到"))
                    .font(.headline).foregroundStyle(Color.sky)
                Text("同一速度下连续命中 16 个独立单音，无错漏或跳过。每音偏差不超过 35 音分，后 15 音节拍偏差各不超过 90 ms，平均不超过 60 ms。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("等待模式不计入稳定速度。").font(.caption).foregroundStyle(.secondary)
            }
            if let worst = r.errors.max(by: { $0.value < $1.value }) {
                Text("建议重练第 \(worst.key) 小节 · 共 \(worst.value) 次未匹配")
            }
        }.font(.subheadline).padding(15).pane(14)
    }

    private func prepare() {
        drill = PitchSession(line, start: start, config: studio.state.audio, timed: timed)
        clock = nil
        lastSound = nil
        saved = false
    }

    private func receive(_ frame: PitchFrame) {
        guard !saved, let old = drill?.index else { return }
        if let clock, let lastSound, frame.time - lastSound < 5 {
            drill?.result.seconds += min(0.2, max(0, frame.time - clock))
        }
        clock = frame.time
        if frame.onset { lastSound = frame.time }
        drill?.receive(frame)
        if drill?.index != old { move() }
    }

    private func skip() {
        drill?.skip()
        move()
    }
    private func move() {
        if let goal = drill?.current {
            studio.player.seek(goal.tick)
        } else {
            if let last = drill?.goals.last { studio.player.seek(last.tick) }
            finish()
        }
    }

    private func finish() {
        input.stop()
        guard !saved, let result = drill?.result, result.attempted > 0 else { return }
        saved = true
        if studio.journal.feedback == nil { studio.journal.feedback = [] }
        studio.journal.feedback?.append(result)
        if result.seconds > 0, !studio.listening {
            studio.reading = false
            studio.record(seconds: result.seconds, bpm: result.bpm)
        }
        studio.persist()
    }
}
