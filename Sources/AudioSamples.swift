import Foundation

let audioRate = 44100.0

/// Read the PCM regions of the fixed SONiVOX bank bundled with the app.
/// This is deliberately private to that bank. No user-supplied soundfonts.
struct AudioBank {
    struct Region {
        var lo, hi: Int
        var pcm: [Float]
        var loopStart, loopEnd: Int
        var rate, root: Double
    }
    static let main = AudioBank()
    private var regions = [Int: [Region]]()

    init() {
        let url = Assets.root.appendingPathComponent("Sounds/sonivox.sf2")
        guard let data = try? Data(contentsOf: url) else { return }
        func word(_ i: Int) -> Int { Int(data[i]) | (Int(data[i + 1]) << 8) }
        func dword(_ i: Int) -> Int { word(i) | (word(i + 2) << 16) }
        func chunk(_ name: String) -> Int? {
            guard let end = data.range(of: Data(name.utf8), options: .backwards)?.upperBound,
                end + 4 <= data.count, end + 4 + dword(end) <= data.count
            else { return nil }
            return end + 4
        }
        guard let samples = chunk("smpl"), let instruments = chunk("inst"),
            let bags = chunk("ibag"), let generators = chunk("igen"),
            let headers = chunk("shdr")
        else { return }
        // In this bank, the first 128 instruments are the 128 GM programs.
        for program in 0..<min(128, dword(instruments - 4) / 22 - 1) {
            let i = instruments + 22 * program
            let a = word(i + 20)
            let b = word(i + 42)
            guard a <= b && b * 4 + 2 <= dword(bags - 4) else { continue }
            for bag in a..<b {
                let first = word(bags + 4 * bag)
                let limit = word(bags + 4 * (bag + 1))
                guard limit > first && limit * 4 <= dword(generators - 4) else { continue }
                var lo = 0
                var hi = 127
                var looping = false
                var index = -1
                for gen in first..<limit {
                    let g = generators + gen * 4
                    switch word(g) {
                    case 43:
                        lo = Int(data[g + 2])
                        hi = Int(data[g + 3])
                    case 54: looping = word(g + 2) & 1 != 0
                    case 53: index = word(g + 2)
                    default: break
                    }
                }
                guard index >= 0 && (index + 1) * 46 <= dword(headers - 4) else { continue }
                let h = headers + index * 46
                let start = dword(h + 20)
                let end = dword(h + 24)
                guard end > start + 2 && 2 * end <= dword(samples - 4) else { continue }
                var pcm = (start..<end).map { Float(Int16(bitPattern: UInt16(word(samples + 2 * $0)))) }
                let peak = max(1, max(abs(pcm.min() ?? 0), pcm.max() ?? 0))
                for n in pcm.indices { pcm[n] /= peak }
                let loopStart = max(0, dword(h + 28) - start)
                let loopEnd = min(pcm.count - 1, dword(h + 32) - start)
                var root = Double(data[h + 40]) - Double(Int8(bitPattern: data[h + 41])) / 100
                let sr = Double(dword(h + 36))
                if (24...31).contains(program), looping && loopEnd > loopStart, sr > 0 {
                    // Very short loops quantize a period to whole samples. If
                    // the inferred root agrees with the header, remove that
                    // small tuning error instead of transposing it to every fret.
                    let f = sr / Double(loopEnd - loopStart)
                    let cycles = max(1, (440 * exp2((root - 69) / 12) / f).rounded())
                    let adjusted = 69 + 12 * log2(cycles * f / 440)
                    if abs(root - adjusted) < 0.15 { root = adjusted }
                }
                regions[program, default: []].append(
                    Region(
                        lo: lo, hi: hi, pcm: pcm,
                        loopStart: loopStart, loopEnd: looping && loopStart < loopEnd ? loopEnd : 0,
                        rate: sr, root: root))
            }
        }
    }

    func sound(_ program: Int, pitch: Int) -> Region? {
        regions[program]?.first { pitch >= $0.lo && pitch <= $0.hi }
    }
}

struct AudioTimeMap {
    let route: Timeline
    var bpm: Double
    var fixed: Bool

    func frame(_ tick: Int) -> Int {
        Int((route.seconds(tick, bpm: bpm, fixed: fixed) * audioRate).rounded())
    }
    func tick(_ frame: Int) -> Int {
        route.tick(Double(frame) / audioRate, bpm: bpm, fixed: fixed)
    }
    func effectiveBPM(_ tick: Int) -> Double {
        fixed ? bpm : route.originalBPM(tick) * bpm / max(1, route.score.bpm)
    }
    func recordingFrame(_ f: Int) -> Int {
        let offset = route.short ? route.score.offset * audioRate : 0
        if !fixed { return Int((offset + Double(f) * bpm / max(1, route.score.bpm)).rounded()) }
        let t = tick(f)
        let seconds = route.seconds(t, bpm: route.score.bpm, fixed: false)
        let remainder = Double(f - frame(t)) * bpm / max(1, route.originalBPM(t))
        return Int((offset + seconds * audioRate + remainder).rounded())
    }
}

/// Per-string sample-and-envelope state. Pitch never depends on transport speed.
/// The mixer owns active instances across tempo edits, including cross-bar ties.
private final class AudioVoice {
    let note: AudioNote
    let sample: AudioBank.Region
    let rate, slide, decay, vibrato, bend: Double
    let gain, pan, filter: Float
    var elapsed: Int
    var phase: Double
    var lowpass: Float = 0
    var seed: UInt32 = 321871
    var amplitude: Float
    let attenuation: Float
    let percussive: Bool
    let calibrationOmega: Double

    init?(_ n: AudioNote, track: Track, config: AudioConfig, age: Int) {
        let pitch = min(127, max(0, n.tone.midi))
        let muted = n.fx.contains("palm") || n.tone.dead
        let touch = n.tone.harmonic
        let program =
            muted
            ? 28
            : touch
                ? 31
                : !track.guitar && !n.melody ? track.program : (config.timbre == 1 ? 24 : config.timbre == 2 ? 27 : 25)
        guard let sample = AudioBank.main.sound(program, pitch: pitch) ?? AudioBank.main.sound(25, pitch: pitch) else {
            return nil
        }
        self.sample = sample
        note = n
        calibrationOmega = n.fx == "reference-pitch" ? 2 * .pi * 440 * exp2(Double(pitch - 69) / 12) / audioRate : 0
        percussive = n.tone.dead || n.fx == "slap" || n.fx == "tap"
        rate = sample.rate / audioRate * exp2((Double(pitch) - sample.root) / 12)
        slide = Double((n.slideFrom ?? pitch) - pitch)
        vibrato = n.fx.contains("vibrato") ? 0.22 : 0
        bend = n.fx.contains("bend") ? 2 : 0
        let velocity = min(1, max(0.05, Float(n.tone.velocity) / 127))
        pan = n.tone.s == 0 ? 0 : Float(3.5 - Double(n.tone.s)) * 0.053
        let softness: Float = n.legato.isEmpty ? 1 : 0.72
        filter = (0.22 + 0.7 * velocity) * softness
        gain = 0.37 * velocity * softness * (n.melody ? 1.2 : n.tone.s >= 4 ? 0.94 : 1)
        let exponent: Double = n.tone.ring ? 0.79 : program == 27 ? 0.83 : touch ? 0.68 : 1.13
        decay = percussive ? 47 : muted ? 18 : n.fx.contains("staccato") ? 11 : exponent
        attenuation = Float(exp(-decay / audioRate))
        elapsed = age + (n.tone.from || !n.legato.isEmpty ? 750 : 0)
        amplitude = gain * Float(exp(-decay * Double(max(0, elapsed)) / audioRate))
        phase = Double(max(0, elapsed)) * rate
    }

    func render(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
        _ count: Int, release: Int, volume: Float
    ) -> Bool {
        let delay = max(0, -elapsed)
        if delay >= count {
            elapsed += count
            return true
        }
        elapsed = max(0, elapsed)
        let wave = sample.pcm
        let loop = Double(sample.loopEnd)
        let cycle = Double(sample.loopEnd - sample.loopStart)
        let length = min(count, release + 540)
        if length <= delay { return false }
        let modulate = slide != 0 || vibrato != 0 || bend != 0
        let leftLevel = (1 - pan) * volume
        let rightLevel = (1 + pan) * volume
        if calibrationOmega > 0 {
            // A tuner needs an exact A440 reference, not a rounded soundfont
            // loop. A brief attack and release prevent start/stop transients.
            for i in delay..<length {
                let fade = min(1, Double(elapsed) / 480, Double(release + 540 - i) / 540)
                let x = calibrationOmega * Double(elapsed)
                let out = Float((sin(x) + sin(2 * x) * 0.135) * fade * 0.22)
                left[i] += out * leftLevel
                right[i] += out * rightLevel
                elapsed += 1
            }
            return release + 540 > count
        }
        for i in delay..<length {
            if loop > 0 && phase >= loop {
                phase = Double(sample.loopStart) + (phase - loop).truncatingRemainder(dividingBy: cycle)
            }
            let index = Int(phase)
            guard index < wave.count - 1 else { return false }
            let mix = Float(phase - Double(index))
            var value = wave[index] + (wave[index + 1] - wave[index]) * mix
            if percussive {
                seed = 1_664_525 &* seed &+ 1_013_904_223
                let noise = Float(Int32(bitPattern: seed)) / 2_147_483_648
                value = note.fx == "tap" ? 0.8 * value + 0.2 * noise : 0.25 * value + 0.75 * noise
            }
            lowpass += (value - lowpass) * filter
            let fade = min(1, Float(release + 540 - i) / 540)
            let out = lowpass * amplitude * fade
            left[i] += out * leftLevel
            right[i] += out * rightLevel
            if modulate {
                let t = Double(elapsed) / audioRate
                let interval = slide * max(0, 1 - t / 0.085) + bend * min(1, t / 0.2) + vibrato * sin(34 * t)
                phase += rate * exp2(interval / 12)
            } else {
                phase += rate
            }
            amplitude *= attenuation
            elapsed += 1
        }
        return release + 540 > count && amplitude > 0.000025
    }
}

final class AudioSynth {
    let score: AudioScore
    private var next = 0
    private var voices = [AudioVoice]()
    init(_ score: AudioScore) { self.score = score }

    func reset() {
        next = 0
        voices.removeAll(keepingCapacity: true)
    }

    func mix(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int,
        frame: Int, time: AudioTimeMap, config: AudioConfig
    ) {
        while next < score.notes.count {
            let n = score.notes[next]
            let start = time.frame(n.tick)
            if start >= frame + count { break }
            next += 1
            guard time.frame(n.release) > frame && score.level(n, config) > 0 else { continue }
            let spread = min(n.strum, Double(time.frame(n.end) - start) / audioRate * 0.68)
            let age = frame - start - Int(spread * audioRate)
            if let voice = AudioVoice(n, track: time.route.score.tracks[n.track], config: config, age: age) {
                voices.append(voice)
            }
        }
        let total = time.route.total
        voices.removeAll { v in
            let end = time.frame(v.note.release) - frame + (v.note.release == total ? 66150 : 0)
            return !v.render(left, right, count, release: end, volume: Float(score.level(v.note, config)))
        }
    }
}
