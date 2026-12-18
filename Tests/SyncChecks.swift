import Foundation

@main enum SyncTests {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(FolderSync.filename)
        let catalog = try Database.bundled()
        let id = catalog[0].id
        let other = catalog[1].id
        var originals = [StoredImport]()
        for path in CommandLine.arguments.dropFirst() {
            let source = URL(fileURLWithPath: path)
            let bytes = try Data(contentsOf: source)
            let score = try ScoreImporter.parse(bytes, filename: source.lastPathComponent)
            originals.append(StoredImport(filename: source.lastPathComponent, data: bytes, score: score, added: Date()))
        }

        var first = Journal()
        var s = SongState()
        s.audio.bpm = 73
        s.title = "本周练习"
        s.favorite = true
        s.practiced = Date(timeIntervalSince1970: 100)
        s.hand.fingers["one"] = 3
        first.states[id] = s
        first.playlists["常练"] = [id]
        first.feedback = [PitchResult(song: id, bpm: 73, timed: false, correct: 12)]
        first.plan = [id]
        first.records = [Record(song: id, day: Date(timeIntervalSince1970: 100), seconds: 120, bpm: 73)]
        let initial = LibraryCopy(journal: first, files: originals)
        let a = try FolderSync.prepare(local: initial, folder: folder, policy: .local)
        precondition(a.original == nil && a.addedToFolder == originals.count)
        precondition(!FileManager.default.fileExists(atPath: file.path))
        try FolderSync.publish(a)
        let saved = try Data(contentsOf: file)
        precondition(saved == a.payload)

        var second = Journal()
        s.favorite = false
        s.audio.bpm = 91
        s.title = "慢练"
        s.practiced = Date(timeIntervalSince1970: 200)
        s.hand.fingers = ["two": 2]
        second.states[id] = s
        second.playlists["常练"] = [other]
        second.plan = [other]
        second.feedback = first.feedback
        second.records = first.records
        second.records[0].seconds = 130
        second.records.append(Record(song: other, day: Date(timeIntervalSince1970: 101), seconds: 60, bpm: 91))
        let local = LibraryCopy(journal: second, files: [])
        let b = try FolderSync.prepare(local: local, folder: folder, policy: .recent)
        let merged = b.result.journal
        precondition(merged.states[id]?.favorite == true && merged.states[id]?.audio.bpm == 91)
        precondition(merged.states[id]?.hand.fingers == ["one": 3, "two": 2])
        precondition(merged.playlists["常练"] == [id, other])
        precondition(merged.plan == [id, other] && merged.feedback?.count == 1)
        let digest = try FolderSync.digest(second)
        precondition(digest == b.localJournal)
        precondition(merged.records.count == 2 && merged.records.reduce(0) { $0 + $1.seconds } == 190)
        precondition(b.addedToDevice == originals.count && b.verified.first?.data == originals.first?.data)
        let c = try FolderSync.prepare(local: local, folder: folder, policy: .folder)
        precondition(c.result.journal.states[id]?.audio.bpm == 73)
        try FolderSync.publish(b)
        let dbURL = folder.appendingPathComponent("test.sqlite")
        let db = try Database(url: dbURL)
        try db.execute(
            "CREATE TRIGGER fail BEFORE INSERT ON documents WHEN NEW.id = 'journal' BEGIN SELECT RAISE(ABORT, 'test'); END"
        )
        do {
            try FolderSync.save(b, to: db)
            preconditionFailure("failed transaction committed")
        } catch {}
        let rolledBack = try db.imported()
        precondition(rolledBack.isEmpty)
        try db.execute("DROP TRIGGER fail")
        try FolderSync.save(b, to: db)
        let secondDB = try Database(url: dbURL, readonly: true)
        let fromDisk = try secondDB.imported()
        let fromJournal = try secondDB.read(Journal.self, query: "SELECT contents FROM documents WHERE id='journal'")
        precondition(fromDisk.count == originals.count && fromDisk.first?.data == originals.first?.data)
        precondition(fromJournal.first?.states[id]?.audio.bpm == 91 && fromJournal.first?.records.count == 2)
        do {
            try FolderSync.publish(c)
            preconditionFailure("stale write accepted")
        } catch {}
        let after = try Data(contentsOf: file)
        precondition(after == b.payload)
        let repeated = try FolderSync.prepare(local: b.result, folder: folder, policy: .recent)
        precondition(repeated.result.journal.records.count == 2 && repeated.newRecords == 0)
        precondition(repeated.addedToFolder == 0 && repeated.addedToDevice == 0)
        var conflicting = local
        conflicting.journal.feedback?[0].correct = 13
        do {
            _ = try FolderSync.prepare(local: conflicting, folder: folder, policy: .local)
            preconditionFailure("conflicting feedback accepted")
        } catch {}
        var broken = local
        broken.journal.plan = ["missing"]
        do {
            _ = try FolderSync.prepare(local: broken, folder: folder, policy: .local)
            preconditionFailure("unknown song accepted")
        } catch {}
        let kept = try Data(contentsOf: file)
        precondition(kept == after)
        let invalid = Data("invalid".utf8)
        try invalid.write(to: file, options: .atomic)
        do {
            _ = try FolderSync.prepare(local: local, folder: folder, policy: .local)
            preconditionFailure("invalid copy accepted")
        } catch {}
        let remaining = try Data(contentsOf: file)
        precondition(remaining == invalid)
        print(
            "FolderSync OK: read-only preview, two clients, original bytes, conflict policies, repeated merge, stale write, invalid data, SQLite rollback & reopen"
        )
    }
}
