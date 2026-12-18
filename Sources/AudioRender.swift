import AVFoundation

/// Immutable scheduling metadata for a continuous slice of the player clock.
/// A buffer may span a loop, count-in or tempo change and have several slices.
struct AudioSlice {
    var sample: Int
    var frame: Int
    var time: AudioTimeMap
    var laps: Int
    var remaining = 0
    var resting = false

    func position(at sampleTime: Int) -> Int {
        time.tick(frame + (remaining > 0 || resting ? 0 : max(0, sampleTime - sample)))
    }

    func beat(at tick: Int) -> Int {
        let i = time.route.index(tick)
        let bar = time.route.bars[i]
        let meter = AudioMeter(bar.meter)
        let missing = max(0, meter.length * meter.beats - bar.ticks)
        return (tick - time.route.starts[i] + missing) / meter.length % meter.beats + 1
    }
}

private struct AudioClick {
    let wave: [Float]
    var offset: Int
    let level: Float
    // Synthesized once for the transport. No operating system alert sounds.
    static let sounds = (0..<6).map { index -> [Float] in
        let strong = index % 2 == 1
        let hz = strong ? 1550.0 : 985.0
        var seed: UInt32 = 19113
        return (0..<2866).map { i -> Float in
            let t = Double(i) / audioRate
            let p = 2 * Double.pi * hz * t
            let value: Double
            switch index / 2 {
            case 1: value = sin(p) * exp(-95 * t)
            case 2:
                seed = 1_664_525 &* seed &+ 1_013_904_223
                value = (Double(Int32(bitPattern: seed)) / 2_147_483_648 + sin(p) * 0.6) * exp(-95 * t)
            default: value = (sin(p * 0.75) + 0.64 * sin(p * 1.93)) * exp(-115 * t)
            }
            return Float(value * min(1, t * 2200) * 0.55)
        }
    }

    init(strong: Bool, sub: Bool, tone: Int, volume: Double, delay: Int) {
        wave = Self.sounds[2 * max(0, min(2, tone)) + (strong ? 1 : 0)]
        offset = -delay
        level = Float(volume) * (sub ? 0.40 : strong ? 1 : 0.72)
    }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ count: Int) {
        let end = min(count, wave.count - offset)
        for i in max(0, -offset)..<end {
            let value = wave[offset + i] * level
            l[i] += value
            r[i] += value
        }
        offset += count
    }
}

/// Shared by the AVAudioEngine producer and deterministic offline audio tests.
/// No display timer advances this clock. All positions are counted PCM frames.
final class AudioRender {
    static let format = AVAudioFormat(standardFormatWithSampleRate: audioRate, channels: 2)!
    let score: AudioScore
    private(set) var config: AudioConfig
    private(set) var time: AudioTimeMap
    private(set) var sample = 0
    private(set) var frame = 0
    private(set) var laps: Int
    private(set) var finished = false
    private var startFrame = 0
    private var intro = 0, beatFrames = 1, beats = 0
    private var pulses = [(tick: Int, strong: Bool, sub: Bool)]()
    private var pulse = 0
    private var clicks = [AudioClick]()
    private let synth: AudioSynth
    private var recording: AudioReference?
    private var lastLeft: Float = 0, lastRight: Float = 0
    private var crossfade = 0
    private var recorded: Bool { config.reference && recording != nil }

    init(_ score: AudioScore, config: AudioConfig, tick: Int, laps: Int = 0, lead: Bool = true) throws {
        self.score = score
        self.config = config
        self.laps = laps
        let route = score.timeline
        time = AudioTimeMap(route: route, bpm: config.bpm > 0 ? config.bpm : route.score.bpm, fixed: config.fixed)
        synth = AudioSynth(score)
        try prepareSource()
        mapBeats()
        start(at: tick, count: lead ? config.countIn : 0, rest: 0)
    }

    private func prepareSource() throws {
        if config.reference, let name = time.route.score.audio, recording == nil {
            recording = try AudioReference(
                url: Assets.root.appendingPathComponent("Audio").appendingPathComponent(name))
        }
        if !recorded && config.mix != 4 && AudioBank.main.sound(25, pitch: 60) == nil {
            throw CocoaError(.fileReadNoSuchFile)
        }
    }

    var interval: Range<Int>? {
        if let a = config.a, let b = config.b, a >= 0 && a < b && b <= time.route.total { return a..<b }
        return config.step > 0 ? 0..<time.route.total : nil
    }

    private func mapBeats() {
        let division = min(4, max(1, config.subdivision))
        pulses.removeAll(keepingCapacity: true)
        for (i, bar) in time.route.bars.enumerated() {
            let m = AudioMeter(bar.meter)
            let pickup = max(0, m.beats * m.length - bar.ticks)
            let units = m.length / division
            guard units > 0 else { continue }
            for offset in stride(from: (units - pickup % units) % units, to: bar.ticks, by: units) {
                let index = offset + pickup
                let strong = index == 0 || (m.unit == 8 && m.beats % 3 == 0 && index % (3 * m.length) == 0)
                pulses.append((time.route.starts[i] + offset, strong, index % m.length != 0))
            }
        }
    }

    private func alignPulses() {
        var lo = 0
        var hi = pulses.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if time.frame(pulses[mid].tick) < frame { lo = mid + 1 } else { hi = mid }
        }
        pulse = lo
    }

    private func start(at tick: Int, count: Int, rest: Double) {
        startFrame = time.frame(tick)
        frame = startFrame
        let m = AudioMeter(time.route.bars[time.route.index(tick)].meter)
        beatFrames = max(1, Int((60 * audioRate * 4 / Double(m.unit) / time.effectiveBPM(tick)).rounded()))
        beats = m.beats * min(4, max(0, count))
        intro = beats * beatFrames + Int(max(0, min(600, rest)) * audioRate)
        recording?.reset()
        synth.reset()
        clicks.removeAll(keepingCapacity: true)
        alignPulses()
    }

    func configure(_ new: AudioConfig) throws {
        let old = config
        guard new != old else { return }
        let oldSource = recorded
        config = new
        if old.a != new.a || old.b != new.b || old.step != new.step { laps = 0 }
        try prepareSource()
        if new.subdivision != old.subdivision { mapBeats() }
        if new.bpm != old.bpm || new.fixed != old.fixed {
            let tick = time.tick(frame)
            let countFrames = min(intro, beats * beatFrames)
            let restFrames = intro - countFrames
            let wholeBeats = countFrames / beatFrames
            let partialBeat = Double(countFrames % beatFrames) / Double(beatFrames)
            let elapsed = frame - startFrame
            time.bpm = new.bpm > 0 ? new.bpm : time.route.score.bpm
            time.fixed = new.fixed
            frame = time.frame(tick)
            startFrame = frame - elapsed
            beatFrames = max(
                1,
                Int(
                    (60 * audioRate * 4 / Double(AudioMeter(time.route.bars[time.route.index(tick)].meter).unit)
                        / time.effectiveBPM(tick)).rounded()))
            // Rounding a partial beat up to a full beat would retrigger its click.
            let partialFrames = min(beatFrames - 1, Int((partialBeat * Double(beatFrames)).rounded()))
            intro = restFrames + wholeBeats * beatFrames + partialFrames
        }
        if let interval, frame < time.frame(interval.lowerBound) || frame >= time.frame(interval.upperBound) {
            start(at: interval.lowerBound, count: 0, rest: 0)
        }
        if oldSource != recorded || old.mix != new.mix || old.timbre != new.timbre || old.solo != new.solo
            || old.levels != new.levels
        {
            recording?.reset()
            synth.reset()
            crossfade = 300
        }
        alignPulses()
    }

    private func passCompleted() {
        guard let interval else {
            finished = true
            return
        }
        laps += 1
        if config.repeats > 0 && laps >= config.repeats {
            finished = true
            return
        }
        if config.step > 0 && laps % max(1, config.every) == 0 && time.bpm < Double(config.target) {
            time.bpm = min(Double(config.target), time.bpm + Double(config.step))
            config.bpm = time.bpm
        }
        start(at: interval.lowerBound, count: config.loopCountIn ? config.countIn : 0, rest: config.rest)
    }

    private var endpoint: Int {
        if let interval { return max(time.frame(interval.lowerBound) + 1, time.frame(interval.upperBound)) }
        let end = time.frame(time.route.total)
        if time.route.short { return end }
        let tail =
            recorded
            ? time.route.score.tail * time.route.originalBPM(time.route.total) / time.effectiveBPM(time.route.total)
            : 1.5
        return end + Int(tail * audioRate)
    }

    private func mixMusic(
        _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
        _ end: Int
    ) throws {
        if recorded {
            try recording?.mix(l, r, count: n, frame: frame, time: time)
        } else if config.mix != 4 {
            synth.mix(l, r, count: n, frame: frame, time: time, config: config)
        }
        let release = interval != nil ? 240 : time.route.short ? 10584 : 2205
        for i in 0..<n {
            let fade = min(1, Float(end - frame - i) / Float(release), Float(frame - startFrame + i) / 155)
            let gain = Float(config.volume) * max(0, fade)
            l[i] *= gain
            r[i] *= gain
            if crossfade > 0 {
                let old = Float(crossfade) / 300
                l[i] = lastLeft * old + l[i] * (1 - old)
                r[i] = lastRight * old + r[i] * (1 - old)
                crossfade -= 1
            }
        }
        lastLeft = l[n - 1]
        lastRight = r[n - 1]
        while pulse < pulses.count {
            let p = pulses[pulse]
            let delay = time.frame(p.tick) - frame
            if delay >= n { break }
            if delay >= 0 && config.click {
                clicks.append(
                    AudioClick(
                        strong: p.strong, sub: p.sub, tone: config.clickTone,
                        volume: config.clickVolume, delay: delay))
            }
            pulse += 1
        }
    }

    func render(_ capacity: Int) throws -> (buffer: AVAudioPCMBuffer, slices: [AudioSlice]) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(capacity)),
            let channels = buffer.floatChannelData
        else { throw CocoaError(.fileReadTooLarge) }
        var position = 0
        var slices = [AudioSlice]()
        channels[0].initialize(repeating: 0, count: capacity)
        channels[1].initialize(repeating: 0, count: capacity)
        while position < capacity && !finished {
            let l = channels[0] + position
            let r = channels[1] + position
            var n = capacity - position
            var stamp = AudioSlice(sample: sample, frame: frame, time: time, laps: laps)
            if intro > 0 {
                let wait = intro - beats * beatFrames
                if wait > 0 {
                    stamp.resting = true
                    n = min(n, wait)
                } else {
                    stamp.remaining = (intro + beatFrames - 1) / beatFrames
                    let m = AudioMeter(time.route.bars[time.route.index(time.tick(frame))].meter)
                    if intro % beatFrames == 0 {
                        clicks.append(
                            AudioClick(
                                strong: stamp.remaining % m.beats == 0, sub: false,
                                tone: config.clickTone, volume: config.clickVolume, delay: 0))
                    }
                    n = min(n, (intro - 1) % beatFrames + 1)
                }
                intro -= n
            } else {
                let end = endpoint
                n = min(n, end - frame)
                guard n > 0 else {
                    passCompleted()
                    continue
                }
                try mixMusic(l, r, n, end)
                frame += n
            }
            slices.append(stamp)
            for i in clicks.indices { clicks[i].render(l, r, n) }
            clicks.removeAll { $0.offset >= $0.wave.count }
            for i in 0..<n {
                if abs(l[i]) > 0.85 { l[i] = Self.limit(l[i]) }
                if abs(r[i]) > 0.85 { r[i] = Self.limit(r[i]) }
            }
            sample += n
            position += n
            if intro == 0 && frame >= endpoint { passCompleted() }
        }
        buffer.frameLength = AVAudioFrameCount(position)
        return (buffer, slices)
    }
    private static func limit(_ x: Float) -> Float {
        let beyond = abs(x) - 0.85
        let limited = 0.85 + beyond * 0.15 / (beyond + 0.15)
        return x < 0 ? -limited : limited
    }
}
