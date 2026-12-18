import Foundation

struct HandPoint: Identifiable {
    var id: String
    var tone: Tone
    var finger: Int
    var source: String
    var instruction: String
    var beats: Double
    var end: Int
    var hand: String { finger == 5 ? "T" : finger == 0 ? "·" : String(finger) }
    var fingerName: String {
        if tone.f == 0 { return "空弦" }
        return ["指号未定", "食指", "中指", "无名指", "小指", "拇指"][min(5, max(0, finger))]
    }
}

struct HandShape {
    var name = ""
    var tick = 0
    var previous: Int?
    var next: Int?
    var points = [HandPoint]()
    var attackTick = 0
    var attack = Attack(t: 0, d: 0, notes: [])
    var nextChord: Int?
    var nextAttack: Int?
    var base = 1
    var plucked: [Tone] { attack.notes.filter { !$0.from && $0.dest.isEmpty && !$0.dead && $0.s > 0 } }
    var sounded: [Tone] { attack.notes.filter { !$0.from && !$0.dead && $0.s > 0 } }
}

enum HandAnalysis {
    static func clearCache() { cache.removeAllObjects() }
    private static let cache: NSCache<NSUUID, HandPlan> = {
        let cache = NSCache<NSUUID, HandPlan>()
        cache.countLimit = 3
        return cache
    }()

    static func shape(_ timeline: Timeline, tick: Int, options: HandOptions) -> HandShape {
        let key = timeline.id as NSUUID
        let plan: HandPlan
        if let stored = cache.object(forKey: key) {
            plan = stored
        } else {
            plan = HandPlan(timeline)
            cache.setObject(plan, forKey: key)
        }
        return plan.shape(at: tick, overrides: options.fingers)
    }
}

/// The plan is computed once per immutable performance, independent of playback speed and view layout.
/// A hand position spans multiple attacks. Its identifier includes the route and occurrence in that route.
private final class HandPlan {
    private var frames = [HandShape]()

    init(_ timeline: Timeline) {
        guard timeline.score.tracks.indices.contains(timeline.track) else { return }
        let track = timeline.score.tracks[timeline.track]
        let prefix = "\(timeline.score.id):\(timeline.track):\(timeline.short ? 1 : 0):"
        let strings = track.tuning.count
        let events = Self.attacks(timeline)
        var live = [Int: (tone: Tone, end: Int, writtenEnd: Int)]()
        var chord = ""
        var base = 1
        var lastDistinct: Int?
        var start = 0
        for index in events.indices {
            let hit = events[index]
            let tick = hit.t
            if !hit.c.isEmpty { chord = hit.c }
            let shape = timeline.score.chords[chord] ?? []
            let fingers = timeline.score.fingers[chord] ?? []
            let last = frames.last
            let gap = hit.notes.isEmpty && hit.special != "chord"
            // let-ring extends the sound, but does not oblige a hand to maintain an
            // unreachable shape once a harmonic change or position shift has occurred.
            let newFrets = hit.notes.map(\.f).filter { $0 > 0 }
            live = live.filter { _, entry in
                if entry.writtenEnd > tick { return true }
                guard !gap, last?.name == chord, entry.end > tick, !entry.tone.harmonic else { return false }
                let index = strings - entry.tone.s
                if !hit.c.isEmpty && shape.indices.contains(index) && shape[index] != entry.tone.f { return false }
                return entry.tone.f == 0 || !newFrets.contains { abs($0 - entry.tone.f) > 4 }
            }
            var positions = [Int: Tone]()
            for note in hit.notes where note.s > 0 && note.s <= strings {
                if note.dead || note.f < 0 {
                    live[note.s] = nil
                    continue
                }
                let duration = max(1, note.duration ?? hit.d)
                let end = tick + (note.ring && !note.to ? max(duration, ppq * 4) : duration)
                live[note.s] = (note, end, tick + duration)
            }
            for (s, pair) in live where !gap || pair.tone.to || !pair.tone.ring { positions[s] = pair.tone }

            // Integrate nearby arpeggio notes up to the next harmonic or position boundary.
            // A repeated string cannot overwrite its sounding note with a future fret.
            var first = positions.values.map(\.f).filter { $0 > 0 }.min() ?? 0
            var top = positions.values.map(\.f).max() ?? 0
            let valid = !gap && strings > 0 && track.guitar && hit.notes.allSatisfy { $0.s > 0 && $0.f >= 0 }
            if valid {
                for future in events.dropFirst(index + 1).prefix(12) {
                    if future.t - tick > ppq * 2 || (!future.c.isEmpty && future.c != chord)
                        || (future.notes.isEmpty && future.special != "chord")
                    {
                        break
                    }
                    var changedString = false
                    for note in future.notes where note.s > 0 && note.s <= strings && note.f >= 0 && !note.dead {
                        if let held = positions[note.s] {
                            if held.f != note.f { changedString = true }
                            continue
                        }
                        if note.harmonic { continue }
                        if note.f > 0 {
                            let lo = first > 0 ? min(first, note.f) : note.f
                            let hi = max(top, note.f)
                            if hi - lo > 4 {
                                changedString = true
                                continue
                            }
                            first = lo
                            top = hi
                        }
                        positions[note.s] = note
                    }
                    if changedString { break }
                }
            }
            // Reject diagram voicings from a different position (e.g. 安和桥, bars 18 / 22).
            // A melody substitution on one string may still retain the other fingers.
            let fretted = shape.filter { $0 > 0 }
            let compatible =
                valid && shape.count == strings && !positions.values.contains(where: \.harmonic)
                && (first == 0 || max(top, fretted.max() ?? top) - min(first, fretted.min() ?? first) <= 4)
                && (first == 0 || positions.values.contains { shape[strings - $0.s] == $0.f && $0.f > 0 })
            if compatible {
                for s in 1...strings where positions[s] == nil {
                    let fret = shape[strings - s]
                    if fret < 0 { continue }
                    positions[s] = Tone(s: s, f: fret, midi: track.tuning[s - 1] + track.capo + fret)
                }
            } else if valid && !chord.isEmpty && chord == last?.name && top > 0 {
                for old in last?.points ?? [] where positions[old.tone.s] == nil && old.tone.f > 0 {
                    if !old.tone.harmonic && max(top, old.tone.f) - min(first, old.tone.f) <= 3 {
                        positions[old.tone.s] = old.tone
                    }
                }
            }
            let low = positions.values.map(\.f).filter { $0 > 0 }.min() ?? base
            let high = positions.values.map(\.f).max() ?? base
            if low < base || high >= base + 5 { base = low <= 3 ? 1 : max(1, low - 1) }
            var numbers = Self.fingers(
                for: positions, last: last, diagram: compatible ? shape : [],
                suggested: fingers, technique: hit.hopo)
            // If a melody substitution makes a template unplayable, remove only
            // optional contacts. Never remove a score note to simplify a diagram.
            let optional = positions.keys.filter { live[$0] == nil || (live[$0]?.writtenEnd ?? tick) <= tick }
                .sorted { a, b in
                    if (live[a] == nil) != (live[b] == nil) { return live[a] == nil }
                    return a > b
                }
            for s in optional where positions.values.contains(where: { $0.f > 0 && numbers[$0.s] == nil }) {
                positions.removeValue(forKey: s)
                numbers = Self.fingers(
                    for: positions, last: last, diagram: compatible ? shape : [], suggested: fingers,
                    technique: hit.hopo)
            }
            let tones = positions.values.sorted { $0.s < $1.s }
            var points = tones.map { note in
                HandPoint(
                    id: "", tone: note, finger: numbers[note.s] ?? 0,
                    source: note.inferred
                        ? "推算指法" : note.finger > 0 ? "原谱指法" : note.f == 0 && live[note.s] != nil ? "原谱空弦" : "参考指法",
                    instruction: "", beats: 0, end: min(tick + hit.d, timeline.total))
            }
            let changed =
                last?.name != chord || last?.points.count != points.count
                || !zip(last?.points ?? [], points).allSatisfy {
                    $0.tone.s == $1.tone.s && $0.tone.f == $1.tone.f && $0.finger == $1.finger
                        && $0.tone.harmonic == $1.tone.harmonic
                }
            if changed {
                if last?.points.isEmpty == false { lastDistinct = last?.tick }
                start = tick
            }
            for i in points.indices {
                points[i].id = "\(prefix)\(start):\(points[i].tone.s):\(points[i].tone.f)"
            }
            frames.append(
                HandShape(
                    name: chord, tick: start, previous: lastDistinct,
                    points: points, attackTick: tick, attack: hit, base: base))
        }
        // Look up adjacent shapes, chord changes and uninterrupted holds in linear time.
        for i in frames.indices.reversed() where i + 1 < frames.count {
            let next = frames[i + 1]
            var current = frames[i]
            current.next = next.tick != current.tick && !next.points.isEmpty ? next.tick : next.next
            current.nextAttack = next.attack.notes.isEmpty ? next.nextAttack : next.attackTick
            current.nextChord = next.name != current.name && !next.name.isEmpty ? next.attackTick : next.nextChord
            for p in current.points.indices {
                let point = current.points[p]
                let retained = next.points.first {
                    $0.tone.s == point.tone.s && $0.tone.f == point.tone.f && $0.finger == point.finger
                }
                current.points[p].end = retained?.end ?? next.attackTick
            }
            frames[i] = current
        }
    }

    private static func attacks(_ timeline: Timeline) -> [Attack] {
        var result = [Attack]()
        for (i, bar) in timeline.bars.enumerated() {
            let events = bar.tab.sorted { $0.t < $1.t }
            if (events.first?.t ?? bar.ticks) > 0 {
                result.append(Attack(t: timeline.starts[i], d: events.first?.t ?? bar.ticks, notes: []))
            }
            for event in events {
                var attack = event
                attack.t += timeline.starts[i]
                if result.last?.t == attack.t {
                    var merged = result.removeLast()
                    if !attack.c.isEmpty { merged.c = attack.c }
                    if !attack.hopo.isEmpty { merged.hopo = attack.hopo }
                    if !attack.brush.isEmpty { merged.brush = attack.brush }
                    merged.arp = merged.arp || attack.arp
                    merged.notes += attack.notes
                    merged.d = max(merged.d, attack.d)
                    if !merged.notes.isEmpty { merged.special = "" }
                    result.append(merged)
                } else {
                    result.append(attack)
                }
            }
        }
        return result
    }

    private static func fingers(
        for positions: [Int: Tone], last: HandShape?, diagram: [Int],
        suggested: [Int], technique: String
    ) -> [Int: Int] {
        let held = positions.values.filter { $0.f > 0 }.sorted { ($0.f, -$0.s) < ($1.f, -$1.s) }
        let first = held.first?.f ?? 1
        var result = [Int: Int]()
        var used = [Int: [Tone]]()
        // Constrain existing score annotations before allocating any suggested finger.
        for note in held where (1...5).contains(note.finger) {
            result[note.s] = note.finger
            used[note.finger, default: []].append(note)
        }
        for note in held where result[note.s] == nil {
            let i = diagram.count - note.s
            let template = suggested.indices.contains(i) && diagram[i] == note.f ? suggested[i] : 0
            let sameString = last?.points.first { $0.tone.s == note.s }
            let previous =
                sameString?.tone.f == note.f || note.dest == "S" || last?.attack.hopo == "S"
                ? sameString?.finger : nil
            let desired = first <= 2 ? min(4, note.f) : min(4, note.f - first + 1)
            if note.s == 6 && note.f <= 3 && held.count > 4 && positions[5]?.f == 0 && used[5] == nil {
                result[note.s] = 5
                used[5] = [note]
                continue
            }
            var best = (cost: Double.infinity, finger: 0)
            for finger in 1...4 {
                var cost = Double(abs(finger - desired)) * 1.8
                if finger == template { cost -= 9 }
                if finger == previous { cost -= 6 }
                if technique == "P" { cost += Double(4 - finger) * 1.2 }
                if note.dest == "H", let p = sameString?.finger, finger <= p { cost += 10 }
                if note.dest == "P", let p = sameString?.finger, finger >= p { cost += 10 }
                if let other = used[finger]?.first {
                    guard other.f == note.f, !note.harmonic else { continue }
                    let span = min(note.s, other.s)...max(note.s, other.s)
                    if positions.values.contains(where: { span.contains($0.s) && $0.f < note.f }) { continue }
                    cost += finger == 1 && (held.count > 4 || first >= 5) ? 0 : 4
                }
                for prior in held {
                    guard let pf = result[prior.s] else { continue }
                    if prior.f < note.f && pf > finger || prior.f > note.f && pf < finger { cost += 8 }
                }
                if cost < best.cost { best = (cost, finger) }
            }
            if best.finger != 0 {
                result[note.s] = best.finger
                used[best.finger, default: []].append(note)
            }
        }
        return result
    }

    func shape(at tick: Int, overrides: [String: Int]) -> HandShape {
        guard !frames.isEmpty else { return HandShape() }
        var lo = 0
        var hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].attackTick <= tick { lo = mid + 1 } else { hi = mid }
        }
        var frame = frames[max(0, lo - 1)]
        for i in frame.points.indices {
            var p = frame.points[i]
            if let replacement = overrides[p.id], (1...5).contains(replacement), p.tone.f > 0 {
                p.finger = replacement
                p.source = "个人用指"
            }
            p.beats = Double(max(0, p.end - tick)) / Double(ppq)
            let attack = frame.attack.notes.first { $0.s == p.tone.s && $0.f == p.tone.f }
            if p.tone.harmonic {
                p.instruction = "轻触泛音"
            } else if p.tone.f == 0 {
                p.instruction = attack == nil ? "保持空弦" : "空弦"
            } else if let attack, !attack.dest.isEmpty {
                p.instruction = ["H": "击弦", "P": "勾弦", "S": "滑音"][attack.dest] ?? "保持按弦"
            } else if attack?.from == false {
                p.instruction = "按弦 · 拨响"
            } else {
                p.instruction = attack?.from == true ? "延音 · 保持按弦" : "保持按弦"
            }
            frame.points[i] = p
        }
        return frame
    }
}
