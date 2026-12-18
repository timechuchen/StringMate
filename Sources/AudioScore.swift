import Foundation

/// One entry per audible attack, not per printed note. A tie mutates the release
/// of the attack already present in the plan. The source score stays immutable.
struct AudioNote {
    var tick: Int
    var end: Int
    var release: Int
    var track: Int
    var voice: Int
    var tone: Tone
    var strum: Double = 0
    var fx: String = ""
    var legato = ""
    var slideFrom: Int?
    var melody = false
}

struct AudioMeter {
    let beats: Int
    let unit: Int
    var length: Int { ppq * 4 / unit }

    init(_ meter: String) {
        let values = meter.split(separator: "/").compactMap { Int($0) }
        beats = min(128, max(1, values.first ?? 4))
        unit = values.count < 2 ? 4 : min(128, max(1, values[1]))
    }
}

struct AudioScore {
    let timeline: Timeline
    let notes: [AudioNote]

    init(_ timeline: Timeline) {
        self.timeline = timeline
        var result = [AudioNote]()
        for (trackID, track) in timeline.score.tracks.enumerated() {
            // Physical strings share a release across voices. Non-TAB voices can
            // sustain polyphonically, keyed by both voice and written pitch.
            struct Lane: Hashable {
                var string, voice, pitch: Int
                init(_ n: Tone, voice: Int) {
                    string = n.s
                    self.voice = string > 0 ? 0 : voice
                    pitch = string > 0 ? 0 : n.midi
                }
            }
            var active = [Lane: Int]()
            for (i, barIndex) in timeline.indices.enumerated() where track.bars.indices.contains(barIndex) {
                let bar = track.bars[barIndex]
                for attack in bar.tab.sorted(by: { $0.t < $1.t }) {
                    let start = timeline.starts[i] + attack.t
                    let stop = start + max(1, attack.d)
                    let percussion = attack.special == "slap" || attack.special == "tap"
                    if attack.notes.isEmpty && !percussion && attack.special != "chord" && attack.d > 0 {
                        for (lane, id) in active
                        where result[id].voice == attack.voice && !result[id].tone.ring && result[id].end <= start {
                            result[id].release = min(result[id].release, start)
                            active[lane] = nil
                        }
                    }
                    if percussion {
                        if attack.special == "slap" {
                            for id in active.values { result[id].release = min(result[id].release, start) }
                            active.removeAll(keepingCapacity: true)
                        }
                        result.append(
                            AudioNote(
                                tick: start, end: stop, release: stop,
                                track: trackID, voice: attack.voice, tone: Tone(s: 0, f: -1, midi: 45),
                                fx: attack.special))
                    }
                    let spread = attack.arp ? 0.024 : (attack.brush.isEmpty ? 0 : 0.009)
                    let tones =
                        spread > 0
                        ? attack.notes.sorted {
                            attack.brush == "up" ? $0.s < $1.s : $0.s > $1.s
                        } : attack.notes
                    var stage = 0
                    for tone in tones {
                        let end = start + max(1, tone.duration ?? attack.d)
                        let key = Lane(tone, voice: attack.voice)
                        if tone.from, let j = active[key], result[j].tone.midi == tone.midi,
                            result[j].end >= start - 1
                        {
                            result[j].end = end
                            result[j].release = tone.ring || result[j].tone.ring ? timeline.total : end
                            continue
                        }
                        // A route can begin on an orphaned continuation. Resume it
                        // below the attack rather than manufacture a new pluck.
                        let effects = tone.effects.joined(separator: " ").lowercased()
                        let staccato = tone.dead || effects.contains("staccato") || effects.contains("palm")
                        let sustains = tone.ring || effects.contains("sustain") || effects.contains("let-ring")
                        let overhang = tone.s == 0 || tone.to || staccato ? 0 : ppq * (tone.s >= 4 ? 3 : 1)
                        var note = AudioNote(
                            tick: start, end: end,
                            release: sustains ? timeline.total : min(timeline.total, end + overhang),
                            track: trackID, voice: attack.voice, tone: tone,
                            strum: Double(stage) * spread, fx: effects, legato: tone.dest)
                        if let j = active[key] {
                            result[j].release = min(result[j].release, start)
                            if result[j].end >= start - 1 && result[j].end <= start + 1 {
                                if note.legato.isEmpty { note.legato = result[j].tone.tech }
                                if note.legato == "S" { note.slideFrom = result[j].tone.midi }
                            }
                        }
                        if !attack.hopo.isEmpty && note.tone.tech.isEmpty { note.tone.tech = attack.hopo }
                        if sustains { note.tone.ring = true }
                        active[key] = result.count
                        result.append(note)
                        stage += 1
                    }
                }
            }
        }
        // Numbered notation can declare a different rhythm from TAB and is a
        // separate *optional* voice. Never double the melody in ordinary mixes.
        var previous: Int?
        for (i, bar) in timeline.bars.enumerated() {
            for m in bar.mel {
                let t = timeline.starts[i] + m.t
                let end = t + m.d
                if m.from, let id = previous, result[id].end == t {
                    result[id].end = end
                    result[id].release = end
                    continue
                }
                guard let pitch = m.midi ?? Self.pitch(m, key: bar.key ?? timeline.score.key), pitch > 0 else {
                    previous = nil
                    continue
                }
                previous = result.count
                result.append(
                    AudioNote(
                        tick: t, end: end, release: end,
                        track: timeline.melody, voice: 0, tone: Tone(s: 0, f: -1, midi: pitch),
                        legato: m.slurFrom ? "H" : "", melody: true))
            }
        }
        notes = result.filter { $0.tick >= 0 && $0.release > $0.tick }.sorted { $0.tick < $1.tick }
    }

    private static func pitch(_ m: Degree, key: String) -> Int? {
        let roots = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard let root = roots[String(key.prefix(1)).uppercased()],
            let n = m.p.last?.wholeNumberValue, (1...7).contains(n)
        else { return nil }
        func accidental(_ s: String) -> Int {
            if s.contains("#") || s.contains("♯") { return 1 }
            if s.contains("b") || s.contains("♭") { return -1 }
            return 0
        }
        return 60 + root + accidental(key) + [0, 2, 4, 5, 7, 9, 11][n - 1] + accidental(m.p) + m.oct * 12
    }

    func level(_ n: AudioNote, _ c: AudioConfig) -> Double {
        if c.mix == 4 { return 0 }
        if c.mix == 2 { return n.melody ? 1 : 0 }
        if n.melody { return 0 }
        let track = timeline.score.tracks[n.track]
        if let solo = c.solo {
            guard n.track == solo else { return 0 }
        } else {
            switch c.mix {
            case 1: break
            case 3:
                guard n.track == timeline.track && (n.tone.s >= 4 || (n.tone.s == 0 && n.tone.midi < 55)) else {
                    return 0
                }
            case 5: guard n.track != timeline.track else { return 0 }
            default: guard n.track == timeline.track else { return 0 }
            }
        }
        let level = c.levels[n.track] ?? (track.muted && c.solo == nil && c.mix == 1 ? 0.0 : 1.0)
        return min(1, max(0, level))
    }
}
