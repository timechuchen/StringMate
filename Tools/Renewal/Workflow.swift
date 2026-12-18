import CryptoKit
import Darwin
import Foundation

struct RenewalIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct RenewalTarget: Decodable {
    let project: String
    let team: String
    let bundleID: String
    let deviceHash: String
    let model: String

    static func read() throws -> Self {
        guard let url = Bundle.main.url(forResource: "Target", withExtension: "plist") else {
            throw RenewalIssue("缺少本机配置，请重新构建续签工具。")
        }
        let target = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard target.bundleID == "com.stringmate.StringMate",
            target.deviceHash.count == 64, target.team.count == 10, target.project.hasPrefix("/")
        else {
            throw RenewalIssue("目标信息不完整，请重新构建工具。")
        }
        return target
    }

    func checkProject() throws {
        let base = URL(fileURLWithPath: project)
        let path = base.appendingPathComponent("StringMate.xcodeproj/project.pbxproj")
        guard let raw = try? Data(contentsOf: path),
            let plist = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? NSDictionary,
            let objects = plist["objects"] as? [String: NSDictionary],
            let app = objects.values.first(where: {
                $0["isa"] as? String == "PBXNativeTarget" && $0["name"] as? String == "StringMate"
            }),
            let config = app["buildConfigurationList"] as? String,
            let keys = objects[config]?["buildConfigurations"] as? [String],
            let release = keys.compactMap({ objects[$0] }).first(where: { $0["name"] as? String == "Release" }),
            let settings = release["buildSettings"] as? NSDictionary
        else {
            throw RenewalIssue("无法读取弦伴工程。请允许访问「文稿」，并保留原工程目录。\n" + project)
        }
        var selectedTeam = settings["DEVELOPMENT_TEAM"] as? String
        if selectedTeam == nil, let configID = release["baseConfigurationReference"] as? String,
            objects[configID]?["path"] as? String == "Build.xcconfig",
            let local = try? String(contentsOf: base.appendingPathComponent("Apple/Signing.local.xcconfig"), encoding: .utf8),
            local.trimmingCharacters(in: .whitespacesAndNewlines) == "DEVELOPMENT_TEAM = " + team
        {
            selectedTeam = team
        }
        guard selectedTeam == team,
            settings["PRODUCT_BUNDLE_IDENTIFIER"] as? String == bundleID,
            settings["CODE_SIGN_STYLE"] as? String == "Automatic"
        else {
            throw RenewalIssue("工程的团队、应用标识或自动签名设置有变。为保留 iPad 上的曲库，已停止操作。请在 Xcode 中恢复原来的 Personal Team 和应用标识。")
        }
    }

    static func hash(_ id: String) -> String {
        SHA256.hash(data: Data(id.uppercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct CommandResult {
    var code: Int32
    var data: Data
    var diagnostics: String
    var text: String { String(decoding: data, as: UTF8.self) }
}

protocol CommandRunner {
    func execute(_ tool: String, _ args: [String], timeout: TimeInterval) throws -> CommandResult
}

/// Keep subprocess arguments separate from user paths and never invoke a shell.
/// Large build logs and Xcode device JSON stay in a private temporary directory.
struct LocalCommands: CommandRunner {
    func execute(_ tool: String, _ args: [String], timeout: TimeInterval) throws -> CommandResult {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("StringMate-Renew-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let out = dir.appendingPathComponent("out")
        let err = dir.appendingPathComponent("err")
        for url in [out, err] { fm.createFile(atPath: url.path, contents: nil) }
        let stdout = try FileHandle(forWritingTo: out)
        let stderr = try FileHandle(forWritingTo: err)
        defer {
            try? stdout.close()
            try? stderr.close()
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = stdout
        p.standardError = stderr
        var env = ProcessInfo.processInfo.environment
        if fm.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild") {
            env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
        }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        try p.run()
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            if p.isRunning { p.terminate() }
            _ = finished.wait(timeout: .now() + 5)
            throw RenewalIssue(
                tool == "xcodebuild" ? "Xcode 响应超时。请检查网络、开发账号和钥匙串弹窗，然后重试。" : "等待 iPad 超时。请解锁设备、检查数据线后重试。")
        }
        return try CommandResult(
            code: p.terminationStatus, data: Data(contentsOf: out),
            diagnostics: String(decoding: Data(contentsOf: err), as: UTF8.self))
    }
}

enum RenewalStep: Int, CaseIterable {
    case connect, build, verify, install, confirm
    var title: String { ["连接设备", "编译签名", "校验签名", "覆盖安装", "核对结果"][rawValue] }
}
struct RenewalEvent {
    var step: RenewalStep
    var text: String
    var current: Date?
    var candidate: Date?
    init(_ step: RenewalStep, _ text: String, current: Date? = nil, candidate: Date? = nil) {
        self.step = step
        self.text = text
        self.current = current
        self.candidate = candidate
    }
}

struct RenewalOutcome {
    enum Kind { case inspected, unchanged, missingProfile, renewed, installed }
    let kind: Kind
    let before: Date?
    let after: Date?
    let detail: String
    var title: String {
        switch kind {
        case .inspected: return "已检查 iPad"
        case .unchanged: return "仍在有效期内"
        case .missingProfile: return "未找到原签名"
        case .renewed: return "续签成功"
        case .installed: return "已安装并核验"
        }
    }
}

struct DeviceApp {
    let version: String
    let build: String
    let dataPath: String?
}

struct PadRenewal {
    typealias JSON = [String: Any]
    let target: RenewalTarget
    var commands: CommandRunner = LocalCommands()
    var verify: (URL, String, String, String, Date) throws -> VerifiedSignature = { app, team, bundle, id, now in
        try RenewalVerifier.verify(app: app, team: team, bundleID: bundle, udid: id, now: now)
    }
    var report: (RenewalEvent) -> Void = { _ in }
    var base: URL { URL(fileURLWithPath: target.project) }

    static func date(_ string: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }

    static func diagnose(_ result: CommandResult, fallback: String) -> RenewalIssue {
        let log = result.diagnostics + "\n" + result.text
        let problem = log.lowercased()
        let suggestions: [([String], String)] = [
            (["developer mode disabled", "developer mode is disabled"], "在 iPad 的「设置 → 隐私与安全性」中开启开发者模式。重启后再次确认。"),
            (
                ["device is locked", "device was locked", "passcode", "unlock the device", "device locked"],
                "请解锁 iPad，保持屏幕亮起后重试。"
            ),
            (["license agreement", "license has not", "first launch"], "请打开 Xcode，完成首次设置并确认许可，然后重试。"),
            (
                ["account session", "authentication", "no accounts", "log in", "sign in", "unable to log in"],
                "请在 Xcode → Settings → Apple Accounts 登录原来的 Apple 账户，再重试。"
            ),
            (
                ["user canceled", "user cancelled", "errsec", "keychain", "codesign failed"],
                "请在 Mac 上确认开发签名的钥匙串授权，然后重试。"
            ),
            (
                ["cannot be registered", "bundle identifier is not available"],
                "原应用标识暂时无法签名。请核对 Xcode 的个人团队，保留原标识和 iPad 上的弦伴。"
            ),
            (
                ["maximum number", "maximum app id", "maximum limit", "provisioning profiles are limited"],
                "Apple 的免费签名额度已达上限，请等额度恢复后重试。"
            ),
            (
                ["network", "communication with apple", "timed out", "could not connect"],
                "请检查网络、iPad 连接和 Xcode 的 Apple 账户状态后重试。"
            ),
            (
                ["provisioning profile", "no profiles for", "requires a development team", "signing certificate"],
                "Xcode 未取得可用的开发签名。请检查原账户和个人团队，并保持 iPad 已解锁。"
            ),
            (["no space left", "not enough space", "insufficient storage"], "请检查 Mac 与 iPad 的剩余储存空间。"),
            (["developer directory", "unable to find utility", "requires xcode"], "请安装并打开完整版 Xcode，确保 iOS 开发工具可用。"),
        ]
        let line = log.split(separator: "\n").first(where: { $0.lowercased().contains("error:") })
        let hint = suggestions.first(where: { $0.0.contains(where: problem.contains) })?.1
        if let hint { return RenewalIssue(hint) }
        if let line { return RenewalIssue(fallback + "\n" + String(line.prefix(220))) }
        return RenewalIssue(fallback)
    }

    func device(_ args: [String], timeout: Int = 25) throws -> JSON {
        let r = try commands.execute(
            "xcrun", ["devicectl"] + args + ["--timeout", "\(timeout)", "--json-output", "-", "--quiet"],
            timeout: Double(timeout + 12))
        guard r.code == 0, let object = try? JSONSerialization.jsonObject(with: r.data) as? JSON,
            let result = object["result"] as? JSON
        else {
            throw Self.diagnose(r, fallback: "Xcode 无法与 iPad 通信。请用数据线连接，解锁并信任这台 Mac。")
        }
        return result
    }

    func getPad() throws -> String {
        let devices = try device(["list", "devices"])["devices"] as? [JSON] ?? []
        for d in devices {
            guard let h = d["hardwareProperties"] as? JSON, h["deviceType"] as? String == "iPad",
                let id = h["udid"] as? String, RenewalTarget.hash(id) == target.deviceHash
            else { continue }
            let connection = d["connectionProperties"] as? JSON
            let props = d["deviceProperties"] as? JSON
            guard connection?["pairingState"] as? String == "paired" else {
                throw RenewalIssue("请在 iPad 上点「信任此电脑」，然后重试。")
            }
            if props?["developerModeStatus"] as? String == "disabled" {
                throw RenewalIssue("请在 iPad 的「设置 → 隐私与安全性」中开启开发者模式，重启后再次确认。")
            }
            try checkUnlocked(id)
            return id
        }
        throw RenewalIssue("未找到绑定的 iPad。请用数据线连接安装过弦伴的 iPad Pro，解锁后点「重试」。")
    }
    func checkUnlocked(_ id: String) throws {
        let lock = try device(["device", "info", "lockState", "--device", id])
        guard lock["passcodeRequired"] as? Bool == false, lock["unlockedSinceBoot"] as? Bool != false else {
            throw RenewalIssue("iPad 处于锁定状态。请解锁并保持连接，然后重试。")
        }
    }
    func app(_ id: String) throws -> DeviceApp {
        let values = try device([
            "device", "info", "apps", "--device", id, "--include-container-paths", "--bundle-id", target.bundleID,
        ])
        guard let matches = values["apps"] as? [JSON],
            let item = matches.first(where: { $0["bundleIdentifier"] as? String == target.bundleID }),
            item["builtByDeveloper"] as? Bool == true,
            let version = item["version"] as? String, let build = item["bundleVersion"] as? String
        else {
            throw RenewalIssue("在这台 iPad 上找不到原开发版弦伴。请检查设备和应用，续签工具不会卸载或替换其他应用。")
        }
        return DeviceApp(version: version, build: build, dataPath: item["dataContainerPath"] as? String)
    }

    func expires(_ id: String) throws -> Date? {
        let result = try device([
            "device", "profile", "list", "--type", "provisioning", "--device", id, "--search", target.bundleID,
        ])
        guard let profiles = result["provisioningProfiles"] as? [JSON] else {
            throw RenewalIssue("无法确定设备上的签名状态，请检查 Xcode 是否为当前版本。")
        }
        let dates = try profiles.compactMap { p -> Date? in
            guard let name = p["name"] as? String, name == target.bundleID || name.hasSuffix(": " + target.bundleID)
            else { return nil }
            guard p["teamIdentifier"] as? String == target.team else {
                throw RenewalIssue("iPad 上的开发团队与原工程不一致，为保护原数据已停止。")
            }
            guard let raw = p["expirationDate"] as? String, let date = Self.date(raw) else {
                throw RenewalIssue("无法核对设备描述文件的到期日。")
            }
            return date
        }
        return dates.max()
    }

    func run(
        checkOnly: Bool = false, allowSameDate: Bool = false, buildOnly: Bool = false, allowMissingProfile: Bool = false
    ) throws -> RenewalOutcome {
        report(.init(.connect, "正在识别已绑定的 iPad，请保持设备解锁。"))
        try target.checkProject()
        let fm = FileManager.default
        let build = base.appendingPathComponent(".build")
        try fm.createDirectory(at: build, withIntermediateDirectories: true)
        let lock = open(
            build.appendingPathComponent("pad-renewal.lock").path,
            O_CREAT | O_RDWR | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard lock >= 0 else { throw RenewalIssue("另一项续签正在进行，或弦伴工程目录无法写入。") }
        defer { close(lock) }
        let pad = try getPad()
        let original = try app(pad)
        let old = try expires(pad)
        if checkOnly {
            return RenewalOutcome(
                kind: .inspected, before: old, after: old, detail: "已找到弦伴 \(original.version)，本次未编译或安装。")
        }
        if old == nil && !allowMissingProfile && !buildOnly {
            return RenewalOutcome(
                kind: .missingProfile, before: nil, after: nil,
                detail: "找到了弦伴，但 iPad 上没有匹配的描述文件，无法核对原开发团队和到期日。请确认这是用原个人团队安装的弦伴。")
        }
        report(.init(.build, "Xcode 正在为这台 iPad 编译弦伴并申请签名。请留意 Mac 的授权提示。", current: old))
        let derived = build.appendingPathComponent("PadDerived")
        let package = derived.appendingPathComponent("Build/Products/Release-iphoneos/StringMate.app")
        let r = try commands.execute(
            "xcodebuild",
            [
                "-project", base.appendingPathComponent("StringMate.xcodeproj").path,
                "-scheme", "StringMate", "-configuration", "Release", "-destination", "platform=iOS,id=" + pad,
                "-destination-timeout", "45", "-derivedDataPath", derived.path, "-allowProvisioningUpdates",
                "-allowProvisioningDeviceRegistration", "-quiet", "build",
            ], timeout: 900)
        guard r.code == 0 else { throw Self.diagnose(r, fallback: "Xcode 没有完成签名。请打开工程检查签名设置。") }
        report(.init(.verify, "正在核对开发团队、iPad、有效期和内置录音。", current: old))
        let signed = try verify(package, target.team, target.bundleID, pad, Date())
        let next = signed.expires
        let versionOrder = signed.version.compare(original.version, options: .numeric)
        guard versionOrder != .orderedAscending,
            versionOrder != .orderedSame || signed.build.compare(original.build, options: .numeric) != .orderedAscending
        else { throw RenewalIssue("iPad 安装的版本更新。已阻止降级，请先更新本机工程。") }
        if let old {
            if next < old { throw RenewalIssue("新签名会缩短可用时间，已保留 iPad 上的版本。") }
            if next == old && !allowSameDate {
                return RenewalOutcome(
                    kind: .unchanged, before: old, after: old,
                    detail: "Xcode 沿用了原签名，有效期未延长。已跳过重装，可在临近到期或到期后重试。")
            }
        }
        if buildOnly {
            return RenewalOutcome(
                kind: .inspected, before: old, after: old, detail: "编译和签名校验已通过，未安装。新包到期日为 " + next.formatted())
        }
        // Recheck device and installed identity after a possibly lengthy build.
        try checkUnlocked(pad)
        let recent = try app(pad)
        guard original.version == recent.version, original.build == recent.build,
            original.dataPath == recent.dataPath, try expires(pad) == old, next > Date()
        else { throw RenewalIssue("签名或 iPad 上的应用在编译期间发生变化，请重新检查。") }
        report(.init(.install, "正在覆盖安装弦伴 \(signed.version)。请保持连接，不要退出工具。", current: old, candidate: next))
        _ = try device(["device", "install", "app", "--device", pad, package.path], timeout: 150)
        report(.init(.confirm, "正在从 iPad 读取安装结果和签名到期日。", current: old, candidate: next))
        var seen: DeviceApp?
        var actual: Date?
        for attempt in 0..<4 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 1.5) }
            seen = try? app(pad)
            actual = try? expires(pad)
            if seen?.version == signed.version && seen?.build == signed.build && actual == next { break }
        }
        guard let seen, seen.version == signed.version, seen.build == signed.build, actual == next else {
            throw RenewalIssue("安装命令已完成，但未能核对 iPad 上的版本和到期日。请保持连接并重新检查，无需删除弦伴。")
        }
        let detail =
            original.dataPath != nil && seen.dataPath == original.dataPath
            ? "弦伴 \(signed.version) 已安装，仍使用原来的数据目录。可以在 iPad 上打开弦伴。"
            : "已核对弦伴 \(signed.version) 和到期日。请在 iPad 上打开弦伴，检查个人曲库和进度。"
        return RenewalOutcome(
            kind: old.map { $0 < next } == true ? .renewed : .installed, before: old, after: actual, detail: detail)
    }
}
