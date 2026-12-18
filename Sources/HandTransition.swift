/// Compare the fingerings displayed on the two chord diagrams, including personal overrides.
struct HandTransition {
    enum Action { case keep, move, press, lift, returnTo }

    struct Change: Identifiable {
        let finger: Int
        var id: Int { finger }
        let action: Action
        let from: String
        let to: String
    }

    let changes: [Change]
    let uncertain: Bool

    /// At a loop boundary the destination shape is at A, but the current hand must last until B.
    init(from: HandShape, to: HandShape, at: Int, fretOffset: Int = 0) {
        guard let before = Self.contacts(from), let after = Self.contacts(to) else {
            uncertain = true
            changes = []
            return
        }
        uncertain = false
        changes = (1...5).compactMap { finger in
            let old = before[finger]
            let new = after[finger]
            let action: Action
            switch (old, new) {
            case (nil, nil): return nil
            case (nil, _): action = .press
            case (_, nil): action = .lift
            case (let start?, let finish?):
                if start.fret == finish.fret && start.strings == finish.strings {
                    action = start.end >= at ? .keep : .returnTo
                } else {
                    action = .move
                }
            }
            return Change(
                finger: finger, action: action,
                from: old?.label(fretOffset) ?? "", to: new?.label(fretOffset) ?? "")
        }
    }

    private struct Contact {
        let fret: Int
        let strings: ClosedRange<Int>
        let end: Int

        func label(_ offset: Int) -> String {
            let low = strings.lowerBound
            let high = strings.upperBound
            let span = low == high ? "\(low)" : "\(low)–\(high)"
            return "\(span)弦\(fret + offset)品"
        }
    }

    private static func contacts(_ shape: HandShape) -> [Int: Contact]? {
        let points = shape.points.filter { !$0.tone.dead && !$0.tone.harmonic }
        guard points.allSatisfy({ $0.tone.s > 0 && $0.tone.f >= 0 }),
            Set(points.map(\.tone.s)).count == points.count
        else { return nil }
        // The diagram may omit unmapped tones or a conflicting voice on the same string.
        for note in shape.attack.notes where !note.dead && !note.harmonic {
            guard points.contains(where: { $0.tone.s == note.s && $0.tone.f == note.f }) else { return nil }
        }
        let fretted = points.filter { $0.tone.f > 0 }
        var result = [Int: Contact]()
        for (finger, group) in Dictionary(grouping: fretted, by: \.finger) {
            guard (1...5).contains(finger), let fret = group.first?.tone.f,
                group.allSatisfy({ $0.tone.f == fret }),
                let low = group.map(\.tone.s).min(), let high = group.map(\.tone.s).max(),
                let end = group.map(\.end).min()
            else { return nil }
            // A barre may pass under a higher note, but not under an open or lower note.
            let span = low...high
            guard !points.contains(where: { span.contains($0.tone.s) && $0.tone.f < fret }) else { return nil }
            result[finger] = Contact(fret: fret, strings: span, end: end)
        }
        return result
    }
}
