import SwiftUI

private typealias HandState<T> = SwiftUI.State<T>

struct HandBoard: View {
    let timeline: Timeline
    let tick: Int
    @Binding var options: HandOptions
    var a: Int?
    var b: Int?
    var finalLap = false
    var targetTick: Int?
    var atTarget = false
    var onTransition: ((Int, Int) -> Void)?
    let onHand: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @HandState private var detail: HandPoint?

    private func shape(_ at: Int) -> HandShape {
        HandAnalysis.shape(timeline, tick: at, options: options)
    }

    /// Forecast across the actual A–B boundary, never across a discarded ending.
    private func future(_ target: Int?) -> (HandShape, Int)? {
        if let a, let b, a <= tick && tick < b, target == nil || (target ?? 0) >= b {
            return finalLap ? nil : (shape(a), b)
        }
        return target.map { (shape($0), $0) }
    }

    private func prediction(_ now: HandShape) -> HandShape? {
        if let targetTick { return options.forecast == 0 ? nil : shape(targetTick) }
        guard options.forecast != 0,
            let (future, at) = future(options.single ? now.nextAttack : now.next)
        else { return nil }
        let length =
            options.forecast < 0 ? timeline.bars[timeline.index(tick)].ticks : Int(options.forecast * Double(ppq))
        return at - tick <= length ? future : nil
    }

    var body: some View {
        let now = shape(tick)
        let destination = future(targetTick ?? now.nextChord ?? (now.name.isEmpty ? now.next : nil))
        let next = destination?.0
        let track = timeline.score.tracks[timeline.track]
        let strings = min(12, max(6, track.tuning.count))
        let palette = ScorePalette(dark: scheme == .dark, highlight: options.currentColor)
        let transition = comparison(now, destination, capo: track.capo)
        GeometryReader { geo in
            let width = geo.size.width
            let side = min(124, max(44, width * 0.143))
            let gap: CGFloat = width < 560 ? 4 : 10
            HStack(spacing: gap) {
                diagram(now, current: !atTarget, palette: palette, strings: strings, transition: transition)
                    .frame(width: side)
                if let transition, let (target, at) = destination {
                    HandChangeGuide(
                        transition: transition, palette: palette,
                        cue: targetTick == nil ? changeCue(at: at, name: target.name) : "\(now.name) → \(target.name)",
                        source: sourceText(now, target, capo: track.capo),
                        practice: onTransition.map { start in { start(now.attackTick, target.attackTick) } }
                    )
                } else {
                    fretboard(now, width: width, capo: track.capo, strings: strings, palette: palette)
                }
                diagram(next, current: atTarget, palette: palette, strings: strings, transition: transition)
                    .frame(width: side)
            }
            .frame(width: width, height: geo.size.height)
        }
        .popover(item: $detail) { point in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(point.fingerName).font(.headline)
                    Spacer()
                    Text(point.source).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(point.tone.s) 弦 · \(point.tone.f == 0 ? "空弦" : "第 \(point.tone.f) 品")").font(.title3.bold())
                Text(point.instruction)
                Text("预计保持 \(point.beats.formatted(.number.precision(.fractionLength(0...2)))) 拍")
                    .font(.callout).foregroundStyle(.secondary)
                Button("练习这个手型") {
                    detail = nil
                    onHand(now.tick)
                }.buttonStyle(.borderedProminent)
            }
            .frame(width: 195, alignment: .leading).padding(17).presentationCompactAdaptation(.popover)
        }
    }

    private func comparison(_ now: HandShape, _ next: (HandShape, Int)?, capo: Int) -> HandTransition? {
        guard onTransition != nil || (targetTick != nil && options.teaching != true),
            let (target, at) = next, !now.name.isEmpty, !target.name.isEmpty,
            !now.points.isEmpty, !target.points.isEmpty
        else { return nil }
        // A two-grip drill plays the shapes directly, skipping the intervening melody.
        let change = HandTransition(
            from: now, to: target, at: targetTick == nil ? at : now.attackTick, fretOffset: options.actual ? capo : 0)
        return change.uncertain || change.changes.isEmpty ? nil : change
    }

    private func sourceText(_ now: HandShape, _ target: HandShape, capo: Int) -> String {
        let points = (now.points + target.points).filter { $0.tone.f > 0 }
        let source =
            points.contains { $0.tone.inferred }
            ? "推算指法"
            : points.contains { $0.source == "个人用指" }
                ? "含个人用指"
                : points.contains { $0.source == "参考指法" } ? "参考指法" : "原谱指法"
        guard capo > 0 else { return source }
        return "\(source) · 夹 \(capo) 品 · \(options.actual ? "实际" : "相对")品位"
    }

    private func changeCue(at target: Int, name: String) -> String {
        if target == b { return "循环回到 \(name)" }
        let index = timeline.index(target)
        let bar = timeline.bars[index]
        let meter = bar.meter.split(separator: "/").compactMap { Int($0) }
        guard meter.count == 2, meter[1] > 0 else { return "换到 \(name)" }
        let unit = max(1, ppq * 4 / meter[1])
        let local = target - timeline.starts[index] + max(0, meter[0] * unit - bar.ticks)
        let measure = index == timeline.index(tick) ? "" : "第 \(bar.number) 小节"
        let beat = 1 + local / unit
        let offset = local % unit
        let subdivision = offset == 0 ? "" : offset * 2 == unit ? "后半" : "内"
        return "\(measure)第 \(beat) 拍\(subdivision)换 \(name)"
    }

    private func fretboard(_ now: HandShape, width: CGFloat, capo: Int, strings: Int, palette: ScorePalette)
        -> some View
    {
        let preview = prediction(now)
        let pose = options.teaching == true ? HandTeaching.solve(now, capo: capo) : nil
        return VStack(spacing: 3) {
            status(now, width: width, capo: capo, palette: palette, pose: pose)
                .frame(height: 18)
            GeometryReader { size in
                let neck = NeckGeometry(
                    size: size.size, options: options, shape: now, capo: capo, strings: strings,
                    teaching: pose != nil)
                board(neck, now, preview, palette, pose)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.16), lineWidth: 0.8)
                    .allowsHitTesting(false))
        }
    }

    @ViewBuilder private func diagram(
        _ currentShape: HandShape?, current: Bool, palette: ScorePalette, strings: Int, transition: HandTransition?
    ) -> some View {
        if let currentShape, !currentShape.points.isEmpty || !currentShape.name.isEmpty {
            let title = current ? "当前" : atTarget ? "起始和弦" : "下一和弦"
            Button {
                onHand(currentShape.tick)
            } label: {
                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    Text(currentShape.name.isEmpty ? "单音" : currentShape.name)
                        .font(.system(size: 19, weight: .bold, design: .serif)).lineLimit(1)
                        .minimumScaleFactor(0.58).foregroundStyle(current ? palette.blue : palette.ink)
                    Canvas { context, size in
                        let s = min(size.width / 96, size.height / 91)
                        context.translateBy(x: (size.width - s * 96) / 2, y: 0)
                        context.scaleBy(x: s, y: s)
                        let pen = NotationInk(canvas: context)
                        let fretted = currentShape.points.filter { $0.tone.f > 0 }
                        let high = fretted.map(\.tone.f).max() ?? 0
                        let first = high > 4 ? fretted.map(\.tone.f).min() ?? 1 : 1
                        let rows = max(4, high - first + 1)
                        let dx = 73 / CGFloat(strings - 1)
                        let dy = 64 / CGFloat(rows)
                        func x(_ string: Int) -> CGFloat {
                            17 + dx * CGFloat(options.mirror ? string - 1 : strings - string)
                        }
                        func y(_ fret: Int) -> CGFloat { 19 + dy * (CGFloat(fret - first) + 0.5) }
                        let faint = palette.ink.opacity(0.62)
                        if first > 1 { pen.text("\(first)", 7, y(first), 11, palette.blue, .bold, width: 15) }
                        for i in 0...rows {
                            let top = 19 + CGFloat(i) * dy
                            pen.line(17, top, 90, top, faint, i == 0 && first == 1 ? 2.7 : 1)
                        }
                        for s in 1...strings {
                            pen.line(x(s), 19, x(s), 83, faint, 0.95)
                            let note = currentShape.points.first { $0.tone.s == s }?.tone
                            if note == nil || note?.f == 0 {
                                pen.text(note == nil ? "×" : "○", x(s), 9, 13, palette.ink, .medium)
                            }
                        }
                        func fill(_ finger: Int) -> Color {
                            if let change = transition?.changes.first(where: { $0.finger == finger }) {
                                return change.action.color(palette)
                            }
                            return current ? palette.blue : palette.ink.opacity(0.83)
                        }
                        let radius = min(6.5, dx * 0.48, dy * 0.44)
                        for (l, r) in Self.barres(fretted) {
                            pen.line(x(l.tone.s), y(l.tone.f), x(r.tone.s), y(r.tone.f), fill(l.finger), radius * 1.65)
                        }
                        for p in fretted {
                            pen.dot(x(p.tone.s), y(p.tone.f), radius, fill(p.finger))
                            pen.text(p.hand, x(p.tone.s), y(p.tone.f), radius * 1.63, palette.paper, .bold)
                        }
                    }.frame(maxHeight: 92)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("\(title) \(currentShape.name)，练习手型")
        } else {
            Text(current ? "休止" : "—").font(.caption).foregroundStyle(.secondary).accessibilityLabel(
                current ? "休止" : "无下一和弦")
        }
    }

    private func status(_ now: HandShape, width: CGFloat, capo: Int, palette: ScorePalette, pose: HandTeaching?)
        -> some View
    {
        let e = now.attack
        let fx = e.notes.first { !$0.tech.isEmpty }?.tech ?? e.hopo
        let label =
            ["H": "H 击弦", "P": "P 勾弦", "S": "S 滑音"][fx]
            ?? (e.arp
                ? "琶音"
                : !e.brush.isEmpty
                    ? (e.brush == "up" ? "向上扫" : "向下扫")
                    : e.notes.contains(where: \.harmonic)
                        ? "泛音" : !e.notes.isEmpty && e.notes.allSatisfy(\.from) ? "延音" : "")
        let inferred = now.points.contains { $0.tone.inferred }
        let reference = now.points.contains { $0.source == "参考指法" }
        let caption = inferred ? "推算指法" : reference ? "参考指法" : now.points.isEmpty ? "" : "原谱"
        return HStack(spacing: 6) {
            Text(options.single ? "单音跟练" : caption).foregroundStyle(palette.blue)
            if options.teaching == true {
                Text(pose != nil ? "三维关节" : now.points.allSatisfy({ $0.tone.f == 0 }) ? "无需按弦" : "无可靠姿势 · 平面指位")
            }
            if capo > 0 { Text("夹 \(capo) 品") }
            if width > 470 {
                Text(options.whole ? "完整指板" : options.locked ? "锁定 \(options.first) 品" : "\(now.base) 把位")
            }
            if !label.isEmpty { Text(label).foregroundStyle(palette.blue) }
            Spacer(minLength: 0)
            if width > 600 {
                Circle().fill(Color(red: 0.58, green: 0.84, blue: 1)).frame(width: 7, height: 7)
                Text("保持")
                Circle().fill(palette.gold).frame(width: 7, height: 7)
                Text("拨响")
                Circle().stroke(options.nextColor, style: StrokeStyle(lineWidth: 1, dash: [2, 1])).frame(
                    width: 8, height: 8)
                Text("预备")
            }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.68)
    }

    private static func barres(_ points: [HandPoint]) -> [(HandPoint, HandPoint)] {
        var result = [(HandPoint, HandPoint)]()
        for finger in 1...4 {
            let held = points.filter { $0.finger == finger && $0.tone.f > 0 && !$0.tone.harmonic }
            guard let first = held.first, let last = held.last, first.id != last.id,
                first.tone.f == last.tone.f
            else { continue }
            result.append((first, last))
        }
        return result
    }

    private func visible(_ shape: HandShape) -> [HandPoint] {
        if !options.single { return shape.points }
        return shape.points.filter { p in shape.attack.notes.contains { $0.s == p.tone.s && $0.f == p.tone.f } }
    }

    private func board(
        _ g: NeckGeometry, _ now: HandShape, _ preview: HandShape?, _ palette: ScorePalette, _ pose: HandTeaching?
    ) -> some View {
        let points = visible(now)
        let next = preview.map { visible($0) } ?? []
        let current = now.attack
        let hits = now.sounded.sorted { current.brush == "up" ? $0.s < $1.s : $0.s > $1.s }
        let spread = current.arp ? 0.024 : current.brush.isEmpty ? 0.0 : 0.009
        let elapsed = Double(max(0, tick - now.attackTick)) / Double(ppq) * 60 / timeline.originalBPM(tick)
        let active = hits.enumerated().filter { elapsed >= Double($0.offset) * spread }.map(\.element)
        let radius = g.radius
        let sky = Color(red: 0.62, green: 0.865, blue: 1)
        let darkInk = Color(red: 0.04, green: 0.145, blue: 0.225)
        return ZStack(alignment: .topLeading) {
            Canvas { canvas, size in
                let pen = NotationInk(canvas: canvas)
                g.draw(pen, options: options, active: active)
                pose?.draw(canvas, neck: g, opacity: options.opacity ?? 0.62)
                for (l, r) in Self.barres(points) where g.contains(l.tone.f) {
                    let x = g.x(l.tone.f)
                    pen.line(x, g.y(l.tone.s), x, g.y(r.tone.s), sky.opacity(0.84), radius * 1.62)
                }
                for p in next where g.contains(p.tone.f) {
                    let n = p.tone
                    let x = g.x(n.f)
                    let y = g.y(n.s)
                    if points.contains(where: { $0.tone.s == n.s && $0.tone.f == n.f }) { continue }
                    let circle = Path(
                        ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                    canvas.fill(circle, with: .color(darkInk.opacity(0.7)))
                    let ring = options.nextColor
                    let breath = reduceMotion ? 1 : 0.84 + 0.16 * cos(Double(tick) * 2 * Double.pi / Double(ppq))
                    canvas.stroke(
                        circle, with: .color(ring.opacity(breath)), style: StrokeStyle(lineWidth: 1.75, dash: [3, 2]))
                    pen.text(n.f == 0 ? "○" : p.hand, x, y, radius * 1.34, ring, .semibold)
                    if p.finger > 0, let from = points.first(where: { $0.finger == p.finger && g.contains($0.tone.f) })
                    {
                        let sx = g.x(from.tone.f)
                        let sy = g.y(from.tone.s)
                        let dist = max(1, hypot(x - sx, y - sy))
                        let pad = (radius + 2) / dist
                        if dist > radius * 2 + 9 {
                            pen.arrow(
                                CGPoint(x: sx + (x - sx) * pad, y: sy + (y - sy) * pad),
                                CGPoint(x: x - (x - sx) * pad, y: y - (y - sy) * pad), color: ring, width: 1.4)
                        }
                    }
                }
                for s in 1...g.strings {
                    if !points.contains(where: { $0.tone.s == s }) && !points.isEmpty {
                        pen.text("×", g.x(0), g.y(s), 12, .white.opacity(0.6))
                    }
                    if let note = active.first(where: { $0.s == s }), options.right, note.dest.isEmpty {
                        let guide = note.right.isEmpty ? [1: "a", 2: "m", 3: "i"][s] ?? "P" : note.right
                        pen.text(guide, g.right, g.y(s), 12, palette.gold, .bold, design: .serif)
                    }
                }
            }
            ForEach(points, id: \.tone.s) { point in
                let n = point.tone
                if g.contains(n.f) {
                    let ringing = active.contains { $0.s == n.s && $0.f == n.f }
                    let releasing = !next.isEmpty && !next.contains { $0.tone.s == n.s && $0.tone.f == n.f }
                    let fill = ringing ? palette.gold : sky
                    Button {
                        detail = point
                    } label: {
                        ZStack {
                            if n.harmonic {
                                RoundedRectangle(cornerRadius: 2).fill(fill.opacity(0.81))
                                    .frame(width: 1.53 * radius, height: 1.53 * radius).rotationEffect(.degrees(45))
                            } else if n.f == 0 {
                                Circle().stroke(fill, lineWidth: 1.8).frame(width: radius * 1.46, height: radius * 1.46)
                                    .background(Circle().fill(darkInk))
                            } else {
                                Circle().fill(fill).overlay(Circle().stroke(.white.opacity(0.68), lineWidth: 0.7))
                                    .frame(width: radius * 2, height: radius * 2)
                                Text(point.hand).font(.system(size: radius * 1.36, weight: .bold, design: .rounded))
                                    .foregroundStyle(ringing ? palette.highlightInk : darkInk)
                            }
                        }
                        .frame(width: max(22, 2 * radius), height: g.step)
                        .contentShape(Rectangle())
                        .opacity(releasing && !ringing ? 0.62 : 1)
                    }.buttonStyle(.plain)
                        .position(x: g.x(n.f), y: g.y(n.s))
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: n.dest == "S" ? 0.18 : 0.095), value: g.x(n.f)
                        )
                        .accessibilityLabel("\(point.fingerName)，第\(n.s)弦，第\(n.f)品，\(point.instruction)")
                }
            }
        }
    }
}

struct NeckGeometry {
    let size: CGSize
    let capo, strings, first, count: Int
    let mirror: Bool
    let step, radius, nut, span, top: CGFloat

    init(size: CGSize, options: HandOptions, shape: HandShape, capo: Int, strings: Int, teaching: Bool = false) {
        self.size = size
        self.capo = capo
        self.strings = strings
        mirror = options.mirror
        let high = shape.points.map(\.tone.f).max() ?? 1
        let low = shape.points.map(\.tone.f).filter { $0 > 0 }.min() ?? 1
        if options.whole {
            first = 1
            count = max(high, 24 - capo)
        } else if options.locked {
            first = options.first
            count = options.frets
        } else {
            count = max(options.frets, high - low + 1)
            first = max(1, high - count + 1, min(shape.base, low))
        }
        top = teaching ? max(0, (size.height - 21) * 0.43) : 0
        step = max(2, (size.height - 21 - top) / CGFloat(strings))
        nut = size.width < 365 ? 35 : 46
        span = max(1, size.width - nut - 20)
        radius = max(3, min(14, step * 0.48, span / CGFloat(count) * 0.37))
    }

    private func flip(_ x: CGFloat) -> CGFloat { mirror ? size.width - x : x }
    var right: CGFloat { flip(size.width - 10) }
    func y(_ string: Int) -> CGFloat { top + 3 + step * (CGFloat(string) - 0.5) }
    func contains(_ fret: Int) -> Bool { fret == 0 || (first..<(first + count)).contains(fret) }
    func wire(_ index: Int) -> CGFloat {
        let proportion = (1 - pow(2, -Double(index) / 12)) / (1 - pow(2, -Double(count) / 12))
        return flip(nut + span * proportion)
    }
    func x(_ fret: Int) -> CGFloat {
        if fret == 0 { return flip(nut - 13) }
        return (wire(fret - first) + wire(fret - first + 1)) / 2
    }

    func draw(_ pen: NotationInk, options: HandOptions, active: [Tone]) {
        let bottom = size.height - 16
        let colors =
            options.rosewood
            ? [
                Color(red: 0.21, green: 0.13, blue: 0.09), Color(red: 0.4, green: 0.255, blue: 0.19),
                Color(red: 0.18, green: 0.11, blue: 0.075),
            ]
            : [
                Color(red: 0.07, green: 0.16, blue: 0.225), Color(red: 0.16, green: 0.30, blue: 0.4),
                Color(red: 0.075, green: 0.18, blue: 0.265),
            ]
        pen.canvas.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        for i in 0...count {
            let x = wire(i)
            let thick: CGFloat = i == 0 ? 3 : 1.6
            pen.line(x + 0.8, top + 2, x + 0.8, bottom, .black.opacity(0.42), thick + 1.3)
            pen.line(
                x, top + 2, x, bottom,
                (capo > 0 && i == 0 && first == 1 ? Color.orange : .white).opacity(i == 0 ? 0.9 : 0.55), thick)
            if i > 0 {
                let fret = first + i - 1
                let location = self.x(fret)
                let value = options.actual ? fret + capo : fret
                let fretWidth = abs(wire(i) - wire(i - 1))
                if fretWidth > 12 || value % 2 == 0 {
                    pen.text(
                        String(value), location, size.height - 8, 10, .white.opacity(0.9), .medium,
                        width: max(10, fretWidth - 1))
                }
                let remainder = (fret + capo) % 12
                if [0, 3, 5, 7, 9].contains(remainder) {
                    for y in remainder == 0 ? [top + step * 2 + 3, top + step * 4 + 3] : [top + step * 3 + 3] {
                        pen.dot(location, y, min(4, step * 0.23, fretWidth * 0.25), .white.opacity(0.39))
                    }
                }
            }
        }
        pen.text(String(options.actual ? capo : 0), x(0), size.height - 8, 10, .white.opacity(0.88))
        for s in 1...strings {
            let y = self.y(s)
            let start = flip(15)
            let end = flip(nut + span)
            let lit = active.contains { $0.s == s }
            let wire = s > 3 ? Color(red: 0.94, green: 0.79, blue: 0.54) : .white
            let thickness = 0.69 + CGFloat(s - 1) * 0.2
            pen.text(String(s), flip(8), y, 10, .white.opacity(0.86), .medium)
            pen.line(start, y + 1, end, y + 1, .black.opacity(0.32), thickness + 0.5)
            pen.line(start, y, end, y, lit ? options.currentColor : wire.opacity(0.82), lit ? thickness + 1 : thickness)
        }
    }
}
