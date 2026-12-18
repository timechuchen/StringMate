import SwiftUI

extension HandTransition.Action {
    var label: String {
        switch self {
        case .keep: "保留"
        case .move: "移动"
        case .press: "按下"
        case .lift: "抬起"
        case .returnTo: "回位"
        }
    }

    func color(_ palette: ScorePalette) -> Color {
        switch self {
        case .keep: palette.dark ? Color(red: 0.39, green: 0.89, blue: 0.73) : Color(red: 0, green: 0.45, blue: 0.32)
        case .move, .returnTo:
            palette.dark ? Color(red: 1, green: 0.75, blue: 0.35) : Color(red: 0.66, green: 0.32, blue: 0)
        case .press: palette.blue
        case .lift: palette.ink.opacity(0.68)
        }
    }
}

struct HandChangeGuide: View {
    let transition: HandTransition
    let palette: ScorePalette
    let cue: String
    let source: String
    let practice: (() -> Void)?

    private var summary: String {
        let held = transition.changes.filter { $0.action == .keep }
        if held.isEmpty { return "无保留指" }
        if held.count == transition.changes.count { return "保持手型" }
        return "保留" + held.map { fingerName($0.finger) }.joined(separator: "、")
    }

    private func fingerName(_ finger: Int) -> String {
        ["", "食指", "中指", "无名指", "小指", "拇指"][finger]
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Keep the layout stable as melody notes change the number of fingers in use.
            let stacked = width < 540
            VStack(spacing: 3) {
                HStack(spacing: width < 340 ? 4 : 10) {
                    Text(cue).font(.system(size: width < 480 ? 12 : 14, weight: .bold)).foregroundStyle(palette.blue)
                    if width > 510 || practice == nil {
                        Text(summary).font(.system(size: 12, weight: .medium))
                    }
                    Spacer(minLength: 0)
                    if width > 680 {
                        Text(source).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if let practice {
                        Button(action: practice) {
                            HStack(spacing: 4) {
                                Image(systemName: "repeat")
                                Text(width < 400 ? "练转换" : "练这次转换")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, width < 340 ? 5 : 10).frame(height: 28)
                            .foregroundStyle(palette.blue)
                            .background(palette.blue.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain).fixedSize().help("单独练习这两个手型，可半速或循环")
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    ForEach(transition.changes) { change in
                        if change.id != transition.changes.first?.id {
                            Divider().padding(stacked ? .horizontal : .vertical, 10)
                        }
                        finger(change, stacked: stacked, large: width >= CGFloat(transition.changes.count) * 220)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper.opacity(palette.dark ? 0.85 : 0.76), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.ink.opacity(0.1), lineWidth: 0.8))
            }
        }
    }

    private func finger(_ change: HandTransition.Change, stacked: Bool, large: Bool) -> some View {
        let color = change.action.color(palette)
        let name = fingerName(change.finger)
        let number = change.finger == 5 ? "T" : String(change.finger)
        let titleSize: CGFloat = stacked ? 12 : large ? 15 : 13
        let size: CGFloat = stacked ? 13 : large ? 20 : 15
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: large ? 9 : 6))
        return layout {
            HStack(spacing: stacked ? 4 : 7) {
                Text(number).font(.system(size: titleSize - 1, weight: .bold, design: .rounded))
                    .frame(width: titleSize * 1.45, height: titleSize * 1.45)
                    .foregroundStyle(palette.paper).background(color, in: Circle())
                Text(name).font(.system(size: titleSize, weight: .semibold))
                Text(change.action.label).font(.system(size: titleSize, weight: .semibold)).foregroundStyle(color)
            }
            if stacked { Spacer(minLength: 0) }
            if change.action == .move {
                let start = Text(change.from).foregroundColor(.secondary)
                let arrow = Text(" → ").bold().foregroundColor(color)
                Text("\(start)\(arrow)\(Text(change.to).bold())")
                    .font(.system(size: size).monospacedDigit())
            } else {
                Text(change.to.isEmpty ? change.from : change.to).font(.system(size: size).bold().monospacedDigit())
            }
        }
        .lineLimit(1).minimumScaleFactor(0.68)
        .padding(.horizontal, stacked ? 8 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(name)\(change.action.label)，\(change.action == .move ? change.from + "到" : "")\(change.to.isEmpty ? change.from : change.to)"
        )
    }
}
