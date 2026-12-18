import SwiftUI
import simd

/// Compile together with Model, Timeline, Database, Notation* and Hand* from Sources.
@main struct NotationTests {
    @MainActor static func main() throws {
        let catalog = try Database.bundled()
        var checks = 0
        var attacks = 0
        var solved = 0
        var candidates = 0
        for score in catalog {
            for practice in [false, true] {
                let line = Timeline(score: score, short: practice)
                for (i, bar) in line.bars.enumerated() {
                    for hit in bar.tab {
                        let tick = line.starts[i] + hit.t
                        let hand = HandAnalysis.shape(line, tick: tick, options: HandOptions())
                        for note in hit.notes where !note.dead && note.s > 0 && note.f >= 0 {
                            precondition(
                                hand.points.contains { $0.tone.s == note.s && $0.tone.f == note.f },
                                "\(score.title) bar \(bar.number) tick \(hit.t)")
                        }
                        precondition(hand.plucked.allSatisfy { !$0.from && !$0.dead && $0.dest.isEmpty })
                        precondition((hand.next ?? line.total) > tick)
                        if hand.tick == tick && hand.points.contains(where: { $0.tone.f > 0 }) {
                            candidates += 1
                            let capo = score.tracks[line.track].capo
                            if let pose = HandTeaching.solve(hand, capo: capo) {
                                solved += 1
                                for finger in pose.fingers {
                                    let note = hand.points.first { $0.finger == finger.number }!.tone
                                    let tip = finger.points[3]
                                    precondition(abs(tip.y - Double(note.s - 1) * HandTeaching.pitch) < 0.001)
                                    precondition(
                                        tip.x > HandTeaching.wire(note.f + capo - 1)
                                            && tip.x < HandTeaching.wire(note.f + capo))
                                    for j in 0..<3 {
                                        let actual = simd_distance(finger.points[j], finger.points[j + 1])
                                        precondition(abs(actual - HandTeaching.lengths[finger.number - 1][j]) < 0.001)
                                    }
                                }
                            }
                        }
                        attacks += 1
                    }
                }
                for width: CGFloat in [310, 740, 1100] {
                    for simple in [false, true] {
                        let o = PaperOptions(simple: simple)
                        let layout = NotationLayout(line, width: width, options: o)
                        precondition(layout.rows.flatMap(\.bars).map(\.i) == Array(line.bars.indices))
                        for row in layout.rows {
                            let last = row.bars.last!
                            precondition((last.x + last.width) * row.scale <= width + 0.01)
                            precondition(row.bars.count <= 4)
                            if simple { precondition(!row.words && row.height <= 98) }
                            for item in row.bars {
                                let grid = item.grid
                                precondition(zip(grid.points, grid.points.dropFirst()).allSatisfy { $0 < $1 })
                                let bar = line.bars[item.i]
                                for t in bar.tab.filter({ !$0.c.isEmpty }).map(\.t) + bar.mel.map(\.t) {
                                    precondition(grid.ticks.contains(t) && grid.x(t).isFinite)
                                }
                                checks += 1
                            }
                        }
                    }
                }
            }
        }
        print("Validated \(attacks) hand frames and \(checks) measures for \(catalog.count) scores")
        print("3D solutions \(solved), 2D fallback \(candidates-solved) of \(candidates) fretted shape starts")
        let anh = Timeline(score: catalog.first { $0.title == "安和桥" }!)
        let grip = HandAnalysis.shape(anh, tick: anh.starts[17], options: HandOptions())
        precondition(grip.points.allSatisfy { $0.tone.f == 7 })
        let d = anh.bars[12].tab.filter { $0.t == 1920 }
        precondition(ScorePainter.newPlucks(d) == [6])
        let iron = Timeline(score: catalog.first { $0.title == "铁血丹心" }!)
        precondition(ScorePainter.newPlucks([iron.bars[16].tab[0]]) == [1, 6])
        precondition(ScorePainter.newPlucks([iron.bars[16].tab[1]]).isEmpty)
        let beyond = Timeline(score: catalog.first { $0.title == "真的爱你" }!)
        checkTransitions(Timeline(score: catalog.first { $0.title == "美丽的神话" }!), beyond: beyond)
        try checkPageTurns(beyond)
        let flower = Timeline(score: catalog.first { $0.title == "军中绿花" }!)
        let barre = HandAnalysis.shape(flower, tick: flower.starts[4], options: HandOptions())
        let loop = HandTransition(from: barre, to: barre, at: flower.starts[4] + ppq)
        precondition(!loop.uncertain && loop.changes.count == 1)
        precondition(loop.changes[0].action == .keep && loop.changes[0].to == "1–3弦5品")
        var blocked = barre
        blocked.attack.notes = []
        blocked.points[blocked.points.firstIndex { $0.tone.s == 2 }!].tone.f = 0
        precondition(HandTransition(from: blocked, to: barre, at: flower.starts[4] + ppq).uncertain)
        let am = HandAnalysis.shape(flower, tick: flower.starts[1] + 480, options: HandOptions())
        precondition(
            am.points.filter { $0.tone.f > 0 }.map { [$0.tone.s, $0.tone.f, $0.finger] } == [
                [2, 1, 1], [3, 2, 3], [4, 2, 2],
            ])
        precondition(HandTeaching.solve(am, capo: 0) != nil)
        var impossible = am
        for i in impossible.points.indices where impossible.points[i].tone.f > 0 { impossible.points[i].finger = 1 }
        precondition(HandTeaching.solve(impossible, capo: 0) == nil)
        precondition(HandTransition(from: impossible, to: am, at: flower.starts[2]).uncertain)
        var options = HandOptions()
        options.teaching = true
        options.opacity = 0.53
        options.currentColor = .green
        options.nextColor = .yellow
        let decoded = try JSONDecoder().decode(HandOptions.self, from: JSONEncoder().encode(options))
        precondition(decoded == options && !decoded.showChanges)
        let legacy = try JSONDecoder().decode(HandOptions.self, from: JSONEncoder().encode(HandOptions()))
        precondition(legacy.chordChanges == nil && legacy.showChanges)
        options.showChanges = true
        let toggled = try JSONDecoder().decode(HandOptions.self, from: JSONEncoder().encode(options))
        precondition(toggled.showChanges && toggled.teaching == true)
        let hold = HandAnalysis.shape(beyond, tick: beyond.starts[41] + 1920, options: HandOptions())
        precondition(hold.plucked.isEmpty)
        let tone = hold.points.first { $0.tone.s == 2 && $0.tone.f == 3 }!
        var custom = HandOptions()
        custom.fingers[tone.id] = 4
        let changed = HandAnalysis.shape(beyond, tick: beyond.starts[41] + 2100, options: custom)
        precondition(changed.points.first { $0.id == tone.id }?.finger == 4)
        let other = HandAnalysis.shape(beyond, tick: beyond.starts[18] + 2100, options: custom)
        precondition(other.points.allSatisfy { $0.id != tone.id })
        #if os(macOS)
            if let directory = ProcessInfo.processInfo.environment["NOTATION_SNAPSHOTS"] {
                try snapshot(beyond, index: 41, width: 1080, name: "beyond", directory: directory)
                try snapshot(iron, index: 16, width: 388, name: "iron", directory: directory)
                try snapshot(anh, index: 17, width: 830, name: "anh", directory: directory, dark: true)
                try snapshot(flower, index: 1, width: 760, name: "teaching", directory: directory, teaching: true)
            }
        #endif
    }

    private static func checkTransitions(_ myth: Timeline, beyond: Timeline) {
        let start = myth.starts[7]
        let c = HandAnalysis.shape(myth, tick: start, options: HandOptions())
        let change = c.nextChord!
        let d = HandAnalysis.shape(myth, tick: change, options: HandOptions())
        precondition(c.name == "C" && d.name == "D" && change == start + 2 * ppq)
        let cd = HandTransition(from: c, to: d, at: change)
        precondition(!cd.uncertain && cd.changes.map(\.finger) == [1, 2, 3])
        precondition(cd.changes.allSatisfy { $0.action == .move })
        precondition(cd.changes.map(\.from) == ["2弦1品", "4弦2品", "5弦3品"])
        precondition(cd.changes.map(\.to) == ["3弦2品", "1弦2品", "2弦3品"])

        var options = HandOptions()
        options.fingers[d.points.first { $0.finger == 3 }!.id] = 4
        let custom = HandAnalysis.shape(myth, tick: change, options: options)
        let edited = HandTransition(from: c, to: custom, at: change, fretOffset: myth.score.tracks[myth.track].capo)
        precondition(edited.changes.map(\.action) == [.move, .move, .lift, .press])
        precondition(edited.changes[2].from == "5弦5品" && edited.changes[2].to.isEmpty)
        precondition(edited.changes[3].to == "2弦5品" && edited.changes[3].from.isEmpty)
        var unknown = custom
        unknown.points[unknown.points.firstIndex { $0.finger == 4 }!].finger = 0
        let ambiguous = HandTransition(from: c, to: unknown, at: change)
        precondition(ambiguous.uncertain && ambiguous.changes.isEmpty)
        var partial = d
        partial.attack.notes.append(Tone(s: 0, f: -1, midi: 65))
        precondition(HandTransition(from: c, to: partial, at: change).uncertain)

        var ornaments = c
        ornaments.attack.notes = []
        for i in ornaments.points.indices {
            switch ornaments.points[i].finger {
            case 1: ornaments.points[i].tone.harmonic = true
            case 2: ornaments.points[i].tone.dead = true
            case 3: ornaments.points[i].finger = 5
            default: break
            }
        }
        let thumb = HandTransition(from: ornaments, to: ornaments, at: change)
        precondition(thumb.changes.map(\.finger) == [5])

        // In bar two the pinky leaves string two and returns before G.
        let first = beyond.starts[1]
        let g = HandAnalysis.shape(beyond, tick: first + 2 * ppq, options: HandOptions())
        for offset in [0, 1680] {
            let current = HandAnalysis.shape(beyond, tick: first + offset, options: HandOptions())
            let transition = HandTransition(from: current, to: g, at: first + 2 * ppq)
            let pinky = transition.changes.first { $0.finger == 4 }
            precondition(pinky?.action == (offset == 0 ? .returnTo : .keep))
        }
    }

    @MainActor private static func checkPageTurns(_ line: Timeline) throws {
        let rehearsal = line.starts[41] + 2100
        var total = 0
        for (width, height) in [(CGFloat(385), CGFloat(440)), (800, 128), (1024, 522)] {
            for simple in [false, true] {
                var options = PaperOptions(simple: simple)
                options.pageTurn = true
                let right = try JSONDecoder().decode(PaperOptions.self, from: JSONEncoder().encode(options))
                precondition(right.pageTurn)
                let layout = NotationLayout.make(line, width: width, options: right, height: height)
                let focus = layout.rowIndex[line.index(rehearsal)]
                precondition(layout.rows[focus].bars.contains { $0.i == 41 })
                precondition(layout.harmony(at: rehearsal) == line.starts[41])
                for i in layout.rows.indices {
                    let page = layout.pageStarts[i]
                    precondition(page <= i && layout.pageStarts[page] == page)
                    let systems = layout.rows[page...i]
                    let h =
                        systems.reduce(0) { $0 + $1.height * $1.scale }
                        + CGFloat(systems.count - 1) * options.spacing
                    precondition(h <= height - 12 + 0.01 || i == page)
                    total += 1
                }
                ScorePaper.clearCaches()
                let remade = NotationLayout.make(line, width: width, options: right, height: height)
                precondition(remade !== layout && remade.pageStarts == layout.pageStarts)
            }
        }
        print("Page turns, mode position and cache rebuild verified for \(total) systems.")
    }

    #if os(macOS)
        @MainActor static func snapshot(
            _ line: Timeline, index: Int, width: CGFloat, name: String, directory: String, dark: Bool = false,
            teaching: Bool = false
        ) throws {
            let time = line.starts[index] + (teaching ? 0 : 1920)
            let palette = ScorePalette(dark: dark)
            let sheet = VStack(spacing: 14) {
                HandBoard(
                    timeline: line, tick: time, options: .constant(HandOptions(teaching: teaching)), onHand: { _ in }
                ).frame(height: teaching ? 212 : 149)
                ForEach([false, true], id: \.self) { simple in
                    let o = PaperOptions(simple: simple)
                    let layout = NotationLayout.make(line, width: width, options: o)
                    let row = layout.rows[layout.rowIndex[index]]
                    Canvas { canvas, _ in
                        canvas.scaleBy(x: row.scale, y: row.scale)
                        ScorePainter(
                            timeline: line, row: row, options: o, tick: time,
                            harmony: layout.harmonies.last { $0 <= time }, a: nil, b: nil, palette: palette
                        ).draw(canvas)
                    }.frame(width: width, height: row.height * row.scale)
                }
            }.frame(width: width).padding(10).background(palette.paper).environment(
                \.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 1.5
            guard let bitmap = renderer.cgImage else { throw MateError("No image") }
            let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])!
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    #endif
}
