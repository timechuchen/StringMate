import AVFoundation
import Foundation

@main struct AudioVerification {
    static func power(_ b: AVAudioPCMBuffer, skip: Int = 0) -> Double {
        var energy = 0.0
        let n = Int(b.frameLength)
        precondition(n > skip)
        for j in skip..<n {
            let x = Double(b.floatChannelData![0][j])
            precondition(x.isFinite && abs(x) <= 1.00001)
            energy += x * x
        }
        return sqrt(energy / Double(n - skip))
    }

    static func checkCountInChanges(_ plan: AudioScore, start: Int) throws {
        var c = AudioConfig(bpm: 60, fixed: true, reference: false, countIn: 1, a: start, b: start + ppq, rest: 0.2)
        let player = try AudioRender(plan, config: c, tick: start)
        let beat = Int(audioRate)  // One beat at 60 BPM.
        _ = try player.render(beat / 2)
        c.bpm = 120
        try player.configure(c)
        let remainder = try player.render(beat / 4)
        precondition(power(remainder.buffer) == 0, "Changing tempo repeated the count-in click")
        _ = try player.render(beat / 4)  // Halfway through the second beat.
        c.bpm = 60
        try player.configure(c)
        let onset = try player.render(5 * beat / 2 + 1)
        precondition(onset.slices.map(\.remaining) == [3, 2, 1, 0])
        precondition(player.frame == player.time.frame(start) + 1)

        // Finish the one-beat loop and change tempo halfway through the rest.
        let halfRest = Int(c.rest * audioRate) / 2
        _ = try player.render(beat - 1 + halfRest)
        c.bpm = 120
        try player.configure(c)
        let next = try player.render(halfRest + 1)
        precondition(next.slices.count == 2 && next.slices[0].resting && next.slices[1].remaining == 4)
        precondition(next.slices[1].sample - next.slices[0].sample == halfRest)
    }

    @MainActor static func main() async throws {
        let songs = try Database.bundled()
        let sources = CommandLine.arguments.contains("--synth-only") ? [false] : [true, false]
        let full = CommandLine.arguments.contains("--full")
        var frames = 0
        for p in [24, 25, 27, 28, 31] {
            for pitch in 40...88 {
                precondition(AudioBank.main.sound(p, pitch: pitch) != nil)
            }
        }
        var reads = 0
        for song in songs {
            for short in [false, true] {
                let map = Timeline(score: song, short: short)
                let plan = AudioScore(map)
                let attack = plan.notes.first(where: { !$0.melody && !$0.tone.from })!.tick
                for ref in sources {
                    var c = AudioConfig()
                    c.reference = ref
                    c.bpm = short ? 0.75 * song.bpm : song.bpm
                    let player = try AudioRender(plan, config: c, tick: attack)
                    let audio = try player.render(88200)
                    let level = power(audio.buffer)
                    precondition(level > 0.0001, "Silent: \(song.title), short \(short), reference \(ref)")
                    let expected = map.tick(map.seconds(attack, bpm: c.bpm, fixed: false) + 2, bpm: c.bpm, fixed: false)
                    precondition(abs(audio.slices.first!.position(at: 88200) - expected) <= 1)
                    if full {
                        let run = try AudioRender(plan, config: c, tick: 0)
                        while !run.finished {
                            let output = try run.render(8192)
                            let size = Int(output.buffer.frameLength)
                            precondition(size > 0 && size <= 8192)
                            precondition(power(output.buffer).isFinite)
                            frames += size
                        }
                        let tail = short ? 0.0 : ref ? song.tail * song.bpm / c.bpm : 1.5
                        precondition(abs(run.sample - run.time.frame(map.total) - Int(tail * audioRate)) < 2)
                    }
                    reads += 1
                }
            }
        }
        if full { print("Continuous playback frames:", frames) }
        let real = Timeline(score: songs.first { $0.title == "真的爱你" }!)
        let plan = AudioScore(real)
        try checkCountInChanges(plan, start: real.starts[18])
        for i in [18, 41] {
            let start = real.starts[i]
            let second = plan.notes.filter {
                !$0.melody && $0.tone.s == 2 && $0.tick >= start + 1680 && $0.tick < start + 3840
            }
            precondition(second.count == 1 && second[0].end - second[0].tick == 2160)
            for ref in sources {
                var c = AudioConfig()
                c.bpm = 60
                c.reference = ref
                let p = try AudioRender(plan, config: c, tick: start + 1680)
                let first = try p.render(22050)
                precondition(power(first.buffer) > 0.0001)
                let before = p.time.tick(p.frame)
                c.bpm = 85
                try p.configure(c)
                let after = p.time.tick(p.frame)
                let rest = try p.render(44100)
                precondition(before == after && power(rest.buffer, skip: 35000) > 0.0001)
            }
        }
        let iron = Timeline(score: songs.first { $0.title == "铁血丹心" }!)
        let t = AudioTimeMap(route: iron, bpm: 90, fixed: false)
        precondition(t.effectiveBPM(iron.starts[67]) == 72)
        let f = AudioTimeMap(route: iron, bpm: 90, fixed: true)
        precondition(f.effectiveBPM(iron.starts[67]) == 90)
        precondition(f.recordingFrame(f.frame(iron.total)) == 139 * 44100)
        var c = AudioConfig()
        c.reference = sources.first!
        c.bpm = 60
        c.a = real.starts[18]
        c.b = c.a! + ppq
        c.rest = 0.2
        c.repeats = 5
        c.step = 30
        c.every = 2
        c.target = 120
        c.countIn = 1
        c.click = true
        let loops = try AudioRender(plan, config: c, tick: c.a!)
        var last = -1
        var rates = [Double]()
        while !loops.finished {
            let b = try loops.render(882)
            precondition(b.buffer.frameLength > 0)
            for s in b.slices where s.laps > last {
                last = s.laps
                rates.append(s.time.bpm)
            }
        }
        precondition(rates == [60, 60, 90, 90, 120] && loops.laps == 5)
        let expected = 5 * (2 * 44100 + 2 * 29400 + 22050) + 4 * 8820
        precondition(abs(loops.sample - expected) <= 5)
        precondition(loops.time.tick(loops.frame) == c.b)
        print(
            "Audio OK: \(reads) reference/synth route checks, measure 19 ties on both passes, live speed, tempo map, count-in, 5 loops at \(rates) BPM."
        )
        if CommandLine.arguments.contains("--live") {
            let p = AudioPlayer()
            p.load(real)
            var error: String?
            p.onError = { error = $0 }
            var config = AudioConfig()
            config.volume = 0  // exercise the device sample clock without audible output
            config.reference = sources.first!
            config.bpm = 60
            p.configure(config)
            p.play()
            try await Task.sleep(for: .milliseconds(900))
            guard error == nil, p.playing, p.tick > 0 else {
                print("Output check failed", error ?? "the player clock did not advance")
                throw CocoaError(.executableRuntimeMismatch)
            }
            let before = p.tick
            config.bpm = 120
            p.configure(config)
            try await Task.sleep(for: .milliseconds(700))
            let after = p.tick
            precondition(after > before + 850)
            p.pause()
            try await Task.sleep(for: .milliseconds(200))
            precondition(p.tick == after && !p.playing)
            p.seek(real.starts[41] + 1680)
            p.play()
            try await Task.sleep(for: .milliseconds(450))
            precondition(p.tick > real.starts[41] + 1680)
            p.pause()
            print("Output clock OK:", before, after, p.tick)
        }
    }
}
