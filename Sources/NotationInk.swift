import SwiftUI

/// Vector primitives shared by the score, chord charts and fretboard.
/// All dimensions are expressed in unscaled points in the caller's local coordinate system.
struct NotationInk {
    let canvas: GraphicsContext

    func line(
        _ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
        _ color: Color, _ weight: CGFloat = 1, dash: [CGFloat] = []
    ) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: x2, y: y2))
        canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: weight, lineCap: .round, dash: dash))
    }

    func arc(
        _ x: CGFloat, _ x2: CGFloat, _ y: CGFloat, _ rise: CGFloat,
        _ color: Color, _ weight: CGFloat = 1.15
    ) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addQuadCurve(to: CGPoint(x: x2, y: y), control: CGPoint(x: (x + x2) / 2, y: y - rise * 2))
        canvas.stroke(path, with: .color(color), lineWidth: weight)
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
        canvas.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, _ radius: CGFloat = 0) {
        guard w > 0, h > 0 else { return }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        canvas.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
    }

    func text(
        _ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color,
        _ weight: Font.Weight = .regular, design: Font.Design = .default,
        anchor: UnitPoint = .center, width: CGFloat? = nil
    ) {
        guard !value.isEmpty else { return }
        func glyph(_ fontSize: CGFloat) -> Text {
            Text(verbatim: value).font(.system(size: fontSize, weight: weight, design: design)).foregroundColor(color)
        }
        var resolved = canvas.resolve(glyph(size))
        if let width {
            let natural = resolved.measure(in: CGSize(width: 4096, height: 512)).width
            if width < natural { resolved = canvas.resolve(glyph(max(6, size * width / natural))) }
        }
        canvas.draw(resolved, at: CGPoint(x: x, y: y), anchor: anchor)
    }

    func arrow(_ start: CGPoint, _ end: CGPoint, color: Color, width: CGFloat, head: CGFloat = 4) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let norm = max(1, hypot(dx, dy))
        let ux = dx / norm
        let uy = dy / norm
        line(start.x, start.y, end.x, end.y, color, width)
        for sign: CGFloat in [-1, 1] {
            line(
                end.x, end.y, end.x - head * (ux + sign * 0.65 * uy),
                end.y - head * (uy - sign * 0.65 * ux), color, width)
        }
    }

    func diamond(
        _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, color: Color,
        fill: Color, width: CGFloat = 1.1
    ) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y - radius))
        path.addLine(to: CGPoint(x: x + radius, y: y))
        path.addLine(to: CGPoint(x: x, y: y + radius))
        path.addLine(to: CGPoint(x: x - radius, y: y))
        path.closeSubpath()
        canvas.fill(path, with: .color(fill))
        canvas.stroke(path, with: .color(color), lineWidth: width)
    }
}

struct ScorePalette {
    let dark: Bool
    var highlight: Color = Color(red: 1, green: 0.72, blue: 0.3)
    var paper: Color { dark ? Color(red: 0.075, green: 0.115, blue: 0.155) : .white }
    var ink: Color { dark ? Color(red: 0.92, green: 0.96, blue: 1) : Color(red: 0.08, green: 0.15, blue: 0.21) }
    var blue: Color { dark ? Color(red: 0.38, green: 0.81, blue: 1) : Color(red: 0, green: 0.39, blue: 0.67) }
    var bright: Color { Color(red: 0.09, green: 0.64, blue: 0.97) }
    var gold: Color { highlight }
    var highlightInk: Color {
        let c = highlight.resolve(in: EnvironmentValues())
        return c.linearRed * 0.2126 + c.linearGreen * 0.7152 + c.linearBlue * 0.0722 > 0.185 ? .black : .white
    }
    var playing: Color { dark ? Color(red: 0.1, green: 0.215, blue: 0.30) : Color(red: 0.9, green: 0.964, blue: 1) }
}
