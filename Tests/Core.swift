import AVFoundation
import Foundation

@main struct Verify {
    static func main() throws {
        let all = try Database.bundled()
        precondition(all.count == 19)
        var count = 0
        var abridged = 0
        for score in all {
            let file = try AVAudioFile(
                forReading: Assets.root.appendingPathComponent("Audio").appendingPathComponent(score.audio!))
            let duration = Double(file.length) / file.fileFormat.sampleRate
            precondition(
                abs(duration - score.duration) < 0.1, "\(score.title) expected \(score.duration) got \(duration)")
            count += score.order.count
            abridged += score.practice.count
            for short in [false, true] {
                let time = Timeline(score: score, short: short)
                for bpm in [20.0, 60, 85, 135, 300] {
                    for fixed in [false, true] {
                        for tick in stride(from: 0, through: time.total, by: 113) {
                            let s = time.seconds(tick, bpm: bpm, fixed: fixed)
                            precondition(time.tick(s, bpm: bpm, fixed: fixed) == tick)
                        }
                    }
                }
                precondition(time.sections.allSatisfy { 0 <= $0.tick && $0.tick < time.total })
            }
            print(score.title, score.order.count, score.practice.count, duration)
        }
        precondition(count == 1011 && abridged == 459)
        let beyond = Timeline(score: all[15])
        for i in [18, 41] {
            let bar = beyond.bars[i]
            precondition(bar.number == 19 && bar.tab.last!.notes[0].from && bar.tab.last!.d == 1920)
            precondition(bar.tab.dropLast().last!.notes[0].to && bar.tab.dropLast().last!.t == 1680)
        }
        let iron = Timeline(score: all[9])
        precondition(iron.seconds(iron.starts[67], bpm: 120, fixed: false) == 134)
        precondition(iron.originalBPM(iron.starts[67]) == 96)
        let canon = Timeline(score: all[3])
        precondition(canon.bars[20].tab.contains { $0.c == "G" && $0.t == 1920 })
        precondition(canon.bars[20].mel.contains { $0.from && $0.t == 1920 })
        precondition(Timeline(score: all[16], short: true).bars[0].number == 5)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let db = try Database(url: file)
        try db.write(all[15], key: "test")
        do {
            try db.transaction {
                try db.execute("DELETE FROM documents")
                throw MateError("模拟中断")
            }
        } catch {}
        let saved = try db.read(Score.self, query: "SELECT contents FROM documents")
        precondition(saved.first?.id == all[15].id)
        print("Core OK")
    }
}
