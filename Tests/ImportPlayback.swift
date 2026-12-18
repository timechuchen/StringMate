import AVFoundation
import Foundation

/// End-to-end, headless exercise of the application's real importer, database,
/// route builder and AVAudioPCMBuffer producer. Never opens an audio device.
@main struct ImportPlayback {
    static func energy(_ buffer: AVAudioPCMBuffer, _ range: Range<Int>) -> Double {
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]
        var sum = 0.0
        for i in range {
            let l = Double(left[i])
            let r = Double(right[i])
            precondition(l.isFinite && r.isFinite && abs(l) <= 1.00001 && abs(r) <= 1.00001)
            sum += l * l + r * r
        }
        return sum
    }
    static func save(_ sources: [URL], to file: URL) throws {
        let db = try Database(url: file)
        for url in sources {
            let data = try Data(contentsOf: url)
            let score = try ScoreImporter.parse(data, filename: url.lastPathComponent).checked()
            let entry = StoredImport(filename: url.lastPathComponent, data: data, score: score, added: Date())
            try db.transaction { try db.write(entry, key: "file:" + score.id) }
        }
    }
    static func play(_ score: Score, track: Int, short: Bool) throws -> Double {
        let route = Timeline(score: score, short: short, track: track)
        let plan = AudioScore(route)
        guard let first = plan.notes.first(where: { !$0.melody && $0.track == track && !$0.tone.from && !$0.tone.dead })
        else { return 0 }
        let start = first.tick
        let stop = min(route.total, start + ppq * 2)
        var config = AudioConfig()
        config.reference = false
        config.click = false
        config.bpm = 73
        config.fixed = true
        config.a = start
        config.b = stop
        config.repeats = 3
        let render = try AudioRender(plan, config: config, tick: start)
        var frames = [0, 0, 0]
        var sums = [0.0, 0.0, 0.0]
        var changed = false
        while !render.finished {
            let portion = try render.render(1303)
            let length = Int(portion.buffer.frameLength)
            precondition(length > 0 && render.sample <= 44100 * 8)
            let head = render.sample - length
            for (i, slice) in portion.slices.enumerated() {
                let end = i + 1 < portion.slices.count ? portion.slices[i + 1].sample - head : length
                let indices = slice.sample - head..<end
                frames[slice.laps] += indices.count
                sums[slice.laps] += energy(portion.buffer, indices)
            }
            if !changed && !render.finished {
                let before = render.time.tick(render.frame)
                config.bpm = 137
                try render.configure(config)
                precondition(abs(before - render.time.tick(render.frame)) <= 1)
                changed = true
            }
        }
        precondition(changed && render.laps == 3 && render.time.tick(render.frame) == stop)
        precondition(frames[1] == frames[2] && frames[1] == render.time.frame(stop) - render.time.frame(start))
        var minimum = 1.0
        for i in frames.indices {
            let rms = sqrt(sums[i] / (2 * Double(frames[i])))
            precondition(rms > 0.0001, "Silent pass \(i+1) in \(score.title), track \(track+1)")
            minimum = min(minimum, rms)
        }
        return minimum
    }
    static func main() throws {
        let sources = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let formats = Set(sources.map { $0.pathExtension.lowercased() })
        guard formats == Set(ScoreImporter.extensions) else { throw MateError("请传入全部八个扩展名的真实样本路径") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("round-trip.sqlite")
        try save(sources, to: file)
        // Open a new connection to force the same read and decode as app launch.
        let restored = try Database(url: file, readonly: true).imported()
        precondition(restored.count == sources.count)
        var checks = 0
        for (url, entry) in zip(sources, restored) {
            let original = try Data(contentsOf: url)
            precondition(entry.filename == url.lastPathComponent && entry.data == original)
            let score = try entry.score.checked()
            precondition(score.audio == nil)
            var levels = [Double]()
            for index in score.tracks.indices {
                for short in score.practice.isEmpty ? [false] : [false, true] {
                    let level = try play(score, track: index, short: short)
                    if level > 0 {
                        checks += 1
                        levels.append(level)
                    }
                }
            }
            precondition(!levels.isEmpty)
            print(
                url.pathExtension, score.title, "tracks", score.tracks.count, "runs", levels.count,
                "min. RMS", String(format: "%.6f", levels.min()!))
        }
        print(
            "Offline re-open, track selection, tempo 73 → 137 and three A–B passes:", checks, "checks across",
            formats.count, "formats")
    }
}
