import Foundation
import SwiftUI

@main struct StateChecks {
    @MainActor static func checkLyricTracks(_ app: Studio, source: Score) throws {
        var score = source
        score.id = "split-lyric-test"
        score.audio = nil
        var guitar = score.tracks[0]
        for i in guitar.bars.indices { guitar.bars[i].mel = [] }
        var vocal = score.tracks[0]
        vocal.muted = true
        score.tracks = [guitar, vocal]
        let file = StoredImport(filename: "test.gp", data: Data(), score: score, added: Date())
        try app.add(file, track: 0)
        precondition(app.value(score).melody == 1 && app.value(score).numbered.lyrics)
        var old = SongState()
        old.position = 960
        old.tab.lyrics = false
        app.journal.states[score.id] = old
        app.open(score)
        precondition(app.timeline?.track == 0 && app.timeline?.melody == 1)
        precondition(app.player.tick == 960 && !app.state.tab.lyrics && !app.state.numbered.lyrics)
        app.selectMelody(0)
        app.close()
        try app.reload()
        app.open(score)
        precondition(app.timeline?.melody == 0 && app.timeline?.firstLyricBar == nil)
        app.selectTrack(1)
        precondition(app.timeline?.track == 1 && app.timeline?.melody == 0)
        app.selectMelody(nil)
        app.selectTrack(0)
        precondition(app.timeline?.melody == 1 && app.player.tick == 960)
        app.close()
        old.track = 1
        app.journal.states[score.id] = old
        app.open(score)
        precondition(app.timeline?.track == 1 && app.timeline?.melody == 0)
        try app.removeImported(score)
    }

    @MainActor static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = Studio(location: dir)
        precondition(app.issue == nil && app.songs.count == 19)
        let song = app.songs.first { $0.title == "真的爱你" }!
        try checkLyricTracks(app, source: song)
        let encoded = JSONEncoder()
        encoded.outputFormatting = [.sortedKeys]
        let original = try encoded.encode(song)
        app.open(song)
        let line = app.timeline!
        let t = line.starts[41]
        precondition(line.bars[41].number == 19 && line.bars[41].pass > 1)
        precondition(!line.lyrics(at: t).isEmpty)
        app.player.seek(t)
        app.state.audio.bpm = 83
        app.state.audio.a = t
        app.state.audio.b = t + 3840
        app.state.tab.size = 1.3
        app.state.numbered.size = 1.1
        app.state.simple = true
        app.state.numbered.lyrics = true
        app.state.numbered.pageTurn = true
        let shape = HandAnalysis.shape(line, tick: t, options: app.state.hand)
        let point = shape.points.first { $0.tone.f > 0 }!
        app.state.hand.fingers[point.id] = 3
        app.favorite(song)
        app.journal.playlists["原件验证"] = [song.id]
        app.changeVersion()
        precondition(app.state.short && app.state.audio.a == nil)
        app.player.seek(1000)
        app.changeVersion()
        precondition(!app.state.short && app.player.tick == t && app.state.audio.a == t)
        app.close()
        precondition(app.journal.records.isEmpty)
        let other = Studio(location: dir)
        other.open(other.songs.first { $0.id == song.id }!)
        precondition(other.player.tick == t && other.state.short == false)
        precondition(other.state.favorite && other.state.simple && other.state.numbered.lyrics)
        precondition(other.state.tab.size == 1.3 && other.state.numbered.size == 1.1 && other.state.numbered.pageTurn)
        precondition(
            other.state.audio.bpm == 83 && other.state.audio.b == t + 3840 && other.state.hand.fingers[point.id] == 3)
        let reopened = try encoded.encode(other.timeline!.score)
        precondition(reopened == original && other.timeline!.score.bpm == 77)
        if CommandLine.arguments.contains("--live") {
            other.state.audio.volume = 0
            other.state.audio.reference = false
            other.toggle()
            for _ in 0..<100 {
                if other.player.tick > t + 80 || other.issue != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            let first = other.player.tick
            other.state.simple = false
            other.state.simple = true
            guard first > t && other.player.playing && other.player.tick == first && other.player.laps == 0 else {
                print("Failed", t, first, other.player.tick, other.player.playing, other.player.laps, other.issue ?? "")
                exit(1)
            }
            other.state.audio.bpm = 112
            try await Task.sleep(for: .milliseconds(550))
            other.toggle()
            precondition(other.player.tick > first && other.state.plays == 1 && other.journal.seconds(Date()) > 0)
            precondition(other.journal.states[song.id]?.position == other.player.tick)
            print(
                "Mac output (silent): preserved clock during live score switch and BPM change", first, other.player.tick
            )
        }
        other.close()
        other.open(song, read: true)
        other.player.seek(0)
        let prior = other.journal.seconds(Date())
        other.pulse()
        precondition(other.journal.seconds(Date()) == prior)
        other.startTiming()
        try await Task.sleep(for: .milliseconds(140))
        other.stopTiming()
        precondition(other.journal.seconds(Date()) > prior && other.journal.records.last?.bpm == 0)
        other.close()
        for path in CommandLine.arguments.dropFirst() where !path.hasPrefix("--") {
            let url = URL(fileURLWithPath: path)
            let bytes = try Data(contentsOf: url)
            let score = try ScoreImporter.parse(bytes, filename: url.lastPathComponent)
            let file = StoredImport(filename: url.lastPathComponent, data: bytes, score: score, added: Date())
            try other.add(file, track: score.guitarIndex)
            do {
                try other.add(file, track: 0)
                preconditionFailure("duplicate")
            } catch is MateError {}
        }
        let saved = LibraryCopy(journal: other.journal, files: try other.db!.imported())
        let backup = try JSONDecoder().decode(LibraryCopy.self, from: encoded.encode(saved))
        let verified = try backup.verify()
        let fresh = Studio(location: dir.appendingPathComponent("restore"))
        try fresh.restore(backup, verified: verified)
        let after = try fresh.db!.imported()
        precondition(fresh.journal.playlists["原件验证"] == [song.id] && fresh.value(song).favorite)
        precondition(after.map(\.data) == saved.originals.map(\.data))
        var invalid = backup
        invalid.journal.states[song.id]!.track = Int.max
        do {
            _ = try invalid.verify()
            preconditionFailure("invalid track")
        } catch {}
        if !verified.isEmpty {
            invalid = backup
            invalid.originals[0].data.append(0)
            do {
                _ = try invalid.verify()
                preconditionFailure("hash mismatch")
            } catch {}
            let imported = verified[0].score
            fresh.open(imported)
            fresh.journal.playlists["测试歌单"] = [imported.id]
            fresh.journal.plan.insert(imported.id)
            try fresh.removeImported(imported)
            let afterRemoval = Studio(location: dir.appendingPathComponent("restore"))
            precondition(
                afterRemoval.info[imported.id] == nil && afterRemoval.journal.playlists["测试歌单"]?.isEmpty == true)
            precondition(!afterRemoval.journal.plan.contains(imported.id) && afterRemoval.info[song.id] != nil)
        }
        print(
            "Persistence OK: original score, route, pass, loop, fingers, both paper preferences, backup/restore, rejected invalid data,",
            verified.count, "originals")
    }
}
