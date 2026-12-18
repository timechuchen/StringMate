import AppKit
import SwiftUI

private func localDate(_ value: Date?) -> String {
    guard let value else { return "暂未读取" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "yyyy 年 M 月 d 日  HH:mm"
    return f.string(from: value)
}

@MainActor final class RenewalModel: ObservableObject {
    @Published var event = RenewalEvent(.connect, "准备检查 iPad")
    @Published var outcome: RenewalOutcome?
    @Published var failure: String?
    @Published var busy = false
    @Published var model = "iPad Pro"
    var heading: String {
        if failure != nil { return "需要处理" }
        if let outcome { return outcome.title }
        return event.step.title + "中"
    }
    var detail: String { failure ?? outcome?.detail ?? event.text }
    var date: Date? { outcome?.after ?? event.current }
    var missingProfile: Bool { outcome?.kind == .missingProfile }
    var showInstall: Bool { outcome?.kind == .unchanged || missingProfile }
    func start(sameDate: Bool = false, allowMissingProfile: Bool = false) {
        guard !busy else { return }
        busy = true
        failure = nil
        outcome = nil
        event = RenewalEvent(.connect, "请将原 iPad 与 Mac 连接，保持设备解锁。")
        let target: RenewalTarget
        do {
            target = try RenewalTarget.read()
            model = target.model
        } catch {
            failure = error.localizedDescription
            busy = false
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let workflow = PadRenewal(
                target: target,
                report: { step in
                    DispatchQueue.main.async { self.event = step }
                })
            do {
                let result = try workflow.run(allowSameDate: sameDate, allowMissingProfile: allowMissingProfile)
                DispatchQueue.main.async {
                    self.outcome = result
                    self.busy = false
                }
            } catch {
                let reason = error.localizedDescription
                DispatchQueue.main.async {
                    self.failure = reason
                    self.busy = false
                }
            }
        }
    }
}

private typealias ViewState<T> = SwiftUI.State<T>
struct RenewView: View {
    @ObservedObject var state: RenewalModel
    @Environment(\.colorScheme) private var scheme
    @ViewState private var confirm = false
    private var tint: Color {
        if state.failure != nil || state.missingProfile { return .orange }
        if state.outcome?.kind == .renewed || state.outcome?.kind == .installed { return .green }
        return scheme == .dark ? Color(red: 0.35, green: 0.78, blue: 1) : Color(red: 0.02, green: 0.43, blue: 0.76)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().scaledToFit().frame(
                    width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("弦伴一键续签").font(.system(size: 20, weight: .semibold))
                    Text("StringMate").font(.system(.subheadline, design: .rounded)).foregroundStyle(.secondary)
                }
                Spacer()
                Label(state.model, systemImage: "ipad").font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 9) {
                    if state.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(
                            systemName: state.failure != nil || state.missingProfile
                                ? "exclamationmark.circle.fill"
                                : state.showInstall ? "clock.badge.checkmark" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(tint).font(.title2)
                    }
                    Text(state.heading).font(.title3.bold())
                }
                if let date = state.date {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("iPad 签名有效至 · 本地时间").font(.caption).foregroundStyle(.secondary)
                        Text(localDate(date)).font(.system(size: 25, weight: .medium, design: .rounded))
                            .monospacedDigit()
                        if let old = state.outcome?.before, old < date {
                            Text("上次到期日  " + localDate(old)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(state.detail).font(.body).lineSpacing(3).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19))
                .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.35)))
            if state.busy {
                HStack(spacing: 7) {
                    ForEach(RenewalStep.allCases, id: \.rawValue) { phase in
                        VStack(spacing: 8) {
                            Capsule().fill(
                                phase.rawValue <= state.event.step.rawValue ? tint : Color.secondary.opacity(0.2)
                            )
                            .frame(height: 4)
                            Text(phase.title).font(.caption)
                                .foregroundStyle(phase == state.event.step ? tint : Color.secondary)
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                if state.busy {
                    Text("请保持连接，完成后会在这里显示结果。").foregroundStyle(.secondary).font(.callout)
                } else {
                    if state.showInstall {
                        Button(state.missingProfile ? "确认原团队并继续…" : "仍要覆盖安装…") { confirm = true }.buttonStyle(.link)
                    } else if state.failure != nil {
                        Button("打开工程") {
                            if let target = try? RenewalTarget.read() {
                                NSWorkspace.shared.open(
                                    URL(fileURLWithPath: target.project).appendingPathComponent("StringMate.xcodeproj"))
                            }
                        }.buttonStyle(.link)
                    }
                    Spacer()
                    if state.failure != nil {
                        Button("关闭") { NSApp.terminate(nil) }
                        Button("重试") { state.start() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        Button("完成") { NSApp.terminate(nil) }.buttonStyle(.borderedProminent).keyboardShortcut(
                            .defaultAction)
                    }
                }
            }.controlSize(.large)
        }.padding(.horizontal, 27).padding(.vertical, 25).frame(width: 476)
            .background {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color(red: 0.06, green: 0.16, blue: 0.23), Color(nsColor: .windowBackgroundColor)]
                        : [Color(red: 0.83, green: 0.94, blue: 1), Color(red: 0.96, green: 0.98, blue: 1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ).ignoresSafeArea()
            }
            .alert("用本机版本覆盖安装？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button("覆盖安装") {
                    state.start(sameDate: !state.missingProfile, allowMissingProfile: state.missingProfile)
                }
            } message: {
                Text(
                    state.missingProfile
                        ? "仅当你确认 iPad 上的弦伴是用本机原个人团队安装的，才继续。工具会校验新签名，并尝试原位安装。请勿删除原应用。"
                        : "仅在需要更新弦伴时使用。相同签名不会延长有效期。请先在 iPad 上结束练习并备份重要记录。")
            }
    }
}

@MainActor final class RenewalDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = RenewalModel()
    var window: NSWindow!
    func makeWindow() {
        let controller = NSHostingController(rootView: RenewView(state: state))
        controller.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        window = NSWindow(contentViewController: controller)
        window.title = "弦伴一键续签"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出弦伴一键续签", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(NSMenuItem())
        menu.items[0].submenu = appMenu
        NSApp.mainMenu = menu
        window.center()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        makeWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        state.start()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if state.busy {
            NSSound.beep()
            return false
        }
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        state.busy ? .terminateCancel : .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

#if !TESTING
    @main enum RenewMain {
        @MainActor static func main() {
            let args = CommandLine.arguments
            if args.contains("--check") || args.contains("--renew") || args.contains("--dry-run") {
                do {
                    let target = try RenewalTarget.read()
                    let tool = PadRenewal(
                        target: target,
                        report: {
                            print($0.step.title)
                            fflush(stdout)
                        })
                    let result = try tool.run(
                        checkOnly: args.contains("--check"), buildOnly: args.contains("--dry-run"))
                    print(result.title, localDate(result.after), result.detail)
                    if result.kind == .missingProfile { exit(2) }
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
                return
            }
            let app = NSApplication.shared
            let delegate = RenewalDelegate()
            app.setActivationPolicy(.regular)
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
    }
#endif
