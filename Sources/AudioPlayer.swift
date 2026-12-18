import AVFoundation
import Combine

private enum AudioEvent {
    case position(tick: Int, count: Int, laps: Int, beat: Int, resting: Bool, bpm: Double)
    case ended(tick: Int, laps: Int, bpm: Double)
    case failed(String)
}

/// The audio graph and all render state are confined to this one producer queue.
/// The Core Audio thread reads only AVAudioPlayerNode's already scheduled PCM.
/// Buffer-consumed callbacks drive production even when the app is backgrounded.
private final class AudioOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "StringMate.audio.queue", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var routeID: UUID?
    private var score: AudioScore?
    private var renderer: AudioRender?
    private var slices = [AudioSlice]()
    private var serial = 0
    private var poll: DispatchSourceTimer?
    private var observations = [NSObjectProtocol]()
    private var handler: (@MainActor (AudioEvent) -> Void)?
    private var monitoring = false
    private var connected = false
    private var lastFrame = -1
    private var lastProgress = 0.0

    init() {
        engine.attach(node)
        let center = NotificationCenter.default
        observations.append(
            center.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine,
                queue: nil
            ) { [weak self] _ in
                self?.interrupted()
            })
        #if os(iOS)
            observations.append(
                center.addObserver(
                    forName: AVAudioSession.interruptionNotification, object: nil,
                    queue: nil
                ) { [weak self] note in
                    if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                        == AVAudioSession.InterruptionType.began.rawValue
                    {
                        self?.interrupted(force: true)
                    }
                })
            observations.append(
                center.addObserver(
                    forName: AVAudioSession.routeChangeNotification, object: nil,
                    queue: nil
                ) { [weak self] note in
                    if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                    {
                        self?.interrupted(force: true)
                    }
                })
        #endif
    }

    deinit {
        poll?.cancel()
        observations.forEach(NotificationCenter.default.removeObserver)
        engine.stop()
    }

    private func interrupted(force: Bool = false) {
        queue.async { [weak self] in
            guard let self, self.monitoring && (force || !self.engine.isRunning) else { return }
            self.finish(.failed("音频设备已切换或播放被打断，已保留当前位置。"))
            self.engine.stop()
            self.connected = false
        }
    }

    func play(
        _ timeline: Timeline, config: AudioConfig, tick: Int, laps: Int, lead: Bool,
        handler: @escaping @MainActor (AudioEvent) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopGraph(deactivate: false)
            self.handler = handler
            do {
                #if os(iOS)
                    let session = AVAudioSession.sharedInstance()
                    if session.category != .playAndRecord {
                        try session.setCategory(.playback, mode: .default)
                    }
                    try session.setActive(true)
                #endif
                if !self.connected {
                    #if compiler(>=6.4)
                        if #available(macOS 27, iOS 27, *) {
                            try self.engine.connectNode(
                                self.node, to: self.engine.mainMixerNode, format: AudioRender.format)
                        } else {
                            self.engine.connect(self.node, to: self.engine.mainMixerNode, format: AudioRender.format)
                        }
                    #else
                        self.engine.connect(self.node, to: self.engine.mainMixerNode, format: AudioRender.format)
                    #endif
                    self.connected = true
                }
                if self.routeID != timeline.id {
                    self.score = AudioScore(timeline)
                    self.routeID = timeline.id
                }
                guard let score = self.score else { return }
                do {
                    self.renderer = try AudioRender(score, config: config, tick: tick, laps: laps, lead: lead)
                } catch {
                    let issue =
                        config.reference && timeline.score.audio != nil
                        ? "无法读取参考录音，请在“音轨与混音”中切换到按谱发声。" : "无法读取吉他音色，请检查应用的内置音色资源。"
                    self.finish(.failed(issue + " " + error.localizedDescription))
                    return
                }
                if !self.engine.isRunning {
                    self.engine.prepare()
                    try self.engine.start()
                }
                for _ in 0..<5 { try self.schedule() }
                #if compiler(>=6.4)
                    if #available(macOS 27, iOS 27, *) { try self.node.playAudio() } else { self.node.play() }
                #else
                    self.node.play()
                #endif
                self.monitoring = true
                self.lastFrame = -1
                self.lastProgress = ProcessInfo.processInfo.systemUptime
                // This timer only observes the device's sample cursor. Missing
                // any number of UI updates cannot shift a click or loop boundary.
                let poll = DispatchSource.makeTimerSource(queue: self.queue)
                poll.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
                poll.setEventHandler { [weak self] in self?.updateDisplay() }
                poll.resume()
                self.poll = poll
            } catch {
                self.finish(.failed("无法播放，请检查音频输出和内置资源。 " + error.localizedDescription))
            }
        }
    }

    func configure(_ config: AudioConfig) {
        queue.async { [weak self] in
            do { try self?.renderer?.configure(config) } catch {
                self?.finish(.failed("音源切换失败，" + error.localizedDescription))
            }
        }
    }

    private func schedule() throws {
        guard let renderer, !renderer.finished else { return }
        let chunk = try renderer.render(882)
        slices.append(contentsOf: chunk.slices)
        let token = serial
        let last = renderer.finished
        let endpoint = renderer.time.tick(renderer.frame)
        let laps = renderer.laps
        let bpm = renderer.time.bpm
        node.scheduleBuffer(chunk.buffer, completionCallbackType: last ? .dataPlayedBack : .dataConsumed) {
            [weak self] _ in
            self?.consumed(token, last: last, tick: endpoint, laps: laps, bpm: bpm)
        }
    }

    private func consumed(_ token: Int, last: Bool, tick: Int, laps: Int, bpm: Double) {
        queue.async { [weak self] in
            guard let self, token == self.serial else { return }
            if last {
                self.finish(.ended(tick: tick, laps: laps, bpm: bpm))
            } else {
                do { try self.schedule() } catch { self.finish(.failed("读取音频失败，" + error.localizedDescription)) }
            }
        }
    }

    private func updateDisplay() {
        guard monitoring else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let previous = lastFrame
        defer {
            // The system can suspend an output route without emitting a new
            // render timestamp. Never let the UI or journal keep "playing".
            if lastFrame != previous {
                lastProgress = now
            } else if now - lastProgress > 3 {
                finish(.failed("音频输出已停止。请检查播放设备，再从当前位置继续。"))
                engine.stop()
                connected = false
            }
        }
        guard let render = node.lastRenderTime, let player = node.playerTime(forNodeTime: render),
            player.isSampleTimeValid, let handler
        else { return }
        lastFrame = Int(player.sampleTime)
        let latency = Int((engine.outputNode.presentationLatency * audioRate).rounded())
        let sample = max(0, Int(player.sampleTime) - latency)
        while slices.count > 1 && slices[1].sample <= sample { slices.removeFirst() }
        guard let anchor = slices.first else { return }
        let tick = anchor.position(at: sample)
        let event = AudioEvent.position(
            tick: tick, count: anchor.remaining, laps: anchor.laps,
            beat: anchor.beat(at: tick), resting: anchor.resting, bpm: anchor.time.bpm)
        DispatchQueue.main.async { handler(event) }
    }

    private func finish(_ result: AudioEvent) {
        if let handler { DispatchQueue.main.async { handler(result) } }
        stopGraph(deactivate: true)
    }

    private func stopGraph(deactivate: Bool) {
        serial += 1
        poll?.cancel()
        poll = nil
        monitoring = false
        slices.removeAll(keepingCapacity: true)
        renderer = nil
        handler = nil
        if connected { node.stop() }
        if deactivate && engine.isRunning { engine.pause() }
    }

    func stop() {
        queue.async { [weak self] in self?.stopGraph(deactivate: true) }
    }
}

@MainActor final class AudioPlayer: ObservableObject {
    @Published private(set) var tick = 0
    @Published private(set) var playing = false
    @Published private(set) var count = 0
    @Published private(set) var laps = 0
    @Published private(set) var beat = 0
    @Published private(set) var resting = false
    var onTempo: ((Double) -> Void)?
    var onError: ((String) -> Void)?

    private var timeline: Timeline?
    private var config = AudioConfig()
    private var output: AudioOutput?
    private var generation = 0
    private var independent = false

    func load(_ timeline: Timeline) {
        pause()
        independent = false
        self.timeline = timeline
        tick = 0
        laps = 0
        config = AudioConfig()
        config.bpm = timeline.score.bpm
    }

    func updateMelody(_ route: Timeline) {
        timeline = route
        // Changing the displayed part must not interrupt the guitar mix.
        if playing && config.mix == 2 && !config.reference && count == 0 && !resting {
            run(route, lead: false)
        }
    }

    func configure(_ value: AudioConfig) {
        if config == value { return }
        if config.a != value.a || config.b != value.b || config.step != value.step { laps = 0 }
        config = value
        if playing && !independent { output?.configure(config) }
    }

    func play() {
        guard let timeline, timeline.total > 0, !playing else { return }
        if let a = config.a, let b = config.b, a >= 0 && a < b && b <= timeline.total {
            if tick < a || tick >= b || (config.repeats > 0 && laps >= config.repeats) {
                tick = a
                laps = 0
            }
        } else if tick >= timeline.total {
            tick = 0
            laps = 0
        }
        run(timeline, lead: true)
    }

    private func run(_ timeline: Timeline, lead: Bool) {
        generation += 1
        let token = generation
        count = lead ? max(0, config.countIn) * AudioMeter(timeline.bars[timeline.index(tick)].meter).beats : 0
        resting = false
        playing = true
        if output == nil { output = AudioOutput() }
        output?.play(timeline, config: config, tick: tick, laps: laps, lead: lead) { [weak self] result in
            guard let self, token == self.generation else { return }
            switch result {
            case .position(let t, let count, let laps, let beat, let resting, let bpm):
                self.advance(laps, bpm: bpm)
                if self.count != count { self.count = count }
                if self.resting != resting { self.resting = resting }
                if self.beat != beat { self.beat = beat }
                if self.tick != t { self.tick = t }
            case .ended(let t, let laps, let bpm):
                self.advance(laps, bpm: bpm)
                self.tick = t
                self.pause()
            case .failed(let reason):
                self.pause()
                self.onError?(reason)
            }
        }
    }

    private func advance(_ laps: Int, bpm: Double) {
        if self.laps == laps { return }
        self.laps = laps
        if config.step > 0 && bpm > config.bpm {
            config.bpm = bpm
            onTempo?(bpm)
        }
    }

    func pause() {
        generation += 1
        output?.stop()
        count = 0
        resting = false
        beat = 0
        playing = false
    }

    func seek(_ target: Int) {
        guard let timeline else { return }
        tick = min(timeline.total, max(0, target))
        if playing {
            if tick == timeline.total {
                pause()
                return
            }
            run(timeline, lead: false)
        }
    }

    func audition(_ notes: [Tone]) {
        pause()
        guard !notes.isEmpty else { return }
        let notes = notes.map { n -> Tone in
            var v = n
            v.from = false
            v.to = false
            v.duration = nil
            return v
        }
        let chord = Attack(t: 0, d: 3 * ppq, notes: notes, arp: notes.count > 1)
        let preview = Self.toolRoute(beats: 4, unit: 4, bpm: 110, notes: [chord])
        var request = AudioConfig()
        request.bpm = 110
        request.timbre = config.timbre
        request.reference = false
        request.volume = config.volume
        if output == nil { output = AudioOutput() }
        let token = generation
        output?.play(preview, config: request, tick: 0, laps: 0, lead: false) { [weak self] event in
            guard let self, token == self.generation else { return }
            if case .failed(let message) = event { self.onError?(message) }
        }
    }

    func metronome(bpm: Double, beats: Int, unit: Int, subdivision: Int, tone: Int, volume: Double) {
        let bpm = min(300, max(20, bpm))
        let beats = min(32, max(1, beats))
        let unit = min(32, max(1, unit))
        let route = Self.toolRoute(beats: beats, unit: unit, bpm: bpm, notes: [])
        var next = AudioConfig()
        next.bpm = bpm
        next.fixed = true
        next.reference = false
        next.mix = 4
        next.click = true
        next.clickVolume = volume
        next.subdivision = subdivision
        next.clickTone = tone
        next.a = 0
        next.b = route.total
        if playing && independent && timeline?.bars.first?.meter == route.bars.first?.meter {
            config = next
            output?.configure(next)
        } else {
            load(route)
            independent = true
            config = next
            play()
        }
    }

    private static func toolRoute(beats: Int, unit: Int, bpm: Double, notes: [Attack]) -> Timeline {
        let bar = Bar(
            number: 1, ticks: beats * 4 * ppq / unit, bpm: bpm,
            meter: "\(beats)/\(unit)", tab: notes, mel: [])
        let track = Track(name: "吉他", bars: [bar])
        return Timeline(
            score: Score(
                id: "tool", title: "", artist: "", key: "C", shapeKey: "C",
                bpm: bpm, tracks: [track], order: [0], practice: [],
                sections: [], shortSections: []))
    }
}
