import SwiftUI

/// Draws a single visible system. No transport state is mutated by drawing or hit testing.
struct ScorePainter {
    let timeline: Timeline
    let row: NotationRow
    let options: PaperOptions
    let tick: Int?
    let harmony: Int?
    let a, b: Int?
    let palette: ScorePalette
    private var ink: Color { palette.ink }
    private var numbers: Bool { options.simple || options.numbers }

    func draw(_ context: GraphicsContext) {
        guard let first = row.bars.first else { return }
        let pen = NotationInk(canvas: context)
        if tick != nil, let last = row.bars.last {
            pen.rect(0, 0, last.x + last.width, row.height, palette.bright.opacity(0.034), 9)
            pen.rect(0, 5, 2, 20, palette.bright, 1)
        }
        let initial = timeline.bars[first.i]
        let key = initial.key ?? timeline.score.key
        pen.text("1=\(key)", 20, 16, 12, palette.blue, .bold, width: 38)
        if !options.simple {
            for s in 1...row.strings {
                let y = row.string(s)
                pen.text(String(s), 7, y, 8.5, ink.opacity(0.58), .medium)
                pen.line(14, y, 42, y, ink.opacity(0.58), 0.85)
            }
            for (idx, letter) in ["T", "A", "B"].enumerated() {
                pen.rect(20, row.tabY + 6 + CGFloat(idx) * 18, 17, 18, palette.paper)
                pen.text(letter, 28, row.tabY + 15 + CGFloat(idx) * 18, 14, ink, .bold)
            }
            pen.line(41, row.tabY, 41, row.string(row.strings), ink, 1.4)
        }
        let meterY = numbers ? row.melodyY : row.stem - 4
        pen.text(initial.meter, 21, meterY, 13, ink, .semibold, design: .serif, width: 35)
        for item in row.bars {
            var local = context
            local.translateBy(x: item.x, y: 0)
            drawMeasure(NotationInk(canvas: local), item)
        }
    }

    private func drawMeasure(_ pen: NotationInk, _ item: NotationBar) {
        let bar = timeline.bars[item.i]
        let start = timeline.starts[item.i]
        let width = item.width
        let end = start + bar.ticks
        let active = tick.map { $0 >= start && $0 < end } ?? false
        let local = active ? (tick ?? start) - start : -1
        let ground = active ? palette.playing : palette.paper
        if active {
            pen.rect(0, 0, width, row.height, ground, 9)
        }
        if let a, (b ?? a + bar.ticks) > start && a < end {
            let x = a <= start ? CGFloat.zero : item.grid.x(a - start)
            let stop = b.map { $0 < end ? item.grid.x($0 - start) : width } ?? width
            if b != nil || start <= a {
                pen.rect(x, 0, stop - x, row.height, palette.bright.opacity(0.14))
                pen.line(x, row.height - 2, stop, row.height - 2, palette.bright, 2.5)
                if a >= start { pen.line(x, 1, x, row.height - 1, palette.blue, 2) }
                if let b, b <= end { pen.line(stop, 1, stop, row.height - 1, palette.blue, 2) }
            }
        }
        pen.text(String(bar.number), 11, 15, 11, active ? palette.blue : ink.opacity(0.59), .semibold, width: 20)
        if bar.pass > 1 || !bar.ending.isEmpty {
            let pass = bar.ending.isEmpty ? "×\(bar.pass)" : "\(bar.ending)."
            pen.text(pass, 11, 28, 9, palette.blue, .semibold, width: 21)
        }
        if bar.repeatStart || bar.repeatEnd {
            let minY = options.simple ? row.melodyY - 10 : row.tabY
            let maxY = options.simple ? row.melodyY + 10 : row.string(row.strings)
            for isStart in [true, false] where isStart ? bar.repeatStart : bar.repeatEnd {
                let x: CGFloat = isStart ? 0 : width
                let dir: CGFloat = isStart ? 1 : -1
                pen.line(x + dir, minY, x + dir, maxY, ink, 2.4)
                pen.line(x + dir * 4, minY, x + dir * 4, maxY, ink, 0.9)
                for dy: CGFloat in [-4, 4] { pen.dot(x + dir * 8, (minY + maxY) / 2 + dy, 1.7, ink) }
            }
        }
        if item.i > 0 {
            let previous = timeline.bars[item.i - 1]
            var changes = [String]()
            if bar.meter != previous.meter && row.bars.first?.i != item.i { changes.append(bar.meter) }
            if bar.key != nil && bar.key != previous.key { changes.append("1=" + (bar.key ?? "")) }
            if bar.bpm != previous.bpm { changes.append("♩\(Int(bar.bpm))") }
            pen.text(
                changes.joined(separator: " "), width - 6, 11, 10, palette.blue, .semibold, anchor: .trailing,
                width: width * 0.4)
        }
        if options.simple || options.chords {
            let chords = bar.tab.filter { !$0.c.isEmpty }
            for (j, event) in chords.enumerated() {
                let x = item.grid.x(event.t)
                let selected = harmony == start + event.t
                let room = j + 1 < chords.count ? item.grid.x(chords[j + 1].t) - x - 1 : width - x + 7
                let labelWidth = min(room, max(18, CGFloat(event.c.count) * 10 + 6))
                if selected { pen.rect(x - 9, 2, labelWidth + 1, 25, palette.blue, 6) }
                pen.text(
                    event.c, x - 6, 14, 17, selected ? palette.paper : ink, .bold, design: .serif, anchor: .leading,
                    width: labelWidth - 3)
            }
        }
        if active {
            let x = item.grid.x(local)
            pen.line(x, 29, x, row.height - 2, palette.bright.opacity(0.22), 5.5)
            pen.line(x, 29, x, row.height - 2, palette.blue.opacity(0.48), 1.25)
            pen.dot(x, 30, 3, palette.bright)
        }
        if !options.simple { drawTab(pen, item, bar, local, ground) }
        if numbers || row.words { drawMelody(pen, item, bar, local) }
    }

    static func newPlucks(_ attacks: [Attack]) -> [Int] {
        var strings = Set<Int>()
        for e in attacks where !e.arp && e.brush.isEmpty {
            for n in e.notes where n.s > 0 && n.f >= 0 && !n.from && !n.dead && n.dest.isEmpty {
                strings.insert(n.s)
            }
        }
        return strings.sorted()
    }

    private func depth(_ d: Int, _ tri: Bool) -> Int {
        let duration = tri ? d * 3 / 2 : d
        switch duration {
        case ..<240: return 3
        case ..<480: return 2
        case ..<960: return 1
        default: return 0
        }
    }

    private func drawTab(_ pen: NotationInk, _ item: NotationBar, _ bar: Bar, _ local: Int, _ ground: Color) {
        let bottom = row.string(row.strings)
        for s in 1...row.strings {
            let y = row.string(s)
            pen.line(0, y, item.width, y, ink.opacity(0.65), s == 1 || s == row.strings ? 1.0 : 0.8)
        }
        let final = item.i == timeline.bars.count - 1
        pen.line(item.width - 1, row.tabY, item.width - 1, bottom, ink, final ? 3.3 : 1.05)
        if final { pen.line(item.width - 6, row.tabY, item.width - 6, bottom, ink, 1.2) }

        let events = bar.tab.filter { $0.special != "chord" }.sorted { $0.t < $1.t }
        let groups = Dictionary(grouping: events, by: \.t)
        for (t, simultaneous) in groups {
            let x = item.grid.x(t)
            let strings = Self.newPlucks(simultaneous).filter { $0 <= row.strings }
            for (s1, s2) in zip(strings, strings.dropFirst()) {
                pen.line(x, row.string(s1) + 4.7, x, row.string(s2) - 4.7, ink, 1.2)
            }
        }
        for (j, e) in events.enumerated() {
            let x = item.grid.x(e.t)
            let active = e.t <= local && local < e.t + e.d
            let prev = j > 0 ? events[j - 1] : nil
            let next = j + 1 < events.count ? events[j + 1] : nil
            let notes = e.notes.filter { (1...row.strings).contains($0.s) && ($0.f >= 0 || $0.dead) }
            let hitBottom = row.string(notes.map(\.s).max() ?? 4)
            let hitTop = row.string(notes.map(\.s).min() ?? 1)
            if !notes.isEmpty || !e.special.isEmpty {
                if e.d < 4 * ppq {
                    pen.line(x, hitBottom + 6, x, row.stem, ink.opacity(0.93), 1.14)
                    if e.d >= 2 * ppq { pen.rect(x - 2, row.stem - 5, 4, 3, ground) }
                }
                if [180, 360, 720, 1440, 2880].contains(e.d) { pen.dot(x + 5, row.stem - 4, 1.5, ink) }
                let levels = depth(e.d, e.tri)
                for level in 0..<levels {
                    let y = row.stem - CGFloat(level) * 5
                    let left =
                        prev.map { $0.t / ppq == e.t / ppq && depth($0.d, $0.tri) > level && !$0.notes.isEmpty }
                        ?? false
                    if let next, next.t / ppq == e.t / ppq, depth(next.d, next.tri) > level, !next.notes.isEmpty {
                        pen.line(x, y, item.grid.x(next.t), y, ink, level == 0 ? 3 : 2.3)
                    } else if !left {
                        let sign: CGFloat = e.t % ppq < ppq / 2 ? 1 : -1
                        pen.line(x, y, x + sign * 6, y, ink, 2.4)
                    }
                }
            }
            if notes.isEmpty {
                let symbol: String
                if !e.notes.isEmpty {
                    symbol = "?"
                } else if e.special == "tap" {
                    symbol = "◆"
                } else if e.special == "slap" {
                    symbol = "×"
                } else {
                    symbol = ""
                }
                let y = row.tabY + (bottom - row.tabY) / 2
                pen.rect(x - 7, y - 13, 14, 26, ground)
                let color = active ? palette.blue : ink
                if symbol.isEmpty { rest(pen, x, y, e.d, color) } else { pen.text(symbol, x, y, 18, color, .bold) }
                continue
            }
            if !e.brush.isEmpty {
                let up = e.brush == "up"
                pen.arrow(
                    CGPoint(x: x - 10, y: up ? hitTop - 2 : hitBottom + 2),
                    CGPoint(x: x - 10, y: up ? hitBottom + 2 : hitTop - 2),
                    color: ink, width: 1.35)
            } else if e.arp {
                var y = hitTop
                while y < hitBottom - 2 {
                    pen.line(x - 12, y, x - 9, y + 3, ink, 1.25)
                    pen.line(x - 9, y + 3, x - 12, y + 6, ink, 1.25)
                    y += 6
                }
                pen.arrow(CGPoint(x: x - 12, y: hitTop + 1), CGPoint(x: x - 12, y: hitTop - 5), color: ink, width: 1.35)
            }
            for n in notes {
                let y = row.string(n.s)
                if n.from {
                    let origin = events.prefix(j).last { event in
                        event.notes.contains { $0.to && $0.f == n.f && $0.s == n.s }
                    }
                    pen.arc(origin.map { item.grid.x($0.t) } ?? 0, x, y - 7, 5, ink)
                }
                if n.to
                    && !events.dropFirst(j + 1).contains(where: { e in
                        e.notes.contains { $0.from && $0.s == n.s && $0.f == n.f }
                    })
                {
                    pen.arc(x, item.width - 1, y - 7, 5, ink)
                }
                let recent = active && !n.from && !n.dead
                let width: CGFloat = n.f > 9 || n.from ? 17 : 11
                let backing = recent ? palette.gold : ground
                pen.rect(x - width / 2, y - 5.7, width, 11.4, backing, 3.2)
                let color = recent ? palette.highlightInk : n.from ? ink.opacity(0.64) : ink
                if n.harmonic { pen.diamond(x, y, 7, color: color, fill: backing) }
                let label = n.dead ? "×" : n.from ? "(\(n.f))" : "\(n.f)"
                pen.text(label, x, y, n.harmonic || n.from ? 9 : 12.2, color, .semibold, design: .rounded, width: width)
                let code = n.tech.isEmpty ? e.hopo : n.tech
                if !code.isEmpty {
                    let following =
                        next ?? (item.i + 1 < timeline.bars.count ? timeline.bars[item.i + 1].tab.first : nil)
                    if let target = following?.notes.first(where: { $0.s == n.s && $0.f != n.f }) {
                        let x2 = next.map { item.grid.x($0.t) } ?? item.width
                        if code == "S" {
                            let sign: CGFloat = n.f < target.f ? 1 : -1
                            pen.line(x + 5, y + 4 * sign, x2 - 5, y - 4 * sign, ink, 1.5)
                        } else {
                            pen.arc(x, x2, y - 6.5, 6, ink)
                        }
                        pen.text(code, (x + x2) / 2, row.tabY - 14, 10, palette.blue, .semibold, design: .serif)
                    }
                } else if let effect = n.effects.first {
                    pen.text(effect, x, row.tabY - 13, 9, palette.blue, .medium, width: 26)
                }
            }
            if e.tri, j + 2 < events.count, events[j + 2].tri, events[j + 2].t / ppq == e.t / ppq {
                triplet(pen, x, item.grid.x(events[j + 2].t), row.stem + 10)
            }
        }
    }

    private func rest(_ pen: NotationInk, _ x: CGFloat, _ y: CGFloat, _ d: Int, _ color: Color) {
        if d >= 2 * ppq {
            pen.rect(x - 5, y + (d >= ppq * 4 ? -5 : 0), 10, 4, color)
            return
        }
        if d >= ppq {
            pen.line(x - 2, y - 10, x + 3, y - 4, color, 2)
            pen.line(x + 3, y - 4, x - 2, y, color, 2)
            pen.line(x - 2, y, x + 3, y + 6, color, 2)
            pen.arc(x - 3, x + 3, y + 6, 2, color, 2)
            pen.line(x - 3, y + 6, x, y + 10, color, 2)
        } else {
            pen.line(x + 3, y - 7, x - 1, y + 9, color, 1.25)
            for i in 0..<depth(d, false) {
                let offset = CGFloat(i)
                pen.dot(x - 2 - offset, y - 6 + 5 * offset, 2, color)
                pen.line(x - 2 - offset, y - 5 + 5 * offset, x + 3 - offset, y - 6 + 5 * offset, color, 1.15)
            }
        }
    }

    private func triplet(_ pen: NotationInk, _ x: CGFloat, _ end: CGFloat, _ y: CGFloat) {
        let center = (x + end) / 2
        pen.line(x, y, center - 6, y, ink)
        pen.line(center + 6, y, end, y, ink)
        pen.line(x, y, x, y + 3, ink)
        pen.line(end, y, end, y + 3, ink)
        pen.text("3", center, y, 11, ink, .semibold, design: .serif)
    }

    private func drawMelody(_ pen: NotationInk, _ item: NotationBar, _ bar: Bar, _ local: Int) {
        let y = row.melodyY
        if numbers {
            pen.line(item.width - 1, y - 11, item.width - 1, y + 10, ink, item.i == timeline.bars.count - 1 ? 2.9 : 1)
        }
        let mel = bar.mel
        var sung = mel.lastIndex { $0.t <= local && local < $0.t + $0.d }
        while let k = sung, k > 0, mel[k].from || mel[k].slurFrom { sung = k - 1 }
        for (j, m) in mel.enumerated() {
            let x = item.grid.x(m.t)
            let prev = j > 0 ? mel[j - 1] : nil
            let next = j + 1 < mel.count ? mel[j + 1] : nil
            let x0 = prev.map { item.grid.x($0.t) } ?? 0
            let x2 = next.map { item.grid.x($0.t) } ?? item.width
            let current = local >= m.t && local < m.t + m.d
            let color = current ? palette.blue : ink
            if row.words && !m.w.isEmpty {
                let word = m.w.trimmingCharacters(in: CharacterSet(charactersIn: "，。？！、；,;!?"))
                let room = min(
                    prev?.w.isEmpty == false ? x - x0 : (x - x0) * 2, next?.w.isEmpty == false ? x2 - x : (x2 - x) * 2)
                pen.text(
                    word, x, row.lyricY, 15, j == sung ? palette.blue : ink.opacity(0.88), j == sung ? .bold : .regular,
                    width: max(8, room - 1))
            }
            if !numbers { continue }
            let depth = depth(m.d, m.tri)
            let p = m.p.replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭")
            if let accidental = p.first, "♯♭♮".contains(accidental) {
                pen.text(String(accidental), x - 9, y - 3, 12, color, .semibold)
                pen.text(String(p.dropFirst()), x, y, 18, color, .semibold, design: .serif)
            } else {
                pen.text(p, x, y, 18, color, current ? .bold : .semibold, design: .serif)
            }
            if current { pen.rect(x - 7, y + 10 + CGFloat(depth) * 3, 14, 2, palette.bright, 1) }
            for i in 0..<min(4, abs(m.oct)) {
                let yDot = m.oct > 0 ? y - 12 - CGFloat(i) * 4 : y + 13 + CGFloat(depth + i) * 3.4
                pen.dot(x, yDot, 1.35, color)
            }
            if [180, 360, 720, 1440, 2880].contains(m.d) { pen.dot(x + 7.5, y + 1, 1.5, color) }
            for level in 0..<depth {
                let left = prev.map { $0.t / ppq == m.t / ppq && self.depth($0.d, $0.tri) > level } ?? false
                let right = next.map { $0.t / ppq == m.t / ppq && self.depth($0.d, $0.tri) > level } ?? false
                let yy = y + 9 + CGFloat(level) * 3.25
                pen.line(left ? (x + x0) / 2 : x - 5.8, yy, right ? (x + x2) / 2 : x + 5.8, yy, color, 1.05)
            }
            if m.from || m.slurFrom {
                pen.arc(x0, x, y - ((prev?.oct ?? 0) > 0 || m.oct > 0 ? 16 : 11), 5.4, color)
            }
            if next == nil && (m.to || m.slurTo) { pen.arc(x, item.width, y - (m.oct > 0 ? 16 : 11), 5.4, color) }
            if m.tri, j + 2 < mel.count, mel[j + 2].tri, mel[j + 2].t / ppq == m.t / ppq {
                triplet(pen, x, item.grid.x(mel[j + 2].t), y - 26)
            }
            if m.d >= ppq * 2 {
                for at in stride(from: m.t + ppq, through: m.t + m.d - ppq, by: ppq) {
                    let mid = item.grid.x(at)
                    pen.line(mid - 5, y, mid + 5, y, color, 1.4)
                }
            }
        }
    }
}
