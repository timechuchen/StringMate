import Combine
import SwiftUI

struct RangeMark: Codable, Identifiable, Equatable {
    var id = UUID()
    var label: String
    var start, end: Int
    var short: Bool
    var track: Int
    var hand = false
}
struct SongState: Codable, Equatable {
    var title = "", artist = ""
    var favorite = false, simple = false, short = false
    var track = 0, melody = 0, position = 0, otherPosition = 0
    var automaticMelody: Bool?
    var audio = AudioConfig()
    var otherA: Int?, otherB: Int?
    var tab = PaperOptions(), numbered = PaperOptions(simple: true)
    var hand = HandOptions()
    var marks = [RangeMark]()
    var practiced: Date?
    var progress = 0.0
    var plays = 0
    var mastered = Set<String>()
    var paper: PaperOptions {
        get { simple ? numbered : tab }
        set { if simple { numbered = newValue } else { tab = newValue } }
    }

    mutating func selectTrack(_ index: Int, in score: Score) {
        // Older libraries saved identical indices by default. A distinct
        // melody was a deliberate selection, so keep it on the first open.
        let automatic = automaticMelody ?? (melody == track)
        automaticMelody = automatic
        track = index
        if automatic { melody = score.defaultMelody(for: index) }
    }
}
struct Record: Codable, Identifiable {
    var id = UUID()
    var song: String
    var day: Date
    var seconds: Double
    var bpm: Double
}
struct Journal: Codable {
    var feedback: [PitchResult]? = nil
    var states = [String: SongState]()
    var playlists = [String: Set<String>]()
    var records = [Record]()
    var metro = AudioConfig(bpm: 90)
    var beats = 4, unit = 4
    var dailyGoal = 20
    var plan = Set<String>()
    var theme = 0, sound = 0, countIn = 0
    var glass = 0.82, speed = 1.0, scale = 1.0
    var follow = true, keepAwake = true, mirror = false, wood = false
    func seconds(_ day: Date) -> Double {
        records.filter { Calendar.current.isDate($0.day, inSameDayAs: day) }.reduce(0) { $0 + $1.seconds }
    }
    var lastWeek: [Date] { (-6...0).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) } }
    var streak: Int {
        var day = Calendar.current.startOfDay(for: Date())
        var days = 0
        let set = Set(records.map { Calendar.current.startOfDay(for: $0.day) })
        if !set.contains(day) { day = Calendar.current.date(byAdding: .day, value: -1, to: day)! }
        while set.contains(day) {
            days += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        }
        return days
    }
}
struct SongInfo {
    let duration: Double
    let difficulty: String
    let style: String
    let search: String
    init(_ score: Score) {
        duration = score.duration
        let track = score.tracks[score.guitarIndex]
        let tabs = track.bars.flatMap(\.tab)
        let density = Double(tabs.count) / Double(max(1, track.bars.count))
        let peak = tabs.flatMap(\.notes).map(\.f).max() ?? 0
        difficulty = peak >= 10 || density > 12 || score.bpm > 110 ? "挑战" : peak > 4 || density > 7 ? "进阶" : "入门"
        style = tabs.contains(where: { !$0.brush.isEmpty }) ? "含扫弦" : (tabs.contains(where: \.arp) ? "含琶音" : "分解 / 单音")
        search = matchTokens(score.title + " " + score.artist + " " + score.authors)
    }
}
func matchTokens(_ string: String) -> String {
    let latin =
        string.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripCombiningMarks, reverse: false)
        ?? string
    let initials = latin.split(whereSeparator: \.isWhitespace).compactMap(\.first)
    return (string + " " + latin + " " + String(initials)).lowercased().replacingOccurrences(of: " ", with: "")
}
func clockText(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return String(format: "%d:%02d", s / 60, s % 60)
}
func elapsedText(_ seconds: Double) -> String {
    let s = Int(seconds)
    return s >= 3600 ? "\(s/3600) 小时 \(s%3600/60) 分" : s >= 60 ? "\(s/60) 分 \(s%60) 秒" : "\(s) 秒"
}
func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

enum ToolSheet: String, Identifiable {
    case files, metronome, tuner, history, backup
    var id: String { rawValue }
}
@MainActor final class Studio: ObservableObject {
    @Published var journal = Journal()
    @Published var songs: [Score] = []
    @Published var tab = 0
    @Published var timeline: Timeline?
    @Published var state = SongState()
    @Published var expanded = false
    @Published var listening = false
    @Published var reading = false
    @Published var timing = false
    @Published var timedSeconds = 0.0
    @Published var handRequest: Int?
    @Published var sheet: ToolSheet?
    @Published var issue: String?
    @Published var incoming = [URL]()
    let player = AudioPlayer()
    var db: Database?
    var queue = [Score]()
    var info = [String: SongInfo]()
    var imported = [String: Date]()
    private var checkpoint: TimeInterval?
    private var checkpointBPM = 0.0
    private var active = true
    private var counted = false
    private var sessionRecords = Set<UUID>()
    #if os(macOS)
        private var displayActivity: NSObjectProtocol?
    #endif
    private var watches = Set<AnyCancellable>()
    private var pending: Task<Void, Never>?

    init(location: URL? = nil) {
        do {
            let root =
                location
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("StringMate")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let db = try Database(url: root.appendingPathComponent("studio.sqlite"))
            self.db = db
            try reload()
        } catch { issue = error.localizedDescription }
        player.onTempo = { [weak self] bpm in self?.state.audio.bpm = bpm }
        player.onError = { [weak self] message in self?.issue = message }
        Publishers.CombineLatest3(player.$playing, player.$count, player.$resting)
            .map { $0 && $1 == 0 && !$2 }.removeDuplicates()
            .sink { [weak self] running in
                guard let self else { return }
                if self.timing && self.player.playing == false && running { self.stopTiming() }
                self.account(running: running)
            }
            .store(in: &watches)
        $state.map(\.audio).removeDuplicates().dropFirst().sink { [weak self] config in
            if self?.timeline != nil { self?.player.configure(config) }
        }.store(in: &watches)
        $journal.dropFirst().sink { [weak self] _ in self?.saveSoon() }.store(in: &watches)
        $state.dropFirst().sink { [weak self] _ in self?.saveSoon() }.store(in: &watches)
    }
    func reload() throws {
        var all = try Database.bundled()
        let files = try db?.imported() ?? []
        imported.removeAll()
        for var file in files {
            // Older GP caches contain only the sounding pitch. Rebuild from
            // the stored original once, keeping the old score if it fails.
            let ext = URL(fileURLWithPath: file.filename).pathExtension.lowercased()
            if ext.hasPrefix("gp"), file.score.tracks.first?.gpNumbered == nil,
                let updated = try? ScoreImporter.parse(file.data, filename: file.filename).checked(),
                updated.id == file.score.id
            {
                file.score = updated
                try? db?.write(file, key: "file:" + updated.id)
            }
            all.append(try file.score.checked())
            imported[file.score.id] = file.added
        }
        info = Dictionary(uniqueKeysWithValues: all.map { ($0.id, SongInfo($0)) })
        journal =
            try db?.read(Journal.self, query: "SELECT contents FROM documents WHERE id='journal'").first ?? Journal()
        songs = all
    }
    func add(_ file: StoredImport, track: Int) throws {
        guard let db else { throw MateError("本地数据库不可用") }
        let score = try file.score.checked()
        guard score.tracks.indices.contains(track) else { throw MateError("音轨不存在") }
        guard info[score.id] == nil else { throw MateError("曲库中已有这份曲谱") }
        var settings = initial(score, track: track)
        settings.numbered.lyrics = score.tracks[settings.melody].hasLyrics
        var next = journal
        next.states[score.id] = settings
        try db.transaction {
            try db.write(file, key: "file:" + score.id)
            try db.write(next, key: "journal")
        }
        imported[score.id] = file.added
        info[score.id] = SongInfo(score)
        journal = next
        songs.append(score)
    }
    func initial(_ s: Score, track: Int? = nil) -> SongState {
        var value = SongState()
        value.audio.bpm = s.bpm * journal.speed
        value.audio.timbre = journal.sound
        value.audio.countIn = journal.countIn
        value.audio.reference = s.audio != nil
        value.selectTrack(track ?? s.guitarIndex, in: s)
        value.tab.follow = journal.follow
        value.numbered.follow = journal.follow
        value.tab.size = journal.scale
        value.numbered.size = journal.scale
        value.hand.mirror = journal.mirror
        value.hand.rosewood = journal.wood
        return value
    }
    func removeImported(_ song: Score) throws {
        guard let db, imported[song.id] != nil else { throw MateError("仅能移除个人导入的副本") }
        if song.id == timeline?.score.id { close() } else { persist() }
        var next = journal
        next.records.removeAll { $0.song == song.id }
        next.feedback?.removeAll { $0.song == song.id }
        next.states[song.id] = nil
        next.plan.remove(song.id)
        for list in next.playlists.keys { next.playlists[list]?.remove(song.id) }
        try db.transaction {
            try db.removeImport(song.id)
            try db.write(next, key: "journal")
        }
        queue.removeAll { $0.id == song.id }
        imported[song.id] = nil
        info[song.id] = nil
        journal = next
        songs.removeAll { $0.id == song.id }
    }
    func value(_ s: Score) -> SongState {
        if let t = timeline, t.score.id == s.id && !listening {
            var v = state
            v.position = reading ? state.position : player.tick
            v.progress = Double(v.position) / Double(max(1, t.total))
            return v
        }
        return journal.states[s.id] ?? initial(s)
    }
    func title(_ s: Score) -> String {
        let name = value(s).title
        return name.isEmpty ? s.title : name
    }
    func artist(_ s: Score) -> String {
        let a = value(s).artist
        return a.isEmpty ? s.artist : a
    }
    func edit(_ s: Score, _ change: (inout SongState) -> Void) {
        var v = value(s)
        change(&v)
        journal.states[s.id] = v
        if timeline?.score.id == s.id {
            if listening {
                state.title = v.title
                state.artist = v.artist
                state.favorite = v.favorite
            } else {
                state = v
            }
        }
    }
    func favorite(_ s: Score) { edit(s) { $0.favorite.toggle() } }
    var recent: [Score] {
        songs.filter { journal.states[$0.id]?.practiced != nil }.sorted {
            (journal.states[$0.id]?.practiced ?? .distantPast) > (journal.states[$1.id]?.practiced ?? .distantPast)
        }
    }
    func open(_ score: Score, preview: Bool = false, read: Bool = false, mark: RangeMark? = nil) {
        if preview && listening && timeline?.score.id == score.id {
            toggle()
            return
        }
        if !preview && !listening && !read && timeline?.score.id == score.id && mark == nil {
            reading = false
            expanded = true
            return
        }
        close()
        counted = false
        sessionRecords.removeAll()
        listening = preview
        reading = read
        var target = value(score)
        if preview { target = initial(score) }
        target.selectTrack(mark?.track ?? target.track, in: score)
        if let mark {
            if target.short != mark.short {
                target.otherPosition = target.position
                target.otherA = target.audio.a
                target.otherB = target.audio.b
                target.audio.a = nil
                target.audio.b = nil
            }
            target.short = mark.short
            target.position = mark.start
            if mark.hand {
                handRequest = mark.start
            } else {
                target.audio.a = mark.start
                target.audio.b = mark.end
            }
        }
        state = target
        rebuild(score)
        if preview { player.play() } else { expanded = true }
    }
    func rebuild(_ score: Score) {
        let t = Timeline(score: score, short: state.short, track: state.track, melody: state.melody)
        timeline = t
        player.load(t)
        player.configure(state.audio)
        player.seek(min(t.total, max(0, state.position)))
    }
    func changeVersion() {
        guard let t = timeline else { return }
        player.pause()
        var s = state
        s.short.toggle()
        (s.position, s.otherPosition) = (s.otherPosition, player.tick)
        (s.audio.a, s.otherA) = (s.otherA, s.audio.a)
        (s.audio.b, s.otherB) = (s.otherB, s.audio.b)
        state = s
        rebuild(t.score)
    }
    func selectTrack(_ id: Int) {
        guard let t = timeline, t.score.tracks.indices.contains(id) else { return }
        player.pause()
        state.position = player.tick
        state.selectTrack(id, in: t.score)
        rebuild(t.score)
    }
    func selectMelody(_ id: Int?) {
        guard let t = timeline else { return }
        let melody = id ?? t.score.defaultMelody(for: t.track)
        guard t.score.tracks.indices.contains(melody) else { return }
        state.automaticMelody = id == nil
        state.melody = melody
        if melody != t.melody {
            let route = Timeline(score: t.score, short: t.short, track: t.track, melody: melody)
            timeline = route
            player.updateMelody(route)
        }
    }
    func toggle() {
        stopTiming()
        if player.playing {
            player.pause()
            persist()
        } else {
            reading = false
            player.play()
        }
    }
    func startTiming() {
        guard !listening, timeline != nil, !timing else { return }
        player.pause()
        reading = false
        timedSeconds = 0
        timing = true
        account(running: true)
    }
    func stopTiming() {
        guard timing else { return }
        account(running: false)
        timing = false
        persist()
    }
    func close() {
        stopTiming()
        player.pause()
        persist()
        expanded = false
        timeline = nil
        listening = false
        reading = false
        handRequest = nil
    }
    func saveSoon() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { self?.persist() }
        }
    }
    func persist() {
        if let t = timeline, !listening {
            let v = value(t.score)
            if journal.states[t.score.id] != v { journal.states[t.score.id] = v }
        }
        pending?.cancel()
        pending = nil
        do { try db?.write(journal, key: "journal") } catch { issue = error.localizedDescription }
    }
    func keepDisplay(_ enabled: Bool) {
        #if os(macOS)
            if enabled && displayActivity == nil {
                displayActivity = ProcessInfo.processInfo.beginActivity(
                    options: .idleDisplaySleepDisabled, reason: "弦伴跟练看谱")
            } else if !enabled, let token = displayActivity {
                ProcessInfo.processInfo.endActivity(token)
                displayActivity = nil
            }
        #else
            UIApplication.shared.isIdleTimerDisabled = enabled
        #endif
    }
    func lifecycle(_ visible: Bool) {
        if !visible { stopTiming() }
        active = visible
        pulse()
        if !visible { persist() }
    }
    func pulse() {
        account(running: timing || (player.playing && player.count == 0 && !player.resting))
        if pending != nil {
            persist()
        } else if let t = timeline, !listening, !reading, journal.states[t.score.id]?.position != player.tick {
            persist()
        }
    }
    func account(running: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        defer {
            checkpoint = active && running && !listening && !reading ? now : nil
            checkpointBPM = timing ? 0 : state.audio.bpm
        }
        guard let start = checkpoint, !listening, !reading else { return }
        let seconds = min(5, now - start)
        guard seconds > 0.01 else { return }
        if timing { timedSeconds += seconds }
        record(seconds: seconds, bpm: checkpointBPM)
    }
    func record(seconds: Double, bpm: Double) {
        guard let t = timeline, !listening, seconds > 0 else { return }
        if !counted {
            state.plays += 1
            counted = true
        }
        let now = Date()
        state.practiced = now
        var start = now.addingTimeInterval(-seconds)
        while start < now {
            let day = Calendar.current.startOfDay(for: start)
            let midnight = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? now
            let stop = min(midnight, now)
            guard stop > start else { return }
            let duration = stop.timeIntervalSince(start)
            if let i = journal.records.lastIndex(where: {
                sessionRecords.contains($0.id) && $0.song == t.score.id && $0.day == day && $0.bpm == bpm
            }) {
                journal.records[i].seconds += duration
            } else {
                let record = Record(song: t.score.id, day: day, seconds: duration, bpm: bpm)
                sessionRecords.insert(record.id)
                journal.records.append(record)
            }
            start = stop
        }
    }
}
