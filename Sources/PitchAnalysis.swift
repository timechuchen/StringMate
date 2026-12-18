import Accelerate
import Foundation

enum Pitch {
    static func hz(_ midi: Int) -> Double { 440 * exp2(Double(midi - 69) / 12) }
    static func midi(_ frequency: Double) -> Double { 69 + 12 * log2(max(0.01, frequency) / 440) }
    static func name(_ midi: Int) -> String {
        let n = max(0, min(127, midi))
        return ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][n % 12] + String(n / 12 - 1)
    }
}

struct PitchFrame {
    let time: Double
    let frequency: Double?
    let level: Float
    let onset: Bool
}

/// Monophonic YIN on rolling, downsampled microphone windows. The cumulative
/// mean normalized difference suppresses octave jumps caused by harmonics.
/// Low-energy or nonperiodic windows are returned as unknown.
final class PitchDetector {
    private var history = [Float]()
    private var prior: Int?
    private var candidate: Int?
    private var stable = 0
    private var quiet = 0
    private var previousLevel: Float = 0
    private var lastAttack = -1e6
    private var triggered = false
    private var recent = [Double]()

    func process(_ samples: [Float], rate: Double, time: Double) -> PitchFrame {
        guard rate >= 8000, samples.count >= 2 else {
            return PitchFrame(time: time, frequency: nil, level: 0, onset: false)
        }
        let window = Int(rate * 0.062)
        history.append(contentsOf: samples)
        if history.count > window { history.removeFirst(history.count - window) }
        var level: Float = 0
        vDSP_rmsqv(samples, 1, &level, vDSP_Length(samples.count))
        if level > max(previousLevel * 1.75, 0.004) { triggered = true }
        previousLevel = level
        guard history.count >= window && level > 0.0015,
            let pitch = Self.yin(history, rate: rate)
        else {
            quiet += 1
            if quiet >= 2 {
                prior = nil
                candidate = nil
                recent.removeAll()
                stable = 0
            }
            return PitchFrame(time: time, frequency: nil, level: level, onset: false)
        }
        quiet = 0
        let note = Int(Pitch.midi(pitch).rounded())
        if candidate == note {
            stable += 1
        } else {
            candidate = note
            stable = 1
            recent.removeAll(keepingCapacity: true)
        }
        recent.append(pitch)
        if recent.count > 3 { recent.removeFirst() }
        let onset = (triggered || note != prior) && stable >= 2 && time - lastAttack > 0.074
        if onset {
            lastAttack = time
            prior = note
            triggered = false
        }
        let smooth = recent.sorted()[recent.count / 2]
        return PitchFrame(time: time, frequency: smooth, level: level, onset: onset)
    }

    static func yin(_ samples: [Float], rate: Double) -> Double? {
        let stride = max(1, Int(rate / 12000))
        let fs = rate / Double(stride)
        let n = samples.count / stride
        let lo = max(2, Int(fs / 1375))
        let hi = min(n / 2 - 1, Int(fs / 53))
        guard n > 4 && hi > lo else { return nil }
        var x = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var sum: Float = 0
            for j in 0..<stride { sum += samples[i * stride + j] }
            x[i] = sum / Float(stride)
        }
        var diff = [Float](repeating: 1, count: hi + 2)
        x.withUnsafeBufferPointer { data in
            let base = data.baseAddress!
            var sum: Float = 0
            for lag in 1...hi + 1 {
                var distance: Float = 0
                vDSP_distancesq(base, 1, base + lag, 1, &distance, vDSP_Length(n - hi - 1))
                sum += distance
                diff[lag] = sum > 1e-9 ? distance * Float(lag) / sum : 1
            }
        }
        guard
            let period = (lo...hi).first(where: {
                diff[$0] < 0.17 && diff[$0] < diff[$0 - 1] && diff[$0] <= diff[$0 + 1]
            })
        else { return nil }
        let (a, b, c) = (diff[period - 1], diff[period], diff[period + 1])
        let curvature = a - 2 * b + c
        let offset = curvature > 0 ? 0.5 * (a - c) / curvature : 0
        let result = fs / (Double(period) + Double(offset))
        return (53...1400).contains(result) ? result : nil
    }
}

struct PitchTarget {
    let tick: Int
    let number: Int
    let note: Tone
    let multi: Bool
    let second: Double
    let tempo: Double
}

struct PitchResult: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var song: String
    var bpm: Double
    var timed: Bool
    var correct = 0
    var extra = 0
    var missed = 0
    var skipped = 0
    var deviations = [Int]()  // ms. The first attack anchors the timeline.
    var errors = [Int: Int]()
    var seconds = 0.0
    // Optional to preserve sessions written before per-note assessment.
    var targets: Int? = nil
    var pitchErrorSum: Int? = nil
    var stableBPM: Double? = nil
    var longestRun: Int? = nil
    var completion: Double? {
        guard let targets, targets > 0 else { return nil }
        return Double(correct) / Double(targets)
    }
    var meanPitchError: Int? {
        guard let pitchErrorSum, correct > 0 else { return nil }
        return Int((Double(pitchErrorSum) / Double(correct)).rounded())
    }
    var attempted: Int { correct + missed + extra + skipped }
    var score: Int? {
        guard attempted > 0 else { return nil }
        return Int((Double(correct * 100) / Double(attempted)).rounded())
    }
    var meanOffset: Int? {
        deviations.isEmpty ? nil : deviations.reduce(0) { $0 + abs($1) } / deviations.count
    }
}

/// The first matched onset anchors timed practice to the input sample clock.
/// Waiting mode deliberately has no timeout. Skips are never successful notes.
struct PitchSession {
    let goals: [PitchTarget]
    var index = 0
    var result: PitchResult
    var feedback = "弹出目标音开始"
    var anchor: Double?
    var lastTime: Double?
    var lastGoal: Double?
    private var steady = [Double]()
    private var steadyRate: Double?
    var current: PitchTarget? { goals.indices.contains(index) ? goals[index] : nil }

    init(_ route: Timeline, start: Int, config: AudioConfig, timed: Bool) {
        let bpm = config.bpm > 0 ? config.bpm : route.score.bpm
        result = PitchResult(song: route.score.id, bpm: bpm, timed: timed)
        let end = min(config.b ?? route.total, route.total)
        let begin = start >= end || start < (config.a ?? 0) ? config.a ?? 0 : start
        var list = [PitchTarget]()
        for i in route.bars.indices where route.starts[i] < end && route.starts[i] + route.bars[i].ticks > begin {
            let bar = route.bars[i]
            var groups = [Int: [Tone]]()
            for attack in bar.tab {
                let tick = route.starts[i] + attack.t
                guard tick >= begin && tick < end else { continue }
                groups[tick, default: []] += attack.notes.filter { !$0.from && !$0.dead && $0.midi > 0 }
            }
            for tick in groups.keys.sorted() {
                guard let notes = groups[tick], let high = notes.max(by: { $0.midi < $1.midi }) else { continue }
                let tempo = config.fixed ? bpm : route.originalBPM(tick) * bpm / max(1, route.score.bpm)
                list.append(
                    PitchTarget(
                        tick: tick, number: bar.number, note: high, multi: notes.count > 1,
                        second: route.seconds(tick, bpm: bpm, fixed: config.fixed), tempo: tempo))
            }
        }
        goals = list
        result.targets = list.count
        result.longestRun = 0
    }

    // A single run must be at one effective tempo. Silence, skipped notes,
    // chord reductions and tempo changes cannot bridge two candidate runs.
    private mutating func evaluate(_ goal: PitchTarget, cents: Double, offset: Double?) {
        result.pitchErrorSum = (result.pitchErrorSum ?? 0) + Int(abs(cents).rounded())
        let deviation = abs(offset ?? 0)
        guard result.timed && !goal.multi && abs(cents) <= 35 && deviation <= 0.09 else {
            steady.removeAll()
            return
        }
        if steadyRate != goal.tempo {
            steady.removeAll()
            steadyRate = goal.tempo
        }
        steady.append(deviation)
        if steady.count > 16 { steady.removeFirst() }
        result.longestRun = max(result.longestRun ?? 0, steady.count)
        // The anchoring attack contributes no measured timing deviation.
        guard steady.count == 16, steady.suffix(15).reduce(0, +) / 15 <= 0.060 else { return }
        result.stableBPM = max(result.stableBPM ?? 0, goal.tempo)
    }

    mutating func skip() {
        guard current != nil else { return }
        steady.removeAll()
        result.skipped += 1
        index += 1
        anchor = nil
        lastTime = nil
        lastGoal = nil
        feedback = "已跳过，未计为命中"
    }

    private func window() -> Double {
        guard let goal = current else { return 0 }
        let span = goals.indices.contains(index + 1) ? goals[index + 1].second - goal.second : 0.4
        return min(0.19, max(0.06, span * 0.48))
    }

    mutating func receive(_ frame: PitchFrame) {
        if result.timed, let anchor {
            while let goal = current, frame.time - anchor - goal.second > window() {
                steady.removeAll()
                result.missed += 1
                result.errors[goal.number, default: 0] += 1
                feedback = "未检出 " + Pitch.name(goal.note.midi)
                index += 1
            }
        }
        guard let goal = current, let frequency = frame.frequency, frame.onset else { return }
        let pitch = Pitch.midi(frequency)
        let delta = anchor.map { frame.time - $0 - goal.second }
        let early = result.timed && (delta ?? 0) < -window()
        if early || abs(pitch - Double(goal.note.midi)) > 0.45 {
            steady.removeAll()
            result.extra += 1
            result.errors[goal.number, default: 0] += 1
            feedback = early ? "弹早了，请听准节拍" : "听到 " + Pitch.name(Int(pitch.rounded())) + "，请再试一次"
            return
        }
        result.correct += 1
        var offset: Double?
        if result.timed {
            if anchor == nil { anchor = frame.time - goal.second }
            offset = delta
        } else if let lastTime, let lastGoal {
            offset = frame.time - lastTime - (goal.second - lastGoal)
        }
        evaluate(goal, cents: 100 * (pitch - Double(goal.note.midi)), offset: offset)
        lastTime = frame.time
        self.lastGoal = goal.second
        if let offset {
            let ms = Int((offset * 1000).rounded())
            result.deviations.append(ms)
            feedback = abs(ms) < 30 ? "音高、节拍吻合" : "音高吻合 · " + (ms < 0 ? "早 " : "晚 ") + String(abs(ms)) + " ms"
        } else {
            feedback = "音高吻合"
        }
        index += 1
    }
}
