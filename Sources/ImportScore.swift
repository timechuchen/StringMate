import CryptoKit
import Foundation

struct ImportFailure: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? {
        reason + "。请在制谱软件中检查并重新导出支持的曲谱。"
    }
}

enum ScoreImporter {
    static let extensions = ["gp", "gp3", "gp4", "gp5", "gpx", "musicxml", "xml", "mxl"]
    static let maximumFileSize = 32 * 1024 * 1024

    static func parse(_ data: Data, filename: String) throws -> Score {
        let file = URL(fileURLWithPath: filename)
        let ext = file.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw ImportFailure("仅支持 Guitar Pro 和 MusicXML 曲谱") }
        guard !data.isEmpty && data.count <= maximumFileSize else { throw ImportFailure("文件为空或超过 32 MB") }
        let bytes = data.startIndex == 0 ? data : Data(data)
        try Task.checkCancellation()
        var score =
            try ext.hasPrefix("gp")
            ? ImportGP.read(bytes, ext: ext) : ImportMusicXML.read(bytes, compressed: ext == "mxl")
        try Task.checkCancellation()
        score.id = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        score.title = score.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if score.title.isEmpty { score.title = file.deletingPathExtension().lastPathComponent }
        if score.artist.isEmpty { score.artist = score.authors }
        try validate(&score)
        return score
    }

    static let chromatic = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static func tonic(_ key: String) -> Int {
        let name = key.hasSuffix("m") ? String(key.dropLast()) : key
        return (chromatic.firstIndex(of: name) ?? 0) + (key.hasSuffix("m") ? 3 : 0)
    }
    static func setDegrees(_ bar: inout Bar, key: String) {
        let root = tonic(bar.key ?? key) % 12
        let digits = ["1", "♯1", "2", "♭3", "3", "4", "♯4", "5", "♭6", "6", "♭7", "7"]
        for i in bar.mel.indices {
            let written = bar.mel[i].writtenMidi
            guard let pitch = written ?? bar.mel[i].midi else { continue }
            // GP numbers use the written tonic in octave 4. For imports without
            // a written pitch keep the existing nearest-to-C4 convention.
            let base = (written == nil && root >= 6 ? 48 : 60) + root
            let delta = pitch - base
            bar.mel[i].p = digits[(delta % 12 + 12) % 12]
            bar.mel[i].oct = Int(floor(Double(delta) / 12))
        }
    }
    private static func validate(_ score: inout Score) throws {
        guard let first = score.tracks.first, !first.bars.isEmpty, score.tracks.count <= 128,
            first.bars.count <= 8192, score.order.count <= 32768, !score.order.isEmpty,
            score.order.allSatisfy(first.bars.indices.contains), (1...1200).contains(score.bpm)
        else { throw ImportFailure("音轨、小节、速度或反复顺序无效") }
        var hasMusic = false
        var hasChord = false
        let counts = Dictionary(grouping: score.order, by: { $0 }).mapValues(\.count)
        var expanded = 0
        for ti in score.tracks.indices {
            try Task.checkCancellation()
            var track = score.tracks[ti]
            guard track.bars.count == first.bars.count, (0...30).contains(track.capo),
                track.tuning.count <= 16, track.tuning.allSatisfy({ (0...127).contains($0) })
            else { throw ImportFailure("音轨 \(ti+1) 调弦、变调夹或小节数量无效") }
            var warnings = [String]()
            var suggested = false
            var hasFingers = false
            var missingFingers = false
            var noPosition = false
            var previous = [Int: (fret: Int, until: Int)]()
            var ties = Set<Int>()
            var tick = 0
            var base = 2
            for bi in track.bars.indices {
                var bar = track.bars[bi]
                let meter = bar.meter.split(separator: "/").compactMap { Int($0) }
                guard (1...245760).contains(bar.ticks), bar.ticks == first.bars[bi].ticks,
                    (1...1200).contains(bar.bpm), meter.count == 2,
                    meter.allSatisfy({ (1...256).contains($0) }),
                    bar.tempos.allSatisfy({ (1...1200).contains($0.bpm) && (0..<bar.ticks).contains($0.t) })
                else { throw ImportFailure("音轨 \(ti+1) 第 \(bar.number) 小节的拍号、速度或时值异常") }
                expanded += (bar.tab.count + bar.mel.count) * (counts[bi] ?? 0)
                guard expanded <= 1_000_000 else { throw ImportFailure("反复展开后的音符数量过多") }
                func warn(_ detail: String, _ t: Int) {
                    if warnings.count < 4 {
                        let beat = Double(t) * Double(meter[1]) / (4 * Double(ppq)) + 1
                        let label = String(format: "%.2g", beat)
                        warnings.append("轨 \(ti+1) · 第 \(bar.number) 小节第 \(label) 拍 · \(detail)")
                    }
                }
                bar.tab.sort { $0.t < $1.t }
                var ends = [Int: Int]()
                var start = 0
                while start < bar.tab.count {
                    let t = bar.tab[start].t
                    var stop = start + 1
                    while stop < bar.tab.count && bar.tab[stop].t == t { stop += 1 }
                    let range = start..<stop
                    guard t >= 0, t <= 245760 else { throw ImportFailure("音符位置超出范围") }
                    if t >= bar.ticks { warn("音符超出小节", t) }
                    if track.guitar && track.tuning.count == 6 {
                        infer(
                            &bar.tab, range: range, at: tick + t, tuning: track.tuning, capo: track.capo,
                            held: previous, base: base)
                    }
                    var strings = Set<Int>()
                    var frets = [Int]()
                    for ai in range {
                        let a = bar.tab[ai]
                        guard (0...245760).contains(a.d), a.notes.count < 128 else { throw ImportFailure("时值或和音数量异常") }
                        hasChord = hasChord || !a.c.isEmpty
                        if a.special == "chord" { continue }
                        if a.d > 0 { hasMusic = true }
                        if t < (ends[a.voice] ?? 0) - 1 { warn("同声部时值重叠", t) }
                        ends[a.voice] = max(ends[a.voice] ?? 0, t + a.d)
                        if t + a.d > bar.ticks + 1 { warn("声部超过小节时值", t) }
                        for n in a.notes {
                            guard (0...127).contains(n.midi), (-1...99).contains(n.f), (0...16).contains(n.s),
                                (0...245760).contains(n.duration ?? a.d)
                            else { throw ImportFailure("轨 \(ti+1) 第 \(bar.number) 小节的音符超出范围") }
                            let tieKey = a.voice * 4096 + n.s * 128 + n.midi
                            if n.from && !ties.contains(tieKey) { warn("延音缺少起点", t) }
                            if n.to { ties.insert(tieKey) } else { ties.remove(tieKey) }
                            guard track.guitar else { continue }
                            guard n.s > 0, n.s <= track.tuning.count, n.f >= 0 else {
                                noPosition = true
                                warn("弦品未确认，仅保留音高与节奏", t)
                                continue
                            }
                            if strings.contains(n.s) { warn("同一弦同时出现多个音", t) }
                            strings.insert(n.s)
                            if n.f + track.capo > 24 { warn("按弦位置超过 24 品", t) }
                            if !n.harmonic && !n.dead && track.tuning[n.s - 1] + n.f + track.capo != n.midi {
                                warn("谱面音高与弦品不一致，已保留原谱标记", t)
                            }
                            suggested = suggested || n.inferred
                            if n.f > 0 {
                                frets.append(n.f)
                                if n.finger > 0 { hasFingers = true } else { missingFingers = true }
                            }
                            previous[n.s] = (n.f, tick + t + (n.duration ?? a.d))
                        }
                    }
                    if let low = frets.min(), let high = frets.max() {
                        if high - low > 5 { warn("同拨跨度超过 5 品", t) }
                        base = low
                    }
                    start = stop
                }
                if bi > 0 && bi < track.bars.count - 1 && ends.values.contains(where: { $0 < bar.ticks - 2 }) {
                    warn("声部未满小节，空缺时段保留", 0)
                }
                if bar.mel.contains(where: { $0.t < 0 || $0.t >= bar.ticks || $0.d <= 0 }) { warn("简谱或歌词超出小节", 0) }
                setDegrees(&bar, key: score.key)
                track.bars[bi] = bar
                tick += bar.ticks
            }
            if !ties.isEmpty && warnings.count < 4 { warnings.append("轨 \(ti+1) · 部分延音没有终点") }
            if !track.guitar {
                track.source = "仅旋律与节奏 · 非六弦吉他"
            } else if suggested {
                track.source = "推算指法"
            } else if noPosition {
                track.source = "部分弦品未确认"
            } else if hasFingers {
                track.source = missingFingers ? "原谱指法 · 缺失处参考指法" : "原谱指法"
            } else {
                track.source = "原谱弦品 · 参考指法"
            }
            score.tracks[ti] = track
            score.warnings.append(contentsOf: warnings)
        }
        if !hasMusic { throw ImportFailure("曲谱没有可解析的音符或节奏") }
        if !hasChord { score.warnings.append("原谱未标注和弦") }
        if !score.tracks.contains(where: \.guitar) { score.warnings.append("未找到六弦吉他轨，可进行旋律与节奏练习") }
        let ticks = score.order.reduce(0) { $0 + first.bars[$1].ticks }
        score.sections = score.sections.filter { (0..<ticks).contains($0.tick) }.sorted { $0.tick < $1.tick }
        if score.sections.first?.tick != 0 {
            score.sections.insert(SectionMark(name: score.sections.isEmpty ? "全曲" : "开头", tick: 0), at: 0)
        }
        deriveSinglePass(&score, bars: first.bars)
    }

    /// A shortened route is safe when every backward jump is a repeat. Retain
    /// the last traversal (including its ending) so it leads into the next bar.
    /// Unmarked jumps and D.C./D.S. keep the authored route as the only choice.
    private static func deriveSinglePass(_ score: inout Score, bars: [Bar]) {
        score.practice = []
        score.shortSections = []
        var kept = [Int]()
        var positions = [Int: Int]()
        var starts = [Int]()
        var tick = 0
        for (i, bi) in score.order.enumerated() {
            starts.append(tick)
            tick += bars[bi].ticks
            if let slot = positions[bi] {
                guard i > 0, bars[score.order[i - 1]].repeatEnd else { return }
                for deleted in kept[slot...] { positions.removeValue(forKey: score.order[deleted]) }
                kept.removeSubrange(slot...)
            }
            if let prior = kept.last, score.order[prior] >= bi { return }
            positions[bi] = kept.count
            kept.append(i)
        }
        guard !kept.isEmpty, kept.count < score.order.count else { return }
        score.practice = kept.map { score.order[$0] }
        var shortTick = 0
        var mark = 0
        for index in kept {
            let start = starts[index]
            let length = bars[score.order[index]].ticks
            while mark < score.sections.count && score.sections[mark].tick < start + length {
                let info = score.sections[mark]
                if info.tick >= start {
                    score.shortSections.append(SectionMark(name: info.name, tick: shortTick + info.tick - start))
                }
                mark += 1
            }
            shortTick += length
        }
        if score.shortSections.first?.tick != 0 {
            score.shortSections.insert(SectionMark(name: score.sections.first?.name ?? "全曲", tick: 0), at: 0)
        }
    }

    /// Assign a simultaneous group as a whole. Only unknown positions can
    /// move. Prefer nearby frets, respect sustained strings and preserve ties.
    private static func infer(
        _ attacks: inout [Attack], range: Range<Int>, at: Int,
        tuning: [Int], capo: Int, held: [Int: (fret: Int, until: Int)], base: Int
    ) {
        var reserved = Set<Int>()
        var pending = [(Int, Int)]()
        for i in range {
            for j in attacks[i].notes.indices {
                let n = attacks[i].notes[j]
                if n.s > 0 && n.f >= 0 { reserved.insert(n.s) } else { pending.append((i, j)) }
            }
        }
        guard !pending.isEmpty, pending.count <= 6 else { return }
        var candidates = [[(Int, Int)]]()
        for (ai, ni) in pending {
            let n = attacks[ai].notes[ni]
            let options: [(Int, Int)] = tuning.indices.compactMap { i in
                let s = i + 1
                let f = n.midi - tuning[i] - capo
                guard !reserved.contains(s), n.s == 0 || n.s == s,
                    n.f < 0 || n.f == f, (0...max(0, 24 - capo)).contains(f)
                else { return nil }
                if let old = held[s], old.until > at && !n.from { return nil }
                if n.from && held[s]?.fret != f { return nil }
                return (s, f)
            }
            candidates.append(options)
        }
        var best = [(Int, Int)]()
        var cost = Int.max
        var trial = [(Int, Int)]()
        func choose(_ index: Int, _ current: Int) {
            guard current < cost else { return }
            if index == pending.count {
                cost = current
                best = trial
                return
            }
            for (s, f) in candidates[index] where !trial.contains(where: { $0.0 == s }) {
                if f > 0 && trial.contains(where: { $0.1 > 0 && abs($0.1 - f) > 5 }) { continue }
                trial.append((s, f))
                choose(index + 1, current + (f == 0 ? 0 : abs(f - base) * 3 + f))
                trial.removeLast()
            }
            trial.append((0, -1))
            choose(index + 1, current + 500)
            trial.removeLast()
        }
        choose(0, 0)
        guard best.count == pending.count else { return }
        for (index, pair) in pending.enumerated() where best[index].0 != 0 {
            let (a, n) = pair
            attacks[a].notes[n].s = best[index].0
            attacks[a].notes[n].f = best[index].1
            attacks[a].notes[n].inferred = true
        }
    }
}
