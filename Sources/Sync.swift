import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// One user-initiated exchange. No persistent permission, network client or
/// cloud container. A provider such as iCloud Drive handles file propagation.
enum FolderSync {
    static let filename = "StringMate-Library-v1.json"
    static let limit = 128 * 1024 * 1024

    enum Policy: String, CaseIterable {
        case recent = "最近练习", local = "本机", folder = "文件夹"
    }

    struct Preview {
        let folder: URL
        let original: Data?
        let localJournal: Data
        let localFiles: Set<String>
        let result: LibraryCopy
        let verified: [StoredImport]
        let addedToDevice: Int
        let addedToFolder: Int
        let newRecords: Int
        let differences: Int
        let payload: Data
    }
    private struct Envelope: Codable {
        var schema = "StringMate.FolderSync.1"
        var copy: LibraryCopy
    }
    static func digest(_ value: Journal) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: try encoder.encode(value)))
    }

    private static func validAudio(_ audio: AudioConfig) -> Bool {
        let position = 0...1_000_000_000_000
        return (0.1...3000).contains(audio.bpm)
            && [0, 1, 2, 4].contains(audio.countIn) && (1...100).contains(audio.every)
            && (0...999).contains(audio.repeats) && (0...120).contains(audio.rest)
            && (0...3000).contains(audio.step) && (1...3000).contains(audio.target)
            && (0...1).contains(audio.volume) && (0...1).contains(audio.clickVolume)
            && (1...4).contains(audio.subdivision) && (0...2).contains(audio.clickTone)
            && (0...2).contains(audio.timbre) && (0...5).contains(audio.mix)
            && (0...255).contains(audio.solo ?? 0)
            && position.contains(audio.a ?? 0) && position.contains(audio.b ?? 0)
            && audio.levels.allSatisfy { (0...255).contains($0.key) && (0...1).contains($0.value) }
    }
    private static func validState(_ state: SongState) -> Bool {
        let position = 0...1_000_000_000_000
        let hand = state.hand
        return validAudio(state.audio) && (0...10_000_000).contains(state.plays)
            && (0...32).contains(hand.first) && (1...36).contains(hand.frets)
            && (-1...64).contains(hand.forecast) && (0...1).contains(hand.opacity ?? 1)
            && [hand.currentRGB, hand.nextRGB].compactMap { $0 }.allSatisfy {
                $0.count == 3 && $0.allSatisfy { (-4...4).contains($0) }
            }
            && position.contains(state.position) && position.contains(state.otherPosition)
            && position.contains(state.otherA ?? 0) && position.contains(state.otherB ?? 0)
            && state.marks.allSatisfy { position.contains($0.end) }
            && Set(state.marks.map(\.id)).count == state.marks.count
    }
    private static func validFeedback(_ f: PitchResult) -> Bool {
        let counts = 0...10_000_000
        return [f.correct, f.extra, f.missed, f.skipped, f.targets ?? 0, f.longestRun ?? 0].allSatisfy(counts.contains)
            && (0...10_000_000_000).contains(f.pitchErrorSum ?? 0)
            && (0...3000).contains(f.bpm) && (0...100000).contains(f.stableBPM ?? 0)
            && (0...31_536_000).contains(f.seconds)
            && f.errors.allSatisfy { counts.contains($0.key) && counts.contains($0.value) }
            && f.deviations.allSatisfy { (-1_000_000...1_000_000).contains($0) }
    }

    static func check(_ j: Journal, originals: Set<String>) throws {
        let builtins = try Database.bundled()
        let ids = Set(builtins.map(\.id)).union(originals)
        let dates = Date.distantPast...Date.distantFuture
        guard ids.count == originals.count + builtins.count,
            Set(j.states.keys).isSubset(of: ids),
            j.plan.isSubset(of: ids), j.playlists.values.allSatisfy({ $0.isSubset(of: ids) }),
            j.records.allSatisfy({ ids.contains($0.song) && dates.contains($0.day) && (0...3000).contains($0.bpm) }),
            Set(j.records.map(\.id)).count == j.records.count,
            (0...2).contains(j.theme), (0...2).contains(j.sound), (0...1).contains(j.glass),
            (0.1...4).contains(j.speed), (0.5...2).contains(j.scale),
            validAudio(j.metro), [0, 1, 2, 4].contains(j.countIn),
            j.states.values.allSatisfy({ dates.contains($0.practiced ?? .distantPast) && validState($0) })
        else { throw MateError("曲目引用、歌单、记录或偏好异常") }
        let results = j.feedback ?? []
        guard Set(results.map(\.id)).count == results.count,
            results.allSatisfy({ ids.contains($0.song) && dates.contains($0.date) && validFeedback($0) })
        else { throw MateError("练习反馈异常") }
    }

    static func merge(_ local: LibraryCopy, _ remote: LibraryCopy, policy: Policy) throws -> LibraryCopy {
        let mine = local.journal
        let other = remote.journal
        var out = local
        let known = Set(local.originals.map(\.id))
        out.originals.append(contentsOf: remote.originals.filter { !known.contains($0.id) })
        for (key, right) in other.states {
            guard let left = mine.states[key] else {
                out.journal.states[key] = right
                continue
            }
            let useRemote =
                policy == .folder
                || (policy == .recent && (right.practiced ?? .distantPast) > (left.practiced ?? .distantPast))
            var chosen = useRemote ? right : left
            let fallback = useRemote ? left : right
            if chosen.title.isEmpty { chosen.title = fallback.title }
            if chosen.artist.isEmpty { chosen.artist = fallback.artist }
            chosen.favorite = left.favorite || right.favorite
            chosen.plays = max(left.plays, right.plays)
            chosen.mastered.formUnion(fallback.mastered)
            chosen.hand.fingers.merge(fallback.hand.fingers) { winner, _ in winner }
            let marks = Set(chosen.marks.map(\.id))
            chosen.marks.append(contentsOf: fallback.marks.filter { !marks.contains($0.id) })
            out.journal.states[key] = chosen
        }
        for (label, songs) in other.playlists { out.journal.playlists[label, default: []].formUnion(songs) }
        out.journal.plan.formUnion(other.plan)
        var index = [UUID: Int]()
        for (i, r) in mine.records.enumerated() { index[r.id] = i }
        for r in other.records {
            if let i = index[r.id] {
                let current = out.journal.records[i]
                guard r.song == current.song, r.day == current.day, r.bpm == current.bpm else {
                    throw MateError("同一记录的曲目、日期或速度不一致，未同步")
                }
                out.journal.records[i].seconds = max(current.seconds, r.seconds)
            } else {
                index[r.id] = out.journal.records.count
                out.journal.records.append(r)
            }
        }
        out.journal.records.sort { $0.day < $1.day }
        var results = mine.feedback ?? []
        let existing = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { left, _ in left })
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for result in other.feedback ?? [] {
            if let previous = existing[result.id] {
                guard try encoder.encode(previous) == encoder.encode(result) else {
                    throw MateError("同一练习反馈的内容不一致，未同步")
                }
            } else {
                results.append(result)
            }
        }
        if !results.isEmpty { out.journal.feedback = results.sorted { $0.date < $1.date } }
        return out
    }

    /// The URL must be an actual user-selected directory. Never follow a
    /// symbolic link inside it or resolve a provider conflict on the user's behalf.
    private static func read(_ directory: URL) throws -> Data? {
        let fm = FileManager.default
        let url = directory.appendingPathComponent(filename)
        let names = try fm.contentsOfDirectory(atPath: directory.path)
        if names.contains("." + filename + ".icloud") {
            try? fm.startDownloadingUbiquitousItem(at: url)
            throw MateError("iCloud 正在下载同步文件。请下载完成后重新选择。")
        }
        if !names.contains(filename) {
            if names.contains(where: { $0.caseInsensitiveCompare(filename) == .orderedSame }) {
                throw MateError("文件夹中有大小写不同的同名文件，请先确认原文件")
            }
            return nil
        }
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular,
            let size = attrs[.size] as? NSNumber, size.intValue > 0 && size.intValue <= limit
        else {
            throw MateError("文件夹中的同步文件无效或超过 128 MB")
        }
        if fm.isUbiquitousItem(at: url) {
            let status = try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                .ubiquitousItemDownloadingStatus
            if status != .current {
                try fm.startDownloadingUbiquitousItem(at: url)
                throw MateError("iCloud 文件尚未更新到本机，请稍后重试")
            }
        }
        guard NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty != false else {
            throw MateError("同步文件存在多个冲突版本，已停止。请先在文件服务中保留并处理各版本。")
        }
        return try Data(contentsOf: url)
    }

    private static func coordinate(_ folder: URL, writing: Bool, _ work: @escaping (URL) throws -> Data?) throws
        -> Data?
    {
        guard folder.isFileURL else { throw MateError("请选择文件夹") }
        let active = folder.startAccessingSecurityScopedResource()
        defer { if active { folder.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var problem: NSError?
        var result: Result<Data?, Error>?
        let handler: (URL) -> Void = { url in result = Result { try work(url) } }
        if writing {
            coordinator.coordinate(writingItemAt: folder, options: [], error: &problem, byAccessor: handler)
        } else {
            coordinator.coordinate(
                readingItemAt: folder, options: .withoutChanges, error: &problem, byAccessor: handler)
        }
        if let problem { throw problem }
        guard let result else { throw MateError("文件夹暂不可用，请稍后再试") }
        return try result.get()
    }

    static func prepare(local: LibraryCopy, folder: URL, policy: Policy) throws -> Preview {
        let raw = try coordinate(folder, writing: false, read)
        let sourceIDs = Set(local.originals.map(\.id))
        try check(local.journal, originals: sourceIDs)
        var verified = try local.verify()
        var merged = local
        var addedToFolder = sourceIDs.count
        var differences = 0
        if let raw {
            let envelope = try JSONDecoder().decode(Envelope.self, from: raw)
            guard envelope.schema == "StringMate.FolderSync.1" else { throw MateError("同步文件版本不兼容") }
            let remote = envelope.copy
            let remoteIDs = Set(remote.originals.map(\.id))
            try check(remote.journal, originals: remoteIDs)
            // Verify even duplicate copies before resolving a disagreement.
            let received = try remote.verify()
            merged = try merge(local, remote, policy: policy)
            verified.append(contentsOf: received.filter { !sourceIDs.contains($0.score.id) })
            try check(merged.journal, originals: sourceIDs.union(remoteIDs))
            addedToFolder = sourceIDs.subtracting(remoteIDs).count
            for (key, state) in remote.journal.states {
                if let existing = local.journal.states[key], state != existing { differences += 1 }
            }
        }
        let data = try JSONEncoder().encode(Envelope(copy: merged))
        guard data.count <= limit else { throw MateError("同步内容超过 128 MB，未写入") }
        return Preview(
            folder: folder, original: raw.map { Data(SHA256.hash(data: $0)) },
            localJournal: try digest(local.journal), localFiles: sourceIDs, result: merged, verified: verified,
            addedToDevice: verified.count - sourceIDs.count, addedToFolder: addedToFolder,
            newRecords: merged.journal.records.count - local.journal.records.count,
            differences: differences, payload: data)
    }

    static func publish(_ plan: Preview) throws {
        _ = try coordinate(plan.folder, writing: true) { dir in
            let before = try read(dir)
            guard before.map({ Data(SHA256.hash(data: $0)) }) == plan.original else {
                throw MateError("文件夹在预览后发生了变化，请重新选择并核对")
            }
            let target = dir.appendingPathComponent(filename)
            try plan.payload.write(to: target, options: .atomic)
            return nil
        }
    }

    static func save(_ plan: Preview, to db: Database) throws {
        try db.transaction {
            for file in plan.verified where !plan.localFiles.contains(file.score.id) {
                try db.write(file, key: "file:" + file.score.id)
            }
            try db.write(plan.result.journal, key: "journal")
        }
    }
}

struct SyncPanel: View {
    @EnvironmentObject private var studio: Studio
    @Local private var choosing = false
    @Local private var working = false
    @Local private var message = ""
    @Local private var policy: FolderSync.Policy = .recent
    @Local private var preview: FolderSync.Preview?

    var body: some View {
        VStack {
            SheetTitle("文件夹同步")
            Form {
                Section("手动同步") {
                    Text("在两台设备上选择同一个 iCloud Drive 或其他已同步文件夹。每次同步都需要确认，另一台设备需等文件传输完成后再同步。")
                    Text("同步文件包含导入曲谱原件和个人练习数据，未加密。请使用自己的私密文件夹。").foregroundStyle(.secondary)
                }
                Section("合并规则") {
                    Picker("同一曲目的设置有差异时", selection: $policy) {
                        ForEach(FolderSync.Policy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.disabled(preview != nil || working)
                    Text("曲名、速度、进度和用指偏好采用所选一侧。按最近练习时，时间相同优先本机。全局设置保留本机值。")
                    Text("两边的曲谱、收藏、计划、同名歌单和区间取并集，单边删除不会传递。记录按编号去重，同一记录时长和单曲练习次数取较大值。").foregroundStyle(.secondary)
                }
                Section {
                    if let p = preview {
                        LabeledContent("文件夹", value: p.folder.lastPathComponent)
                        LabeledContent("本机新增", value: "\(p.addedToDevice) 份曲谱 · \(p.newRecords) 条练习记录")
                        LabeledContent("文件夹新增", value: "\(p.addedToFolder) 份曲谱")
                        LabeledContent("设置有差异", value: "\(p.differences) 首 · \(policy.rawValue)优先")
                        Text(p.original == nil ? "将新建 \(FolderSync.filename)" : "将更新 \(FolderSync.filename) 并应用合并结果到本机")
                        Button("确认同步") { commit(p) }.buttonStyle(.borderedProminent).disabled(working)
                        Button("取消本次同步", role: .cancel) {
                            preview = nil
                            message = ""
                        }.disabled(working)
                    } else {
                        Button("选择文件夹并预览…") { choosing = true }.disabled(working)
                    }
                    if working { ProgressView("正在核对曲谱和练习数据…") }
                    if !message.isEmpty { Text(message) }
                }
            }.formStyle(.grouped)
        }
        .modal(540, 650)
        .interactiveDismissDisabled(working)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do { try prepare(result.get()) } catch { message = error.localizedDescription }
        }
    }

    private func prepare(_ folder: URL) throws {
        guard let db = studio.db else { throw MateError("本机曲库未打开") }
        if studio.timeline != nil { studio.close() }
        let local = LibraryCopy(journal: studio.journal, files: try db.imported())
        let selected = policy
        working = true
        message = ""
        Task {
            defer { working = false }
            do {
                preview = try await Task.detached {
                    try FolderSync.prepare(local: local, folder: folder, policy: selected)
                }.value
            } catch { message = "未同步。" + error.localizedDescription }
        }
    }

    private func unchanged(_ plan: FolderSync.Preview) throws -> Database {
        guard let db = studio.db, studio.timeline == nil,
            try FolderSync.digest(studio.journal) == plan.localJournal,
            Set(studio.imported.keys) == plan.localFiles
        else { throw MateError("本机数据有变化，请重新预览") }
        return db
    }
    private func commit(_ plan: FolderSync.Preview) {
        working = true
        Task {
            defer {
                working = false
                preview = nil
            }
            var sent = false
            do {
                _ = try unchanged(plan)
                try await Task.detached { try FolderSync.publish(plan) }.value
                sent = true
                let db = try unchanged(plan)
                try FolderSync.save(plan, to: db)
                studio.queue = []
                try studio.reload()
                message = "本机与所选文件夹已合并。请等待文件服务完成传输。"
            } catch {
                message = (sent ? "文件夹已写入，本机未完成。请重新同步。" : "未同步。") + error.localizedDescription
            }
        }
    }
}
