import AppKit
import SwiftUI

@main struct StudioViews {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let studio = Studio(location: temp)
        guard let first = studio.songs.first(where: { $0.title.contains("真的爱你") }) else {
            throw MateError(studio.issue ?? "缺少曲谱")
        }
        let root = AppRoot().environmentObject(studio)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 830), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -3000, y: 20))
        window.orderBack(nil)
        func shot(_ name: String, _ width: CGFloat = 1140, _ height: CGFloat = 830) throws {
            window.setContentSize(NSSize(width: width, height: height))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.65))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "Preview/" + name + ".png"))
            print(name, host.bounds)
        }
        try shot("home")
        studio.tab = 1
        try shot("library")
        studio.open(first)
        studio.player.seek(studio.timeline!.starts[18])
        try shot("reader")
        studio.state.simple = true
        try shot("numbered", 900, 720)
        studio.state.simple = false
        try shot("compact", 390, 844)
        try shot("landscape", 844, 390)
        window.appearance = NSAppearance(named:.darkAqua)
        studio.state.hand.teaching=true
        let song=studio.songs.first{$0.title=="军中绿花"}!
        studio.open(song)
        studio.state.hand.teaching=true
        studio.player.seek(studio.timeline!.starts[1])
        try shot("dark")
        window.appearance = NSAppearance(named:.aqua)
        studio.close()
        studio.tab = 0
        try shot("mobile", 390, 844)
        studio.tab = 3
        try shot("report")
        studio.tab = 4
        try shot("profile")
    }
}
