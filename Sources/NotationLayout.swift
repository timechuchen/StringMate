import SwiftUI

private typealias NotationState<T> = SwiftUI.State<T>

/// A shared time-to-x transform. Interior positions are interpolated rather than quantised to onsets.
struct BeatGrid {
    let ticks: [Int]
    let points: [CGFloat]

    init(_ bar: Bar, width: CGFloat, simple: Bool) {
        let length = max(1, bar.ticks)
        var positions: Set<Int> = [0, length]
        for note in bar.tab where !simple || !note.c.isEmpty { positions.insert(note.t) }
        for m in bar.mel {
            positions.insert(m.t)
            for t in stride(from: m.t + ppq, to: min(length, m.t + m.d), by: ppq) { positions.insert(t) }
        }
        for t in stride(from: 0, to: length, by: ppq) { positions.insert(t) }
        let times = positions.filter { $0 >= 0 && $0 <= length }.sorted()
        ticks = times
        let left: CGFloat = !simple && (bar.tab.first?.arp == true || bar.tab.first?.brush.isEmpty == false) ? 35 : 29
        let span = max(1, width - left - 8)
        let weights = zip(times, times.dropFirst()).map { CGFloat(pow(Double($1 - $0), 0.67)) }
        let minimum = min(16, span / CGFloat(weights.count))
        let factor = max(0, span - minimum * CGFloat(weights.count)) / max(1, weights.reduce(0, +))
        var values: [CGFloat] = [left]
        for weight in weights { values.append(values[values.count - 1] + minimum + weight * factor) }
        points = values
    }

    func x(_ t: Int) -> CGFloat {
        var lo = 0
        var hi = ticks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ticks[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return points[0] }
        if lo == ticks.count { return points[lo - 1] }
        let progress = CGFloat(t - ticks[lo - 1]) / CGFloat(ticks[lo] - ticks[lo - 1])
        return points[lo - 1] + progress * (points[lo] - points[lo - 1])
    }
}

struct NotationBar {
    let i: Int
    let x: CGFloat
    let width: CGFloat
    let grid: BeatGrid
}

struct NotationRow: Identifiable {
    let id: Int
    let bars: [NotationBar]
    let scale: CGFloat
    let line: CGFloat
    let strings: Int
    let melodyY: CGFloat
    let words: Bool
    let stem: CGFloat
    let height: CGFloat
    var tabY: CGFloat { 47 }
    var lyricY: CGFloat { melodyY + 32 }
    func string(_ s: Int) -> CGFloat { tabY + CGFloat(s - 1) * line }
}

final class NotationLayout {
    let rows: [NotationRow]
    let rowIndex: [Int]
    let harmonies: [Int]
    let pageStarts: [Int]
    let trailingSpace: CGFloat
    private static let layouts: NSCache<NSString, NotationLayout> = {
        let c = NSCache<NSString, NotationLayout>()
        c.countLimit = 5
        return c
    }()

    static func clearCache() { layouts.removeAllObjects() }

    static func make(_ t: Timeline, width: CGFloat, options o: PaperOptions, height: CGFloat = 0) -> NotationLayout {
        let key =
            "\(t.id)/\(Int(width))/\(Int(height))/\(o.simple)/\(o.columns)/\(o.size)/\(o.numbers)/\(o.lyrics)/\(o.spacing)/\(o.pageTurn)"
            as NSString
        if let existing = layouts.object(forKey: key) { return existing }
        let result = NotationLayout(t, width: width, options: o, height: height)
        layouts.setObject(result, forKey: key)
        return result
    }

    func harmony(at tick: Int) -> Int? {
        var lo = 0
        var hi = harmonies.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if harmonies[mid] <= tick { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? harmonies[lo - 1] : nil
    }

    init(_ timeline: Timeline, width: CGFloat, options o: PaperOptions, height viewport: CGFloat = 0) {
        var lines = [NotationRow]()
        var index = [Int]()
        var chordTicks = [Int]()
        let count = min(12, max(6, timeline.score.tracks[timeline.track].tuning.count))
        let requested = CGFloat(min(2, max(0.65, o.size)))
        let fit = viewport > 0 && viewport < 210 && !o.simple ? max(0.68, (viewport - 8) / 217) : 1
        let scale = requested * fit
        let header: CGFloat = 42
        let available = max(180, width / scale - header)
        let target =
            o.columns == 0 ? max(1, min(4, Int(available / (o.simple ? 208 : 245)))) : max(1, min(4, o.columns))
        var start = 0
        while start < timeline.bars.count {
            var minimums = [CGFloat]()
            for i in start..<min(start + target, timeline.bars.count) {
                let b = timeline.bars[i]
                let density = o.simple ? b.mel.count : max(b.tab.count, b.mel.count)
                let minimum = max(125, CGFloat(density) * (o.simple ? 18 : 15) + 38)
                if !minimums.isEmpty && minimums.reduce(0, +) + minimum > available { break }
                minimums.append(minimum)
            }
            let end = start + minimums.count
            let slice = timeline.bars[start..<end]
            let hasWords = o.lyrics && slice.contains { $0.mel.contains { !$0.w.isEmpty } }
            let hasTri = slice.contains { b in
                b.mel.contains(where: \.tri) || (!o.simple && b.tab.contains(where: \.tri))
            }
            let bottom = 47 + CGFloat(count - 1) * 13
            let stem = bottom + 25
            let melodyY: CGFloat = (o.simple ? 53 : stem + 32) + (hasTri ? 15 : 0)
            let height = o.simple || o.numbers || hasWords ? melodyY + (hasWords ? 47 : 25) : stem + (hasTri ? 22 : 10)
            let minTotal = minimums.reduce(0, +)
            let localScale = min(scale, width / (header + minTotal))
            // Let a final partial line retain the previous measures' natural width.
            let columns = end == timeline.bars.count && minimums.count < target ? target : minimums.count
            let idealWidth = (width / max(0.1, localScale) - header) / CGFloat(columns)
            let total = max(minTotal, CGFloat(minimums.count) * idealWidth)
            let extra = (total - minTotal) / CGFloat(minimums.count)
            var bars = [NotationBar]()
            var x = header
            for i in start..<end {
                let b = timeline.bars[i]
                let w = minimums[i - start] + extra
                let grid = BeatGrid(b, width: w, simple: o.simple)
                bars.append(NotationBar(i: i, x: x, width: w, grid: grid))
                for a in b.tab where !a.c.isEmpty { chordTicks.append(timeline.starts[i] + a.t) }
                index.append(lines.count)
                x += w
            }
            lines.append(
                NotationRow(
                    id: lines.count, bars: bars, scale: localScale, line: 13,
                    strings: count, melodyY: melodyY, words: hasWords, stem: stem, height: height))
            start = end
        }
        rows = lines
        rowIndex = index
        harmonies = chordTicks.sorted()
        // A page is a maximal group of fully visible systems, including real
        // differences in text, lyrics and triplet spacing. No measure is split.
        let body = max(1, viewport - 12)
        var page = 0
        var used: CGFloat = 0
        var starts = [Int]()
        for row in lines {
            let rowHeight = row.height * row.scale
            let gap = used == 0 ? 0 : CGFloat(max(0, o.spacing))
            if used > 0 && used + gap + rowHeight > body {
                page = row.id
                used = rowHeight
            } else {
                used += gap + rowHeight
            }
            starts.append(page)
        }
        pageStarts = starts
        trailingSpace = o.pageTurn ? max(0, body - used) : 0
    }
}

struct ScorePaper: View {
    static func clearCaches() {
        NotationLayout.clearCache()
        HandAnalysis.clearCache()
        HandTeaching.clearCache()
    }
    let timeline: Timeline
    var tick: Int
    @Binding var options: PaperOptions
    var a: Int?
    var b: Int?
    var highlight = Color(red: 1, green: 0.72, blue: 0.3)
    let onSeek: (Int) -> Void
    let onHand: (Int) -> Void
    @NotationState private var manual = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let palette = ScorePalette(dark: scheme == .dark, highlight: highlight)
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width < 460 ? 5 : 14
            let width = max(160, geo.size.width - margin * 2)
            let layout = NotationLayout.make(timeline, width: width, options: options, height: geo.size.height)
            let active = timeline.index(tick)
            let row = layout.rowIndex.indices.contains(active) ? layout.rowIndex[active] : 0
            let target = options.pageTurn && layout.pageStarts.indices.contains(row) ? layout.pageStarts[row] : row
            let harmony = layout.harmony(at: tick)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: CGFloat(max(0, options.spacing))) {
                        ForEach(layout.rows) { line in
                            NotationLine(
                                timeline: timeline, row: line, options: options,
                                tick: line.id == row ? tick : nil, harmony: harmony, a: a, b: b,
                                palette: palette,
                                onSeek: { position in
                                    manual = false
                                    onSeek(position)
                                }, onHand: onHand,
                                togglePage: {
                                    options.pageTurn.toggle()
                                    options.follow = true
                                }
                            )
                            .equatable()
                            .frame(width: width, height: line.height * line.scale)
                            .id(line.id)
                        }
                    }
                    .padding(.horizontal, margin).padding(.top, 6).padding(.bottom, 6 + layout.trailingSpace)
                }
                .background(palette.paper)
                #if os(macOS)
                    .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification))
                    { event in
                        guard let view = event.object as? NSScrollView,
                            view.window?.isKeyWindow == true,
                            abs(view.frame.width - geo.size.width) < 2,
                            abs(view.frame.height - geo.size.height) < 2
                        else { return }
                        manual = true
                    }
                #endif
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10).onChanged { value in
                        if abs(value.translation.height) > 8 { manual = true }
                    }
                )
                .simultaneousGesture(
                    MagnifyGesture().onEnded { value in
                        options.size = max(0.75, min(1.6, options.size * value.magnification))
                    }
                )
                .overlay(alignment: .bottomTrailing) {
                    if manual || !options.follow {
                        Button {
                            manual = false
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                proxy.scrollTo(target, anchor: .top)
                            }
                        } label: {
                            Label("回到当前", systemImage: "scope")
                                .font(.callout.weight(.semibold)).foregroundStyle(palette.blue)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(.regularMaterial, in: Capsule()).shadow(
                                    color: .black.opacity(0.1), radius: 5)
                        }.buttonStyle(.plain).padding(12)
                    }
                }
                .onChange(of: target) { _, new in
                    if !manual && options.follow {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.21)) {
                            proxy.scrollTo(new, anchor: .top)
                        }
                    }
                }
                .onChange(of: options.follow) { _, value in
                    if value {
                        manual = false
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
                .task(id: ObjectIdentifier(layout)) {
                    manual = false
                    await Task.yield()
                    if !Task.isCancelled { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
    }
}

private struct NotationLine: View, Equatable {
    let timeline: Timeline
    let row: NotationRow
    let options: PaperOptions
    let tick: Int?
    let harmony: Int?
    let a, b: Int?
    let palette: ScorePalette
    let onSeek, onHand: (Int) -> Void
    let togglePage: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tick == rhs.tick && lhs.row.id == rhs.row.id && lhs.row.scale == rhs.row.scale
            && lhs.row.bars.last?.width == rhs.row.bars.last?.width
            && lhs.harmony == rhs.harmony && lhs.timeline.id == rhs.timeline.id && lhs.options == rhs.options
            && lhs.palette.dark == rhs.palette.dark && lhs.palette.gold == rhs.palette.gold && lhs.a == rhs.a
            && lhs.b == rhs.b
    }

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: row.scale, y: row.scale)
            let painter = ScorePainter(
                timeline: timeline, row: row, options: options, tick: tick, harmony: harmony, a: a, b: b,
                palette: palette)
            painter.draw(context)
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                Color.clear.frame(width: (row.bars.first?.x ?? 0) * row.scale).allowsHitTesting(false)
                ForEach(row.bars, id: \.i) { bar in
                    let measure = timeline.bars[bar.i]
                    let start = timeline.starts[bar.i]
                    Rectangle().fill(.clear)
                        .frame(width: bar.width * row.scale, height: row.height * row.scale)
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { point in
                            onSeek(start + selectedTick(point, bar: bar, measure: measure))
                        }
                        .contextMenu {
                            Button("从第 \(measure.number) 小节开始") { onSeek(start) }
                            Button("练习这个手型") { onHand(start) }
                            Button(options.pageTurn ? "改为逐行滚谱" : "改为整页翻谱", action: togglePage)
                            ForEach(measure.tab.indices, id: \.self) { index in
                                let e = measure.tab[index]
                                if !e.c.isEmpty {
                                    Button("练习 \(e.c) · 第 \(e.t / ppq + 1) 拍") { onHand(start + e.t) }
                                }
                            }
                        }
                        .accessibilityElement()
                        .accessibilityLabel(
                            "第 \(measure.number) 小节，第 \(measure.pass) 遍，\(measure.tab.map(\.c).filter { !$0.isEmpty }.joined(separator: " "))，\(measure.mel.map(\.w).joined())"
                        )
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onSeek(start) }
                        .accessibilityAction(named: "练习手型") { onHand(start) }
                }
            }
        }
    }

    private func selectedTick(_ point: CGPoint, bar: NotationBar, measure: Bar) -> Int {
        let x = point.x / row.scale
        let y = point.y / row.scale
        if x < 17 { return 0 }
        let marks: [Int]
        if y < 31 && (options.simple || options.chords) {
            marks = measure.tab.filter { !$0.c.isEmpty }.map(\.t)
        } else if row.words && y >= row.lyricY - 13 {
            marks = measure.mel.filter { !$0.w.isEmpty }.map(\.t)
        } else if options.simple || options.numbers && y >= row.melodyY - 18 {
            marks = measure.mel.map(\.t)
        } else {
            marks = measure.tab.filter { $0.special != "chord" }.map(\.t)
        }
        let target = marks.min { abs(bar.grid.x($0) - x) < abs(bar.grid.x($1) - x) } ?? 0
        return abs(bar.grid.x(target) - x) < (y < 31 ? 27 : 17) ? target : 0
    }
}
