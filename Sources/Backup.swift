import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryCopy: Codable {
    struct Original: Codable {
        var id: String
        var filename: String
        var data: Data
        var added: Date
    }
    var version = 1
    var journal: Journal
    var originals: [Original]
    init(journal: Journal, files: [StoredImport]) {
        self.journal = journal
        originals = files.map { Original(id: $0.score.id, filename: $0.filename, data: $0.data, added: $0.added) }
    }
    func verify() throws -> [StoredImport] {
        guard version == 1, Set(originals.map(\.id)).count == originals.count,
            (1...360).contains(journal.dailyGoal), (1...24).contains(journal.beats),
            [1, 2, 4, 8, 16].contains(journal.unit), journal.records.allSatisfy({ (0...86400).contains($0.seconds) })
        else { throw MateError("备份版本或内容异常") }
        try FolderSync.check(journal, originals: Set(originals.map(\.id)))
        let files = try originals.map { source -> StoredImport in
            guard !source.filename.contains("/"), !source.filename.contains("\\"), !source.filename.contains("\0"),
                (Date.distantPast...Date.distantFuture).contains(source.added)
            else { throw MateError("文件名或添加日期无效") }
            let score = try ScoreImporter.parse(source.data, filename: source.filename).checked()
            guard score.id == source.id else { throw MateError("原件校验失败 · " + source.filename) }
            return StoredImport(filename: source.filename, data: source.data, score: score, added: source.added)
        }
        let scores = try Database.bundled() + files.map(\.score)
        for (key, v) in journal.states {
            guard let s = scores.first(where: { $0.id == key }), s.tracks.indices.contains(v.track),
                s.tracks.indices.contains(v.melody), (0.1...3000).contains(v.audio.bpm),
                [0, 1, 2, 4].contains(v.audio.countIn), (1...100).contains(v.audio.every),
                (1...4).contains(v.audio.subdivision), (0...120).contains(v.audio.rest),
                (0...1).contains(v.progress), v.hand.fingers.values.allSatisfy({ (1...5).contains($0) }),
                v.marks.allSatisfy({ s.tracks.indices.contains($0.track) && $0.start >= 0 && $0.end > $0.start }),
                [v.tab, v.numbered].allSatisfy({
                    (0...4).contains($0.columns) && (0.5...2).contains($0.size) && (0...60).contains($0.spacing)
                })
            else { throw MateError("备份里的音轨或练习设置无效") }
            let full = s.order.reduce(0) { $0 + s.tracks[v.track].bars[$1].ticks }
            let short = s.practice.reduce(0) { $0 + s.tracks[v.track].bars[$1].ticks }
            func validLoop(_ a: Int?, _ b: Int?, _ total: Int) -> Bool {
                if let a, let b { return a >= 0 && a < b && b <= total }
                return a == nil && b == nil
            }
            let current = v.short ? short : full
            let alternate = v.short ? full : short
            guard current > 0, v.position <= current, v.otherPosition <= alternate,
                validLoop(v.audio.a, v.audio.b, current), validLoop(v.otherA, v.otherB, alternate),
                v.marks.allSatisfy({ $0.end <= ($0.short ? short : full) }),
                !v.tab.simple, v.numbered.simple
            else { throw MateError("备份中的练习区间超出曲谱范围") }
        }
        return files
    }
}
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .data] }
    var bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw MateError("无法读取文件") }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
extension Studio {
    func restore(_ copy: LibraryCopy, verified: [StoredImport]) throws {
        guard let db else { throw MateError("数据库未打开") }
        close()
        try db.transaction {
            try db.execute("DELETE FROM documents")
            for file in verified { try db.write(file, key: "file:" + file.score.id) }
            try db.write(copy.journal, key: "journal")
        }
        queue = []
        try reload()
    }
}

struct BackupPanel: View {
    @EnvironmentObject var studio: Studio
    @Local var presenting = false
    @Local var loading = false
    @Local var document: BackupDocument?
    @Local var name = "弦伴备份.json"
    @Local var json = true
    @Local var message = ""
    @Local var restoreData: LibraryCopy?
    @Local var verified = [StoredImport]()
    @Local var files = [StoredImport]()
    @Local var verifying = false
    var body: some View {
        VStack {
            SheetTitle("本地数据")
            Form {
                Section("备份与恢复") {
                    Text("含个人导入原件、歌单、收藏、练习设置和记录。内置曲目随应用提供。备份未加密，请妥善保存。")
                    Button("创建本地备份") {
                        do {
                            studio.persist()
                            let data = try JSONEncoder().encode(LibraryCopy(journal: studio.journal, files: files))
                            document = BackupDocument(data)
                            name = "弦伴备份.json"
                            json = true
                            presenting = true
                        } catch { message = error.localizedDescription }
                    }
                    Button("从备份恢复") { loading = true }.disabled(verifying)
                    if verifying { ProgressView("校验备份和所有原件…") }
                    if !message.isEmpty { Text(message) }
                }
                Section("导出导入原件 · \(files.count) 份") {
                    if files.isEmpty { Text("还没有导入的曲谱").foregroundStyle(.secondary) }
                    ForEach(files, id: \.score.id) { file in
                        Button(file.filename) {
                            document = BackupDocument(file.data)
                            name = file.filename
                            json = false
                            presenting = true
                        }
                    }
                    #if os(macOS)
                        if !files.isEmpty { Button("全部导出到新文件夹…") { exportAll() } }
                    #endif
                }
            }.formStyle(.grouped)
        }.modal()
            .onAppear {
                do { files = try studio.db?.imported() ?? [] } catch { message = error.localizedDescription }
            }
            .fileExporter(
                isPresented: $presenting, document: document,
                contentType: json ? .json : UTType(filenameExtension: (name as NSString).pathExtension) ?? .data,
                defaultFilename: name
            ) { result in
                switch result {
                case .success: message = "文件已保存"
                case .failure(let e): message = e.localizedDescription
                }
            }
            .fileImporter(isPresented: $loading, allowedContentTypes: [.json]) { result in
                verifying = true
                Task {
                    defer { verifying = false }
                    do {
                        let url = try result.get()
                        let (copy, files) = try await Task.detached {
                            let active = url.startAccessingSecurityScopedResource()
                            defer { if active { url.stopAccessingSecurityScopedResource() } }
                            let copy = try JSONDecoder().decode(LibraryCopy.self, from: Data(contentsOf: url))
                            return try (copy, copy.verify())
                        }.value
                        self.verified = files
                        restoreData = copy
                    } catch { message = "未恢复 · " + error.localizedDescription }
                }
            }
            .alert(
                "替换当前个人曲库和记录？",
                isPresented: Binding(get: { restoreData != nil }, set: { if !$0 { restoreData = nil } }),
                presenting: restoreData
            ) { copy in
                Button("取消", role: .cancel) {}
                Button("确认恢复", role: .destructive) {
                    do {
                        try studio.restore(copy, verified: verified)
                        files = verified
                        message = "恢复完成"
                    } catch { message = error.localizedDescription }
                }
            } message: { copy in
                Text(
                    "备份包含 \(copy.originals.count) 份导入原件、\(copy.journal.playlists.count) 个歌单、\(copy.journal.records.count) 条练习记录。未包含的本机数据将被移除，请先备份。"
                )
            }
    }
    #if os(macOS)
        private func exportAll() {
            let chooser = NSOpenPanel()
            chooser.canChooseDirectories = true
            chooser.canChooseFiles = false
            guard chooser.runModal() == .OK, let folder = chooser.url else { return }
            do {
                let sub = folder.appendingPathComponent("弦伴曲谱-" + String(UUID().uuidString.prefix(6)))
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
                for file in files {
                    let url = sub.appendingPathComponent(file.filename)
                    let dest =
                        FileManager.default.fileExists(atPath: url.path)
                        ? sub.appendingPathComponent(String(file.score.id.prefix(7)) + "-" + file.filename) : url
                    try file.data.write(to: dest, options: .withoutOverwriting)
                }
                message = "已导出 \(files.count) 份原件"
            } catch { message = error.localizedDescription }
        }
    #endif
}
