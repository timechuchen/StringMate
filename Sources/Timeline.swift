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
        self.melody = melody.flatMap { score.tracks.indices.contains($0) ? $0 : nil } ?? self.track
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
                bar.mel = score.tracks[self.melody].bars[index].mel
            }
            passes[bar.number, default: 0] += 1
            bar.pass = max(bar.pass, passes[bar.number]!)
            for j in bar.mel.indices {
                if let words = bar.mel[j].verses, words.indices.contains(bar.pass - 1) {
                    bar.mel[j].w = words[bar.pass - 1]
                }
            }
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
