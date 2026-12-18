import AppKit
import SwiftUI

/// Render the same window controller used by the .app without installing on the device.
@main enum WindowCheck {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.applicationIconImage = NSImage(contentsOfFile: "Apple/StringMate.icns")
        let delegate = RenewalDelegate()
        delegate.makeWindow()
        let window = delegate.window!
        window.setFrameOrigin(.init(x: -3300, y: 60))
        window.orderBack(nil)
        let state = delegate.state
        func snapshot(_ name: String) throws {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            let rect = view.bounds
            print(name, rect, view.fittingSize)
            guard let image = view.bitmapImageRepForCachingDisplay(in: rect) else { throw RenewalIssue("window check") }
            view.cacheDisplay(in: rect, to: image)
            try image.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: ".build/renew-" + name + ".png"))
        }
        state.busy = true
        try snapshot("connect")
        state.event = RenewalEvent(.build, "Xcode 正在为这台 iPad 编译弦伴并申请签名。请留意 Mac 的授权提示。", current: Date())
        try snapshot("build")
        state.busy = false
        state.outcome = RenewalOutcome(
            kind: .unchanged, before: Date(), after: Date(), detail: "Xcode 沿用了原签名，有效期未延长。已跳过重装，可在临近到期或到期后重试。")
        try snapshot("same")
        state.outcome = nil
        state.failure = "请解锁 iPad，保持屏幕亮起后重试。"
        try snapshot("issue")
    }
}
