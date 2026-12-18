import AVFoundation
import Foundation

@main struct VerifyPitch {
    static func main() throws {
        for hz in [44100.0, 48000.0, 96000.0] {
            for midi in [38, 40, 45, 50, 55, 59, 64, 72, 76, 88] {
                let f = Pitch.hz(midi)
                let detector = PitchDetector()
                var frames = [PitchFrame]()
                let size = Int(hz * 0.02)
                for part in 0..<22 {
                    var samples = [Float]()
                    for j in 0..<size {
                        let t = Double(j + size * part) / hz
                        let phase = 2 * Double.pi * f * t
                        samples.append(Float(0.2 * sin(phase) + 0.03 * sin(phase * 2) + 0.02 * sin(phase * 3)))
                    }
                    frames.append(detector.process(samples, rate: hz, time: Double(part) * 0.02))
                }
                precondition(frames.filter { $0.onset }.count == 1)
                let actual = frames.last!.frequency!
                let cents = (Pitch.midi(actual) - Double(midi)) * 100
                precondition(abs(cents) < (midi > 80 ? 12.0 : 4.5), "pitch \(f) Hz at \(hz): \(cents) cents error")
            }
        }
        let silence = [Float](repeating: 0, count: 4096)
        precondition(PitchDetector.yin(silence, rate: 44100) == nil)
        var seed: UInt32 = 53
        let noise = (0..<4096).map { _ -> Float in
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return Float(Int32(bitPattern: seed)) / 2_147_483_648
        }
        precondition(PitchDetector.yin(noise, rate: 44100) == nil)
        // Exercise the same sampled guitar the user hears offline.
        var notes = [Attack]()
        for (i, midi) in [40, 45, 50, 55, 59, 64].enumerated() {
            notes.append(Attack(t: i * ppq, d: ppq, notes: [Tone(s: 6 - i, f: 0, midi: midi)]))
        }
        let bar = Bar(number: 1, ticks: 6 * ppq, bpm: 60, meter: "6/4", tab: notes, mel: [])
        let fixture = Timeline(
            score: Score(
                id: "test", title: "open", artist: "", key: "C", shapeKey: "C", bpm: 60,
                tracks: [Track(name: "guitar", bars: [bar])], order: [0], practice: [], sections: [], shortSections: [])
        )
        var cfg = AudioConfig()
        cfg.reference = false
        cfg.bpm = 60
        for timbre in 0..<3 {
            cfg.timbre = timbre
            for (index, n) in notes.enumerated() {
                var single = fixture.score
                single.tracks[0].bars[0].tab = [n]
                let player = try AudioRender(AudioScore(Timeline(score: single)), config: cfg, tick: index * ppq)
                let b = try player.render(44100).buffer
                // The E2 attack in the steel bank spans ~0.67 s. Evaluate
                // tuning on the steady held portion, after the pick transient.
                let samples = Array(UnsafeBufferPointer(start: b.floatChannelData![0] + 36000, count: 3100))
                let expected = n.notes[0].midi
                guard let f = PitchDetector.yin(samples, rate: audioRate) else { fatalError("Missing pitch") }
                let error = abs(Pitch.midi(f) - Double(expected))
                precondition(error < 0.05, "timbre \(timbre): expected \(expected), got \(Pitch.midi(f))")
            }
        }
        let songs = try Database.bundled()
        let map = Timeline(score: songs.first { $0.title == "真的爱你" }!)
        let start = map.starts[18]
        var waiting = PitchSession(map, start: start, config: cfg, timed: false)
        precondition(waiting.current?.note.midi == 60 && waiting.current?.multi == true)
        let wrong = PitchFrame(time: 1, frequency: Pitch.hz(63), level: 0.4, onset: true)
        waiting.receive(wrong)
        precondition(waiting.index == 0 && waiting.result.extra == 1)
        waiting.receive(PitchFrame(time: 2, frequency: Pitch.hz(60), level: 0.3, onset: true))
        precondition(waiting.index == 1 && waiting.result.correct == 1)
        waiting.receive(PitchFrame(time: 6, frequency: nil, level: 0, onset: false))
        precondition(waiting.index == 1)
        waiting.skip()
        precondition(waiting.index == 2 && waiting.result.skipped == 1 && waiting.result.score == 33)
        var timed = PitchSession(map, start: start, config: cfg, timed: true)
        timed.receive(PitchFrame(time: 1, frequency: Pitch.hz(60), level: 0.9, onset: true))
        timed.receive(PitchFrame(time: 1.25, frequency: Pitch.hz(60), level: 0.7, onset: true))
        timed.receive(PitchFrame(time: 1.75, frequency: Pitch.hz(60), level: 0.7, onset: true))
        precondition(timed.result.missed == 1 && timed.result.correct == 3 && timed.result.meanOffset == 0)
        var repeated = fixture.score
        repeated.order = [0, 0, 0]
        let line = Timeline(score: repeated)
        for mode in ["stable", "wait", "skipped", "late", "sharp"] {
            var run = PitchSession(line, start: 0, config: cfg, timed: mode != "wait")
            for (i, target) in run.goals.enumerated() {
                if i == 8 && mode == "skipped" {
                    run.skip()
                    continue
                }
                let offset = mode == "late" && i > 0 ? 0.08 : 0
                let scale = mode == "sharp" ? exp2(0.4 / 12) : 1
                run.receive(
                    PitchFrame(
                        time: target.second + offset, frequency: Pitch.hz(target.note.midi) * scale,
                        level: 0.1, onset: true))
                if i < 15 { precondition(run.result.stableBPM == nil) }
            }
            precondition(run.result.stableBPM == (mode == "stable" ? 60 : nil))
            precondition(run.result.completion == (mode == "skipped" ? 17.0 / 18 : 1))
            let encoded = try JSONEncoder().encode(run.result)
            let roundtrip = try JSONDecoder().decode(PitchResult.self, from: encoded)
            precondition(roundtrip.stableBPM == run.result.stableBPM)
        }
        print("Pitch checks OK")
    }
}
