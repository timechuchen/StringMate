import Foundation

/// A small, bounded MusicXML reader. The SAX delegate discards each measure
/// immediately after translation. Only the score header and current measure
/// are kept as XML; lyrics and instructions are always plain text.
private final class Element {
    let name: String
    let attributes: [String: String]
    var children = [Element]()
    var raw = ""
    init(_ name: String, _ attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
    var text: String { raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    subscript(_ child: String) -> Element? { children.first { $0.name == child } }
    func all(_ name: String) -> [Element] { children.filter { $0.name == name } }
    var integer: Int? {
        guard let i = Int(text), (-10_000_000...10_000_000).contains(i) else { return nil }
        return i
    }
    var number: Double? {
        guard let d = Double(text), d.isFinite, abs(d) <= 10_000_000 else { return nil }
        return d
    }
}

final class ImportMusicXML: NSObject, XMLParserDelegate {
    private var stack = [Element]()
    private var root: Element?
    private var failure: Error?
    private var count = 0
    private var parts = [String: XMLPart]()
    private var ordered = [String]()
    private var sourceBars = [Int: XMLMeasure]()
    private var warnings = [String]()
    private var diagrams = [String: [Int]]()

    static func read(_ data: Data, compressed: Bool) throws -> Score {
        let body: Data
        if compressed {
            let zip = try ImportArchive(data)
            let manifest = try ImportMusicXML().parse(zip.read("META-INF/container.xml"), manifest: true)
            guard let path = manifest["rootfiles"]?["rootfile"]?.attributes["full-path"] else {
                throw ImportFailure("MXL 缺少主谱路径")
            }
            body = try zip.read(path)
        } else {
            body = data
        }
        let reader = ImportMusicXML()
        let document = try reader.parse(body, manifest: false)
        return try reader.finish(document)
    }

    private func parse(_ raw: Data, manifest: Bool) throws -> Element {
        var data = raw
        // Allow the normal MusicXML public DTD declaration, but neither XML
        // entity definitions nor external fetches. Normalize UTF-16 first.
        if raw.starts(with: [0xff, 0xfe]) || raw.starts(with: [0xfe, 0xff]) {
            guard let text = String(data: raw, encoding: .utf16) else { throw ImportFailure("XML 文本编码无效") }
            data = Data(text.replacingOccurrences(of: "UTF-16", with: "UTF-8", options: .caseInsensitive).utf8)
        }
        guard data.firstIndex(of: 0) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil else {
            throw ImportFailure("XML 含有不支持的实体或非文本内容")
        }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        let ok = parser.parse()
        if let failure { throw failure }
        guard ok, let root, stack.isEmpty, parser.parserError == nil else {
            throw ImportFailure("XML 第 \(parser.lineNumber) 行附近结构不完整")
        }
        if manifest {
            guard root.name == "container" else { throw ImportFailure("MXL 目录格式无效") }
        } else {
            guard ["score-partwise", "score-timewise"].contains(root.name) else {
                throw ImportFailure("未检测到 MusicXML 主谱，普通 XML 不能导入")
            }
            if let version = root.attributes["version"], !["1.0", "1.1", "2.0", "3.0", "3.1", "4.0"].contains(version) {
                throw ImportFailure("暂不支持 MusicXML \(version.prefix(20))")
            }
        }
        return root
    }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        count += 1
        guard stack.count < 96, count <= 1_000_000, !Task.isCancelled else {
            failure = ImportFailure("已取消读取或 XML 层级、元素数量超出限制")
            parser.abortParsing()
            return
        }
        let node = Element(name, attributes)
        if stack.isEmpty { root = node }
        if !(name == "measure" && (stack.last?.name == "part" || stack.last?.name == "score-timewise")) {
            stack.last?.children.append(node)
        }
        stack.append(node)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.raw += string }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        stack.last?.raw += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let node = stack.popLast(), failure == nil else { return }
        do {
            if node.name == "score-part", stack.last?.name == "part-list" {
                guard let id = node.attributes["id"], !id.isEmpty, parts[id] == nil, ordered.count < 128 else {
                    throw ImportFailure("谱部编号缺失、重复或音轨过多")
                }
                parts[id] = XMLPart(node)
                ordered.append(id)
            }
            guard name == "measure" else { return }
            if let parent = stack.last, parent.name == "part", stack.count == 2 {
                try accept(
                    node, partID: parent.attributes["id"], number: node.attributes["number"],
                    implicit: node.attributes["implicit"])
            } else if stack.count == 1 && root?.name == "score-timewise" {
                for p in node.all("part") {
                    try accept(
                        p, partID: p.attributes["id"], number: node.attributes["number"],
                        implicit: node.attributes["implicit"])
                }
            }
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    private func accept(_ node: Element, partID: String?, number: String?, implicit: String?) throws {
        guard let id = partID, let part = parts[id], part.track.bars.count < 8192 else {
            throw ImportFailure("MusicXML 缺失谱部声明或小节数超过限制")
        }
        let i = part.track.bars.count
        var master = sourceBars[i] ?? XMLMeasure()
        master.implicit = master.implicit || implicit == "yes"
        let n = Int(number ?? "") ?? i + 1
        guard (0...1_000_000).contains(n) else { throw ImportFailure("小节编号无效") }
        let bar = try part.measure(node, n: n, master: &master, diagrams: &diagrams)
        part.track.bars.append(bar)
        sourceBars[i] = master
    }

    private func finish(_ root: Element) throws -> Score {
        var tracks = ordered.compactMap { parts[$0]?.track }
        let n = sourceBars.count
        guard n > 0 && !tracks.isEmpty, n * tracks.count <= 65536, tracks.allSatisfy({ $0.bars.count == n }) else {
            throw ImportFailure("谱部为空或各轨小节数量不一致")
        }
        let title = root["work"]?["work-title"]?.text ?? root["movement-title"]?.text ?? ""
        let creators = root["identification"]?.all("creator") ?? []
        let credit = creators.map(\.text).joined(separator: " · ")
        let artist = creators.first(where: { $0.attributes["type"] == "composer" })?.text ?? credit
        var bpm: Double = 100
        if sourceBars[0]?.tempos[0] == nil { warnings.append("原谱未标注起始速度，暂按 100 BPM 练习") }
        var order = [Int]()
        var ranges = [Int: Int]()
        var ends = [Int: Int]()
        var stack = [Int]()
        var ending = ""
        for i in 0..<n {
            guard let meta = sourceBars[i] else { throw ImportFailure("小节索引缺失") }
            if meta.start { stack.append(i) }
            if meta.repeats > 0 {
                ranges[i] = stack.popLast() ?? 0
                ends[i] = meta.repeats
            }
            if !meta.ending.isEmpty { ending = meta.ending }
            let actual = tracks.map { $0.bars[i].ticks }.max() ?? 0
            let nominal = meta.nominal ?? parts[ordered[0]]?.nominal ?? 3840
            let short = meta.implicit || i == 0 || i == n - 1 || meta.free
            let span = actual == 0 ? nominal : short ? actual : max(nominal, actual)
            if actual > nominal && !meta.free && warnings.count < 8 {
                warnings.append("第 \(tracks[0].bars[i].number) 小节超过标称拍号，按实际长度播放")
            }
            bpm = meta.tempos[0] ?? bpm
            let changes = meta.tempos.keys.sorted().filter { $0 > 0 && $0 < span }
                .map { TempoChange(t: $0, bpm: meta.tempos[$0]!) }
            for ti in tracks.indices {
                var bar = tracks[ti].bars[i]
                bar.bpm = bpm
                bar.tempos = changes
                bar.ticks = span
                bar.repeatStart = meta.start
                bar.repeatEnd = meta.repeats > 0
                bar.ending = ending
                tracks[ti].bars[i] = bar
            }
            bpm = changes.last?.bpm ?? bpm
            if meta.stopEnding { ending = "" }
        }
        if !stack.isEmpty { warnings.append("原谱有未闭合的反复起点，保留书写顺序") }
        var i = 0
        var passes = [Int: Int]()
        var pass = 1
        var iterations = 0
        var tick = 0
        var marks = [SectionMark]()
        let bars = tracks[0].bars
        while i < n {
            iterations += 1
            guard iterations <= 32768 else { throw ImportFailure("反复标记无法在合理范围内结束") }
            if bars[i].repeatStart { pass = passes[i] ?? 1 }
            let endings = bars[i].ending.split(separator: ",").compactMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            if endings.isEmpty || endings.contains(pass) {
                order.append(i)
                for (local, name) in (sourceBars[i]?.marks ?? [:]).sorted(by: { $0.key < $1.key }) {
                    marks.append(SectionMark(name: name, tick: tick + local))
                }
                tick += bars[i].ticks
            }
            if let begin = ranges[i], let total = ends[i] {
                let current = passes[begin] ?? 1
                if current < total {
                    passes[begin] = current + 1
                    pass = current + 1
                    i = begin
                    continue
                }
                passes[begin] = nil
                pass = current
            }
            i += 1
        }
        for id in ordered {
            if let message = parts[id]?.warning { warnings.append(message) }
        }
        let key = bars.first?.key ?? "C"
        let capo = tracks.first(where: \.guitar)?.capo ?? 0
        let minor = key.hasSuffix("m")
        let shape =
            ScoreImporter.chromatic[(ScoreImporter.tonic(key) - capo + 120 - (minor ? 3 : 0)) % 12] + (minor ? "m" : "")
        return Score(
            id: "", title: title, artist: artist, key: key, shapeKey: shape, bpm: bars[0].bpm,
            tracks: tracks, order: order, practice: [], sections: marks, shortSections: [],
            chords: diagrams, warnings: warnings, authors: credit)
    }
}

private struct XMLMeasure {
    var nominal: Int?
    var implicit = false, free = false, start = false, stopEnding = false
    var repeats = 0, ending = ""
    var tempos = [Int: Double]()
    var marks = [Int: String]()
}

private final class XMLPart {
    var track: Track
    var warning: String?
    private var divisions: Double = 1
    private var transpose = 0, velocity = 85
    private var beats = 4, unit = 4
    private var key = "C"
    private var voices = [String: Int]()
    private var sustain = false
    private var technical = false
    private var declaredTuning = false
    var nominal: Int { beats * 3840 / unit }
    init(_ node: Element) {
        let name = node["part-name"]?.text ?? node.attributes["id"] ?? "音轨"
        let instrument = node["score-instrument"]?["instrument-name"]?.text ?? ""
        let program = (node["midi-instrument"]?["midi-program"]?.integer ?? 0) - 1
        let label = (name + instrument).lowercased()
        let guitar = (24...31).contains(program) || label.contains("guitar") || label.contains("吉他")
        track = Track(
            name: name, bars: [], guitar: guitar, program: (0...127).contains(program) ? program : guitar ? 25 : 0)
    }
    private let pitches = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    private func pitch(_ node: Element?, prefix: String = "") -> Int? {
        guard let p = node, let step = pitches[p[prefix + "step"]?.text ?? ""],
            let octave = p[prefix + "octave"]?.integer
        else { return nil }
        let alter = Int((p[prefix + "alter"]?.number ?? 0).rounded())
        return 12 * (octave + 1) + step + alter
    }
    private func attributes(_ attr: Element) throws {
        if let value = attr["divisions"]?.number {
            guard value >= 1 else { throw ImportFailure("MusicXML 时值单位无效") }
            divisions = value
        }
        if let time = attr["time"], let u = time["beat-type"]?.integer,
            let b = time["beats"]?.text.split(separator: "+").compactMap({ Int($0) }).filter({ (1...128).contains($0) })
                .reduce(0, +)
        {
            guard (1...128).contains(u), (1...128).contains(b) else { throw ImportFailure("拍号超出范围") }
            beats = b
            unit = u
        }
        if let fifths = attr["key"]?["fifths"]?.integer {
            let minor = attr["key"]?["mode"]?.text == "minor"
            let value = (7 * fifths + (minor ? 9 : 0)) % 12
            key = ScoreImporter.chromatic[(value + 12) % 12] + (minor ? "m" : "")
        }
        if let t = attr["transpose"] {
            transpose = (t["chromatic"]?.integer ?? 0) + 12 * (t["octave-change"]?.integer ?? 0)
        }
        for details in attr.all("staff-details") {
            if let c = details["capo"]?.integer {
                guard (0...30).contains(c) else { throw ImportFailure("变调夹位置异常") }
                track.capo = c
            }
            let strings = details.all("staff-tuning")
            if strings.isEmpty { continue }
            guard strings.count == 6, Set(strings.compactMap({ $0.attributes["line"] })).count == 6 else {
                track.guitar = false
                warning = "\(track.name) · 缺少完整六弦调弦，不自动推算按弦位置"
                declaredTuning = true
                continue
            }
            for t in strings {
                guard let line = Int(t.attributes["line"] ?? ""), (1...6).contains(line),
                    let midi = pitch(t, prefix: "tuning-")
                else { throw ImportFailure("调弦信息不完整") }
                // MusicXML staff lines run bottom to top. Technical string
                // numbers and StringMate tunings run high to low.
                track.tuning[6 - line] = midi
            }
            track.guitar = true
            declaredTuning = true
        }
    }

    private func harmony(_ h: Element, diagrams: inout [String: [Int]]) -> String {
        func chordName(_ k: String) -> String {
            guard let step = h[k]?[k + "-step"]?.text else { return "" }
            let alter = h[k]?[k + "-alter"]?.integer ?? 0
            return step + (alter == -1 ? "b" : alter == 1 ? "#" : "")
        }
        var name = chordName("root")
        guard !name.isEmpty else { return "" }
        let suffix = [
            "major": "", "minor": "m", "dominant": "7", "major-seventh": "maj7", "minor-seventh": "m7",
            "diminished": "dim", "augmented": "aug", "half-diminished": "m7♭5", "diminished-seventh": "dim7",
            "suspended-fourth": "sus4", "suspended-second": "sus2", "major-sixth": "6", "minor-sixth": "m6",
            "dominant-ninth": "9", "minor-ninth": "m9", "major-ninth": "maj9", "power": "5",
        ]
        let kind = h["kind"]?.text ?? "major"
        name += h["kind"]?.attributes["text"] ?? suffix[kind] ?? kind
        let bass = chordName("bass")
        if !bass.isEmpty { name += "/" + bass }
        if let frame = h["frame"] {
            var frets = Array(repeating: -1, count: 6)
            for note in frame.all("frame-note") {
                if let s = note["string"]?.integer, (1...6).contains(s), let f = note["fret"]?.integer,
                    (0...30).contains(f)
                {
                    frets[6 - s] = f
                }
            }
            diagrams[name] = frets
        }
        return name
    }

    private func note(_ node: Element, at t: Int, duration d: Int, voice: Int, number: Int) throws -> (Attack, Degree) {
        let notation = node["notations"]
        let signs = notation?["technical"]
        let tri = node["time-modification"]?["actual-notes"]?.integer == 3
        let ties = node.all("tie") + (notation?.all("tied") ?? [])
        let from = ties.contains { $0.attributes["type"] == "stop" }
        let to = ties.contains { $0.attributes["type"] == "start" }
        let slurs = notation?.all("slur") ?? []
        var words = [String]()
        for lyric in node.all("lyric") {
            let index = min(32, max(1, Int(lyric.attributes["number"] ?? "") ?? words.count + 1))
            while words.count < index { words.append("") }
            words[index - 1] = lyric.all("text").map(\.text).joined()
        }
        var a = Attack(t: t, d: d, notes: [], arp: notation?["arpeggiate"] != nil, tri: tri, voice: voice)
        var m = Degree(
            t: t, d: d, p: "0", oct: 0, w: words.first ?? "", from: from, to: to,
            slurFrom: slurs.contains { $0.attributes["type"] == "stop" },
            slurTo: slurs.contains { $0.attributes["type"] == "start" }, tri: tri,
            verses: words.isEmpty ? nil : words)
        if node["rest"] != nil { return (a, m) }
        let s = signs?["string"]?.integer ?? 0
        let f = signs?["fret"]?.integer ?? -1
        let written = pitch(node["pitch"]).map { $0 + transpose }
        guard let value = written ?? pitch(node["unpitched"], prefix: "display-") else {
            throw ImportFailure("第 \(number) 小节有缺失音高的音符")
        }
        if s > 0 && s <= 6 && f >= 0 {
            technical = true
            if !declaredTuning { track.guitar = true }
        }
        var effects = [String]()
        let harmonic = signs?["harmonic"] != nil
        if signs?["harmonic"]?["artificial"] != nil { effects.append("artificial") }
        if signs?["bend"] != nil { effects.append("bend") }
        if signs?["tap"] != nil { effects.append("tap") }
        if signs?["handbell"]?.text == "damp" || signs?["palm-mute"] != nil { effects.append("palm") }
        if notation?["articulations"]?["staccato"] != nil { effects.append("staccato") }
        if notation?["ornaments"]?["wavy-line"] != nil { effects.append("vibrato") }
        if notation?["ornaments"]?["tremolo"] != nil { effects.append("tremolo") }
        if sustain { effects.append("sustain") }
        if node["grace"] != nil { effects.append("grace") }
        var start = ""
        var dest = ""
        for (element, mark) in [
            (signs?["hammer-on"], "H"), (signs?["pull-off"], "P"),
            (notation?["slide"], "S"), (notation?["glissando"], "S"),
        ] {
            guard let e = element else { continue }
            if e.attributes["type"] == "stop" { dest = mark } else { start = mark }
        }
        let finger = signs?["fingering"]?.text.uppercased() ?? ""
        let right = signs?["pluck"]?.text ?? ""
        let tone = Tone(
            s: s, f: f, midi: value, from: from, to: to, tech: start, dest: dest,
            harmonic: harmonic, dead: node["notehead"]?.text == "x" || written == nil,
            ring: signs?["let-ring"] != nil || sustain,
            finger: finger == "T" ? 5 : Int(finger).flatMap { (1...4).contains($0) ? $0 : nil } ?? 0,
            right: right == "p" ? "P" : right, velocity: velocity, duration: d, effects: effects)
        a.hopo = start
        a.notes = [tone]
        m.midi = written
        return (a, m)
    }

    func measure(_ node: Element, n: Int, master: inout XMLMeasure, diagrams: inout [String: [Int]]) throws -> Bar {
        var cursor = 0.0
        var last = 0.0
        var end = 0
        var tab = [Attack]()
        var melody = [Int: Degree]()
        var labels = [Int: String]()
        var lastAttack = [Int: Int]()
        func ticks(_ e: Element?) -> Double { (e?.number ?? 0) * 960 / divisions }
        for child in node.children {
            guard abs(cursor) < 100_000_000 else { throw ImportFailure("第 \(n) 小节时间位置无效") }
            switch child.name {
            case "attributes":
                try attributes(child)
                if let time = child["time"] { master.free = time["senza-misura"] != nil }
            case "backup": cursor = max(0, cursor - ticks(child["duration"]))
            case "forward":
                cursor += ticks(child["duration"])
                end = max(end, Int(cursor.rounded()))
            case "note":
                let group = child["chord"] != nil
                let onset = group ? last : cursor
                let t = Int(onset.rounded())
                let length = ticks(child["duration"])
                let grace = child["grace"] != nil
                guard length > 0 || grace else { throw ImportFailure("第 \(n) 小节音符时值缺失或无效") }
                let d = grace ? 1 : max(1, Int((onset + length).rounded()) - t)
                let staff = child["staff"]?.text ?? "1"
                let lane = child["voice"]?.text ?? "1"
                let id = staff + ":" + lane
                let v = voices[id] ?? voices.count
                voices[id] = v
                let (a, m) = try note(child, at: t, duration: d, voice: v, number: n)
                if group, let ai = lastAttack[v], tab[ai].t == t {
                    tab[ai].notes.append(contentsOf: a.notes)
                    tab[ai].arp = tab[ai].arp || a.arp
                    tab[ai].d = max(tab[ai].d, d)
                } else {
                    lastAttack[v] = tab.count
                    tab.append(a)
                }
                if !grace && (v == 0 || !m.w.isEmpty) {
                    if let p = melody[t] {
                        if !m.w.isEmpty || (p.w.isEmpty && (m.midi ?? -1) > (p.midi ?? -1)) { melody[t] = m }
                    } else {
                        melody[t] = m
                    }
                }
                end = max(end, t + d)
                if !group {
                    last = cursor
                    cursor += length
                }
            case "direction", "sound":
                let pos = max(0, Int((cursor + ticks(child["offset"])).rounded()))
                let sound = child.name == "sound" ? child : child["sound"]
                if let value = Double(sound?.attributes["tempo"] ?? ""), value > 0 {
                    master.tempos[pos] = value
                }
                if let value = Double(sound?.attributes["dynamics"] ?? ""), value.isFinite {
                    velocity = Int(min(127, max(1, value * 0.9)))
                }
                for direction in child.all("direction-type") {
                    if let tempo = direction["metronome"], let value = tempo["per-minute"]?.number,
                        master.tempos[pos] == nil
                    {
                        let scale: Double =
                            ["whole": 4.0, "half": 2.0, "quarter": 1.0, "eighth": 0.5, "16th": 0.25][
                                tempo["beat-unit"]?.text ?? ""] ?? 1
                        master.tempos[pos] = value * scale * (tempo["beat-unit-dot"] == nil ? 1 : 1.5)
                    }
                    if let name = direction["rehearsal"]?.text, !name.isEmpty { master.marks[pos] = name }
                    if let value = direction["pedal"]?.attributes["type"] { sustain = value != "stop" }
                    if let mark = direction["dynamics"]?.children.first?.name,
                        let v = ["ppp": 22, "pp": 36, "p": 49, "mp": 64, "mf": 82, "f": 96, "ff": 112, "fff": 125][mark]
                    {
                        velocity = v
                    }
                }
            case "harmony":
                let label = harmony(child, diagrams: &diagrams)
                if !label.isEmpty { labels[max(0, Int((cursor + ticks(child["offset"])).rounded()))] = label }
            case "barline":
                if let repeatTag = child["repeat"] {
                    if repeatTag.attributes["direction"] == "forward" {
                        master.start = true
                    } else {
                        let times = Int(repeatTag.attributes["times"] ?? "2") ?? 2
                        guard (1...128).contains(times) else { throw ImportFailure("第 \(n) 小节反复次数异常") }
                        master.repeats = times
                    }
                }
                if let ending = child["ending"] {
                    if ending.attributes["type"] == "start" {
                        master.ending = ending.attributes["number"] ?? ""
                    } else {
                        master.stopEnding = true
                    }
                }
            default: break
            }
        }
        // Some writers duplicate the same notes on a standard and a TAB
        // staff. Prefer explicitly fingered notes for identical attacks.
        if technical {
            var marked = Set<Int>()
            for a in tab {
                for note in a.notes where note.s > 0 { marked.insert(a.t * 256 + note.midi) }
            }
            tab = tab.compactMap { attack in
                var a = attack
                a.notes.removeAll { $0.s == 0 && marked.contains(a.t * 256 + $0.midi) }
                return !attack.notes.isEmpty && a.notes.isEmpty ? nil : a
            }
        }
        for i in tab.indices {
            if let c = labels.removeValue(forKey: tab[i].t) { tab[i].c = c }
        }
        for (t, c) in labels { tab.append(Attack(t: t, d: 0, notes: [], c: c, special: "chord")) }
        if track.guitar && !declaredTuning && !technical {
            warning = "\(track.name) · 未指定调弦，按六弦标准调弦推算指法"
        }
        if master.nominal == nil { master.nominal = nominal }
        return Bar(
            number: n, ticks: end, bpm: 100, meter: "\(beats)/\(unit)", tab: tab,
            mel: melody.values.sorted { $0.t < $1.t }, key: key)
    }
}
