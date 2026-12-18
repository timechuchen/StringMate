import Foundation

/// A route is independent of view layout. Tick zero is the first *performed* event.
struct Timeline: Identifiable {
    let score: Score
    let short: Bool
    let track, melody: Int
    let starts, indices: [Int]
    let bars: [Bar]
    let sections: [SectionMark]
    let hasChords: Bool
    struct Lyric {
        let time: Int
        let word: String
    }
    private let lines: [[Lyric]]
    private let lineStarts: [Int]
    let total: Int
    let id = UUID()
    private let changes: [Int]
    private let tempos, offsets: [Double]

    init(score: Score, short: Bool = false, track: Int = 0, melody: Int? = nil) {
        self.score = score
        self.short = short && !score.practice.isEmpty
        self.track = score.tracks.indices.contains(track) ? track : 0
        self.melody = melody.flatMap { score.tracks.indices.contains($0) ? $0 : nil }
            ?? score.defaultMelody(for: self.track)
        indices = self.short ? score.practice : score.order
        let marks = self.short ? score.shortSections : score.sections
        var records = [Bar]()
        var positions = [Int]()
        var count = 0
        var times = [Int]()
        var rates = [Double]()
        var secs = [Double]()
        func update(_ t: Int, _ value: Double) {
            guard value > 0, value.isFinite else { return }
            if times.last == t {
                rates[rates.count - 1] = value
                return
            }
            if rates.last == value { return }
            let offset = (secs.last ?? 0) + Double(t - (times.last ?? 0)) * 60 / (rates.last ?? value) / Double(ppq)
            times.append(t)
            rates.append(value)
            secs.append(offset)
        }
        update(0, max(1, score.bpm))
        var passes = [Int: Int]()
        for index in indices {
            var bar = score.tracks[self.track].bars[index]
            if self.melody != self.track, score.tracks[self.melody].bars.indices.contains(index) {
                let part = score.tracks[self.melody].bars[index]
                bar.mel = part.mel
                if let key = part.key { bar.key = key }
            }
            passes[bar.number, default: 0] += 1
            bar.pass = max(bar.pass, passes[bar.number]!)
            bar.selectVerse()
            positions.append(count)
            update(count, bar.bpm)
            for change in bar.tempos.sorted(by: { $0.t < $1.t }) where change.t >= 0 && change.t < bar.ticks {
                update(count + change.t, change.bpm)
            }
            count += bar.ticks
            records.append(bar)
        }
        total = count
        starts = positions
        bars = records
        hasChords = records.contains { $0.tab.contains { !$0.c.isEmpty } }
        // Keep original syllable times. Punctuation, section breaks and long
        // musical rests delimit the phrase without inventing word timings.
        var phrases = [[Lyric]]()
        var phrase = [Lyric]()
        var length = 0
        let sectionStarts = Set(marks.map(\.tick))
        for (i, bar) in records.enumerated() {
            for degree in bar.mel where !degree.w.isEmpty {
                let time = positions[i] + degree.t
                if let last = phrase.last, time > last.time,
                    sectionStarts.contains(time) || time - last.time >= 3 * ppq || length >= 16
                        || last.word.last.map({ "，。！？；,;.!?\n".contains($0) }) == true
                {
                    phrases.append(phrase)
                    phrase = []
                    length = 0
                }
                phrase.append(Lyric(time: time, word: degree.w))
                length += degree.w.count
            }
        }
        if !phrase.isEmpty { phrases.append(phrase) }
        lines = phrases
        lineStarts = phrases.map { $0[0].time }
        sections = marks.isEmpty ? [SectionMark(name: "全曲", tick: 0)] : marks.sorted { $0.tick < $1.tick }
        changes = times
        tempos = rates
        offsets = secs
    }
    private func floorIndex<T: Comparable>(_ list: [T], _ value: T) -> Int {
        var lo = 0
        var hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if list[mid] <= value { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }
    func index(_ tick: Int) -> Int { floorIndex(starts, tick) }
    var firstLyricBar: Int? { lineStarts.first.map { bars[index($0)].number } }
    func lyrics(at tick: Int) -> [Lyric] {
        guard let first = lineStarts.first, tick >= first else { return [] }
        let phrase = lines[floorIndex(lineStarts, tick)]
        return tick < phrase.last!.time + 4 * ppq ? phrase : []
    }
    func sectionIndex(_ tick: Int) -> Int { floorIndex(sections.map(\.tick), tick) }
    func originalBPM(_ tick: Int) -> Double { tempos[floorIndex(changes, tick)] }
    func seconds(_ tick: Int, bpm: Double, fixed: Bool) -> Double {
        let tick = max(0, min(tick, total))
        if fixed { return Double(tick) * 60 / Double(ppq) / max(1, bpm) }
        let i = floorIndex(changes, tick)
        let original = offsets[i] + Double(tick - changes[i]) * 60 / Double(ppq) / tempos[i]
        return original * max(1, score.bpm) / max(1, bpm)
    }
    func tick(_ seconds: Double, bpm: Double, fixed: Bool) -> Int {
        let original = seconds * max(1, bpm) / max(1, score.bpm)
        let i = floorIndex(offsets, original)
        let value =
            fixed
            ? seconds * bpm * Double(ppq) / 60
            : Double(changes[i]) + (original - offsets[i]) * tempos[i] * Double(ppq) / 60
        return Int(min(Double(total), max(0, value.rounded())))
    }
}

private extension Bar {
    mutating func selectVerse() {
        // A second ending may only be played once. Some scores put its words
        // on line 2, others on line 1. Choose once per bar to keep rests intact.
        var verse = pass - 1
        if !ending.isEmpty {
            let endings = ending.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if endings.indices.contains(verse), endings[verse] > 0 {
                verse = endings[verse] - 1
            }
        }
        if verse > 0 && !mel.contains(where: { $0.lyric(at: verse).contains { !$0.isWhitespace } }) {
            verse = 0
        }
        for i in mel.indices {
            guard mel[i].verses != nil else { continue }
            let word = mel[i].lyric(at: verse)
            mel[i].w = word.allSatisfy(\.isWhitespace) ? "" : word
        }
    }
}

private extension Degree {
    func lyric(at verse: Int) -> String {
        guard let verses, verses.indices.contains(verse) else { return "" }
        return verses[verse]
    }
}
