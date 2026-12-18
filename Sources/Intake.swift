import SwiftUI
import UniformTypeIdentifiers

struct IntakeEntry: Identifiable {
    let id = UUID()
    var name: String
    var file: StoredImport?
    var failure: String?
    var track = 0
    var saved = false
    var summary: String {
        if saved { return "已入库" }
        if failure != nil { return "无法导入" }
        return file?.score.warnings.isEmpty == true ? "可正常使用" : "可继续导入"
    }
}
enum Intake {
    static var types: [UTType] { ScoreImporter.extensions.compactMap { UTType(filenameExtension: $0) } }
    static func parse(_ url: URL) async -> IntakeEntry {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        do {
            guard url.isFileURL, ScoreImporter.extensions.contains(url.pathExtension.lowercased()) else {
                throw MateError("仅支持 Guitar Pro 或 MusicXML 的八种曲谱扩展名。")
            }
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let bytes = values.fileSize, bytes <= ScoreImporter.maximumFileSize
            else {
                throw MateError("请选择不超过 32 MB 的曲谱文件。")
            }
            let data = try Data(contentsOf: url)
            let score = try ScoreImporter.parse(data, filename: name).checked()
            return IntakeEntry(
                name: name, file: StoredImport(filename: name, data: data, score: score, added: Date()),
                track: score.guitarIndex)
        } catch { return IntakeEntry(name: name, failure: error.localizedDescription) }
    }
}

struct ImportPanel: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Local private var picker = false
    @Local private var items = [IntakeEntry]()
    @Local private var busy = false
    @Local private var problem = ""
    @Local private var work: Task<Void, Never>?
    @Local private var preview: UUID?
    var body: some View {
        VStack(spacing: 12) {
            SheetTitle("导入曲谱")
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if items.isEmpty {
                        Image(systemName: "music.note.list").font(.system(size: 42)).foregroundStyle(Color.sky)
                            .frame(maxWidth: .infinity).padding(.vertical, 22)
                        format("Guitar Pro", Array(ScoreImporter.extensions.prefix(5)))
                        format("MusicXML", Array(ScoreImporter.extensions.suffix(3)))
                        Text("推荐选择带六线谱的 Guitar Pro 文件，无需另附音频")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button {
                        picker = true
                    } label: {
                        Label("选择曲谱文件", systemImage: "folder.badge.plus").font(.headline).frame(
                            maxWidth: .infinity, minHeight: 34)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
                    Text("可多选或拖入 · 仅在本机读取 · 确认后才会入库").font(.caption).foregroundStyle(.secondary)
                    if busy { ProgressView("正在解析与校验…") }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                    ForEach($items) { $item in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(item.name).font(.headline)
                            HStack {
                                Text(item.summary).foregroundStyle(item.failure == nil ? Color.sky : .orange)
                                Spacer()
                                if let file = item.file {
                                    if item.saved {
                                        Button("开始跟练") { open(file.score) }
                                    } else {
                                        Button(preview == item.id ? "收起" : "预览与选轨") {
                                            preview = preview == item.id ? nil : item.id
                                        }
                                    }
                                }
                            }
                            if let reason = item.failure { Text(reason).foregroundStyle(.secondary) }
                            if let file = item.file, !item.saved {
                                if preview == item.id {
                                    ImportPreview(score: file.score, track: $item.track).id(item.id)
                                } else {
                                    Text(
                                        "\(file.score.title) · \(file.score.tracks.count) 轨 · \(file.score.warnings.count) 条提示"
                                    ).font(.caption)
                                }
                                if preview == item.id {
                                    Button(file.score.warnings.isEmpty ? "确认入库" : "已了解提示，继续导入") { save(item.id) }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }.padding(15).pane(13)
                    }
                }.padding(.horizontal, 22).padding(.bottom)
            }
            if !items.isEmpty {
                HStack {
                    Text("已保存 \(items.filter(\.saved).count) · 失败 \(items.filter{$0.failure != nil}.count)")
                    Spacer()
                    Button("保存全部无警告项") {
                        for entry in items where entry.file?.score.warnings.isEmpty == true && !entry.saved {
                            save(entry.id)
                        }
                    }.disabled(!items.contains { !$0.saved && $0.file?.score.warnings.isEmpty == true })
                }.padding()
            }
        }.modal(650, 680)
            .onAppear {
                studio.player.pause()
                start()
            }
            .onDisappear { work?.cancel() }
            .onChange(of: studio.incoming) { _, _ in start() }
            .dropDestination(for: URL.self) { urls, _ in
                studio.incoming += urls
                return true
            }
            .fileImporter(isPresented: $picker, allowedContentTypes: Intake.types, allowsMultipleSelection: true) {
                result in
                switch result {
                case .success(let urls): studio.incoming += urls
                case .failure(let e): problem = e.localizedDescription
                }
            }
    }
    func format(_ name: String, _ types: [String]) -> some View {
        HStack {
            Text(name).font(.headline)
            Spacer()
            Text(types.map { "." + $0 }.joined(separator: "  ")).font(.system(.caption, design: .monospaced))
        }.padding(16).pane(14)
    }
    func start() {
        guard !busy, !studio.incoming.isEmpty else { return }
        busy = true
        let urls = studio.incoming
        studio.incoming = []
        work = Task {
            for url in urls {
                var item = await Intake.parse(url)
                if Task.isCancelled { return }
                if let score = item.file?.score {
                    if studio.info[score.id] != nil || items.contains(where: { $0.file?.score.id == score.id }) {
                        item.failure = "已有内容完全相同的曲谱，已跳过重复文件。"
                        item.file = nil
                    } else if preview == nil {
                        preview = item.id
                    }
                }
                items.append(item)
            }
            busy = false
            start()
        }
    }
    func save(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), let file = items[i].file else { return }
        do {
            try studio.add(file, track: items[i].track)
            items[i].saved = true
        } catch { problem = error.localizedDescription }
    }
    func open(_ score: Score) {
        dismiss()
        studio.open(score)
    }
}
struct ImportPreview: View {
    let score: Score
    @Binding var track: Int
    @StateObject private var sound = AudioPlayer()
    @Local private var paper = PaperOptions()
    @Local private var line: Timeline?
    @Local private var lyricSummary = ""
    @Local private var problem = ""
    var body: some View {
        let tr = score.tracks[track]
        VStack(alignment: .leading, spacing: 10) {
            Text(score.title + " · " + score.artist).font(.title3.bold())
            Text("\(score.key) 调  ·  \(tr.bars[0].meter)  ·  \(decimal(score.bpm)) BPM  ·  变调夹 \(tr.capo) 品")
            Text("调弦  " + tr.tuning.map(noteLabel).joined(separator: "  ") + "  ·  " + tr.source).font(.caption)
            Picker("跟练音轨", selection: $track) {
                ForEach(score.tracks.indices, id: \.self) { i in
                    let t = score.tracks[i]
                    Text("\(i+1) · \(t.name) \(t.guitar ? "吉他":"") \(t.muted ? "原谱静音":"")").tag(i)
                }
            }
            if let line {
                Text(lyricSummary).font(.caption).foregroundStyle(.secondary)
                ScorePaper(
                    timeline: line, tick: sound.tick, options: $paper, a: nil, b: nil, onSeek: sound.seek,
                    onHand: sound.seek
                )
                .frame(height: 232).clipShape(.rect(cornerRadius: 9))
                Button(sound.playing ? "暂停试听" : "试听这一轨") { if sound.playing { sound.pause() } else { sound.play() } }
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            ForEach(Array(score.warnings.enumerated()), id: \.offset) { _, warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .onChange(of: track, initial: true) { _, n in
            let route = Timeline(score: score, track: n)
            line = route
            if let bar = route.firstLyricBar {
                lyricSummary = "简谱和歌词来自第 \(route.melody+1) 轨，歌词从第 \(bar) 小节开始。"
            } else if score.tracks.contains(where: \.hasLyrics) {
                lyricSummary = "可在入库后打开「音轨与混音」，选择含歌词的简谱轨。"
            } else {
                lyricSummary = "这份曲谱未检测到歌词。"
            }
            sound.load(route)
            var mix = AudioConfig()
            mix.reference = false
            mix.bpm = score.bpm
            mix.solo = n
            mix.levels[n] = 1
            sound.configure(mix)
            sound.onError = { problem = $0 }
        }.onDisappear { sound.pause() }
    }
    func noteLabel(_ n: Int) -> String {
        ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][(n % 12 + 12) % 12] + String(n / 12 - 1)
    }
}
