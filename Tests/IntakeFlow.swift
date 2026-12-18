import AppKit
import SwiftUI

/// Preview each real format using the app's file-entry path, including bad
/// siblings in the batch. No selector, microphone or real library is opened.
@main struct IntakeFlow {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = Studio(location: root)
        let real = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        precondition(Set(real.map { $0.pathExtension.lowercased() }) == Set(ScoreImporter.extensions))
        let bad = ["普通.xml", "损坏.gp", "错误.pdf", "非曲谱.gpx", "伪装.mxl"].map { root.appendingPathComponent($0) }
        for url in bad { try Data("<note>hello</note>".utf8).write(to: url) }
        var urls = real
        for (index, url) in bad.enumerated() { urls.insert(url, at: 2 * index) }
        var ready = [IntakeEntry]()
        var failed = 0
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 540), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -3000, y: 15))
        window.orderBack(nil)
        for url in urls {
            let entry = await Intake.parse(url)
            guard let file = entry.file else {
                precondition(bad.contains(url) && entry.failure != nil, entry.failure ?? "unknown")
                failed += 1
                continue
            }
            precondition(real.contains(url))
            let tracks = file.score.tracks
            precondition(tracks.indices.contains(entry.track))
            host.rootView = AnyView(
                ImportPreview(score: file.score, track: .constant(entry.track)).id(entry.id).padding())
            try await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded()
            let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: image)
            let data = image.representation(using: .png, properties: [:])!
            precondition(data.count > 5000)
            try data.write(to: root.appendingPathComponent(url.pathExtension + ".png"))
            print(url.pathExtension, entry.summary, "tracks", tracks.count, "preview bytes", data.count)
            ready.append(entry)
        }
        // Dismissing previews never commits. Confirm only the first entry.
        host.rootView = AnyView(EmptyView())
        let before = try app.db!.imported()
        precondition(before.isEmpty && failed == bad.count && ready.count == real.count)
        try app.add(ready[0].file!, track: ready[0].track)
        let saved = try app.db!.imported()
        precondition(saved.count == 1 && saved[0].data == ready[0].file!.data)
        print("Mixed batch OK: 8 previews, 5 rejected, 1 saved, 7 discarded.")
    }
}
