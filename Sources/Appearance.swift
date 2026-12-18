import SwiftUI

extension Color {
    static let sky = Color(red: 0.05, green: 0.54, blue: 0.87)
    static let azure = Color(red: 0.18, green: 0.67, blue: 0.96)
}
extension View {
    func iconMenu() -> some View {
        #if os(macOS)
            self.menuStyle(.borderlessButton).menuIndicator(.hidden)
        #else
            self.menuIndicator(.hidden)
        #endif
    }
    func pane(_ radius: CGFloat = 20) -> some View {
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius))
            .overlay(
                RoundedRectangle(cornerRadius: radius).stroke(.white.opacity(0.3), lineWidth: 0.75).allowsHitTesting(
                    false))
    }
    func modal(_ w: CGFloat = 500, _ h: CGFloat = 560) -> some View {
        #if os(macOS)
            self.frame(minWidth: w, idealWidth: w, minHeight: h, idealHeight: h)
        #else
            self
        #endif
    }
}
struct Logo: View {
    #if os(macOS)
        static let bitmap = NSImage(contentsOf: Assets.root.appendingPathComponent("Logo.png"))
    #else
        static let bitmap = UIImage(contentsOfFile: Assets.root.appendingPathComponent("Logo.png").path)
    #endif
    var body: some View {
        if let bitmap = Self.bitmap {
            #if os(macOS)
                Image(nsImage: bitmap).resizable().scaledToFit()
            #else
                Image(uiImage: bitmap).resizable().scaledToFit()
            #endif
        }
    }
}
struct Backdrop: View {
    @Environment(\.colorScheme) var color
    var body: some View {
        let dark = color == .dark
        LinearGradient(
            colors: dark
                ? [Color(red: 0.045, green: 0.16, blue: 0.23), Color(red: 0.026, green: 0.065, blue: 0.10)]
                : [
                    Color(red: 0.84, green: 0.945, blue: 1), Color(red: 0.951, green: 0.98, blue: 0.995),
                    Color(red: 0.91, green: 0.957, blue: 0.985),
                ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ).ignoresSafeArea()
    }
}
struct RoundButton: View {
    var icon: String
    var label: String
    var bright = false
    var size: CGFloat = 39
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.41, weight: .semibold))
                .foregroundStyle(bright ? Color.white : Color.primary).frame(width: size, height: size)
                .background { if bright { Circle().fill(Color.azure.gradient) } else { Circle().fill(.thinMaterial) } }
                .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 0.6))
                .shadow(color: .sky.opacity(bright ? 0.19 : 0.03), radius: 7, y: 3)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}
struct SheetTitle: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack {
            Text(text).font(.title2.bold())
            Spacer()
            RoundButton(icon: "xmark", label: "关闭", size: 30) { dismiss() }
        }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4)
    }
}

/// An original landscape cover derived from the track identifier, drawn entirely offline.
struct Artwork: View {
    var song: Score
    var wide = false
    private var seed: Int { song.title.utf8.reduce(17) { ($0 * 31 + Int($1)) % 10007 } }
    var body: some View {
        let n = seed
        let hue = [0.55, 0.49, 0.075, 0.025, 0.59, 0.43, 0.97][n % 7]
        Canvas { c, size in
            let w = size.width
            let h = size.height
            func color(_ offset: Double, _ sat: Double, _ light: Double) -> Color {
                Color(hue: (hue + offset + 1).truncatingRemainder(dividingBy: 1), saturation: sat, brightness: light)
            }
            c.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [
                        color(0, 0.54, 0.88), color(-0.04, 0.28, 0.99), Color(red: 1, green: 0.86, blue: 0.65),
                    ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.7)))
            let sun = CGPoint(x: w * (wide ? 0.78 : 0.62), y: h * 0.32)
            let r = h * (wide ? 0.157 : 0.17)
            c.fill(
                Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r)),
                with: .color(Color(red: 1, green: 0.949, blue: 0.81)))
            for i in 0..<4 {
                var mountain = Path()
                mountain.move(to: CGPoint(x: 0, y: h))
                for j in 0...130 {
                    let t = Double(j) / 130
                    let phi = t * (wide ? 13 : 6) + Double(i * 13 + n % 20)
                    let height =
                        0.52 + Double(i) * 0.092 + sin(phi) * 0.087 + sin(phi * 2.3) * 0.03 + sin(phi * 6) * 0.009
                        + sin(phi * 18) * 0.004
                    mountain.addLine(to: CGPoint(x: t * w, y: height * h))
                }
                mountain.addLine(to: CGPoint(x: w, y: h))
                mountain.closeSubpath()
                c.fill(
                    mountain, with: .color(color(0.008, 0.46 + Double(i) * 0.09, 0.74 - Double(i) * 0.13).opacity(0.86))
                )
            }
            for j in 0...4 {
                let x = sun.x + CGFloat(j - 3) * h * 0.08
                let y = sun.y + CGFloat(sin(Double(n + j) * 0.96)) * h * 0.055
                let b = h * (0.014 + Double(j % 3) * 0.005)
                var bird = Path()
                bird.move(to: CGPoint(x: x - b, y: y - b * 0.4))
                bird.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - b * 0.3, y: y - b * 0.45))
                bird.addQuadCurve(
                    to: CGPoint(x: x + b, y: y - b * 0.6), control: CGPoint(x: x + b * 0.28, y: y - b * 0.64))
                c.stroke(bird, with: .color(.black.opacity(0.48)), lineWidth: max(h * 0.004, 0.45))
            }
        }
        .overlay {
            if wide {
                LinearGradient(
                    colors: [.black.opacity(0.53), .black.opacity(0.18), .clear], startPoint: .leading,
                    endPoint: .trailing)
            } else {
                Text(String(song.title.prefix(1))).font(.system(.title3, design: .serif, weight: .semibold))
                    .foregroundStyle(.white).shadow(radius: 4).offset(y: 4)
            }
        }.accessibilityHidden(true)
    }
}

struct SongHeader: View {
    @EnvironmentObject var studio: Studio
    let song: Score
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(studio.title(song)).font(.headline).lineLimit(1)
            Text(studio.artist(song)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
typealias Local<T> = SwiftUI.State<T>
