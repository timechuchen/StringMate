import SwiftUI

struct PaperOptions: Codable, Equatable {
    var simple = false
    var lyrics = true
    var chords = true
    var numbers = true
    var board = true
    var size: Double = 1
    var columns = 0
    var spacing: Double = 12
    var follow = true
    private var pages: Bool?
    var pageTurn: Bool {
        get { pages ?? false }
        set { pages = newValue }
    }

    init(
        simple: Bool = false, lyrics: Bool? = nil, chords: Bool = true, numbers: Bool = true,
        board: Bool = true, size: Double = 1, columns: Int = 0, spacing: Double = 12, follow: Bool = true
    ) {
        self.simple = simple
        self.lyrics = lyrics ?? !simple
        self.chords = chords
        self.numbers = numbers
        self.board = board
        self.size = size
        self.columns = columns
        self.spacing = spacing
        self.follow = follow
    }
}

struct HandOptions: Codable, Equatable {
    var fingers: [String: Int] = [:]
    var single = false
    var forecast: Double = 1
    var right = true
    var mirror = false
    var actual = false
    var frets = 5
    var locked = false
    var first = 1
    var whole = false
    var rosewood = false
    // Optional persisted values allow older practice settings to decode unchanged.
    var teaching: Bool?
    var opacity: Double?
    var currentRGB: [Double]?
    var nextRGB: [Double]?
    var chordChanges: Bool?

    var showChanges: Bool {
        get { chordChanges ?? (!single && teaching != true && !locked && !whole) }
        set { chordChanges = newValue }
    }

    var currentColor: Color {
        get { color(currentRGB, or: Color(red: 1, green: 0.72, blue: 0.3)) }
        set { currentRGB = components(newValue) }
    }
    var nextColor: Color {
        get { color(nextRGB, or: Color(red: 0.27, green: 0.72, blue: 0.96)) }
        set { nextRGB = components(newValue) }
    }
    private func color(_ value: [Double]?, or fallback: Color) -> Color {
        guard let value, value.count == 3 else { return fallback }
        return Color(red: value[0], green: value[1], blue: value[2])
    }
    private func components(_ color: Color) -> [Double] {
        let resolved = color.resolve(in: EnvironmentValues())
        return [Double(resolved.red), Double(resolved.green), Double(resolved.blue)]
    }
}

struct HandSettings: View {
    @Binding var options: HandOptions

    var body: some View {
        Group {
            Picker(
                "指板模式",
                selection: Binding<Int>(
                    get: { options.teaching == true ? 2 : options.single ? 1 : 0 },
                    set: {
                        options.showChanges = false
                        options.single = $0 == 1
                        options.teaching = $0 == 2
                    })
            ) {
                Text("完整手型").tag(0)
                Text("单音跟练").tag(1)
                Text("三维关节教学 · 实验").tag(2)
            }
            if options.teaching == true {
                Slider(value: Binding(get: { options.opacity ?? 0.62 }, set: { options.opacity = $0 }), in: 0.15...0.95)
                {
                    Text("虚拟手透明度")
                }
                Text("按弦关节示意，横按、大跨度或姿势不可靠时仅展示平面指位。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("下一步预告", selection: $options.forecast) {
                Text("关闭").tag(0.0)
                Text("提前半拍").tag(0.5)
                Text("提前 1 拍").tag(1.0)
                Text("提前 2 拍").tag(2.0)
                Text("提前 1 小节").tag(-1.0)
            }
            Toggle("右手拨弦提示", isOn: $options.right)
            Toggle("左手吉他镜像", isOn: $options.mirror)
            Toggle("显示实际品位", isOn: $options.actual)
            Toggle("玫瑰木指板", isOn: $options.rosewood)
            Toggle("显示完整指板", isOn: $options.whole)
        }
        if !options.whole {
            Stepper("显示 \(options.frets) 品", value: $options.frets, in: 3...16)
            Toggle("锁定把位", isOn: $options.locked)
            if options.locked {
                Stepper("从相对第 \(options.first) 品开始", value: $options.first, in: 1...24)
            }
        }
        ColorPicker("拨弦高亮", selection: $options.currentColor, supportsOpacity: false)
        ColorPicker("预备位置", selection: $options.nextColor, supportsOpacity: false)
        if options.currentRGB != nil || options.nextRGB != nil {
            Button("恢复默认高亮色") {
                options.currentRGB = nil
                options.nextRGB = nil
            }
        }
    }
}
