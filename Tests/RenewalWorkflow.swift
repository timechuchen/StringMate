import Darwin
import Foundation

// Standalone CLI. Every command and signature inspection is intercepted in memory.
// All file activity is limited to a fresh test directory, including the project lock.
@main enum RenewalWorkflowTests {
    private enum Scenario: String, CaseIterable {
        case inspect, buildOnly, reuse, acceptSameDate, renewExpired, shortened, projectMismatch, busy
        case wrongDevice, unpaired, developerOff, locked, absent, notDevelopment
        case missingProfile, confirmedRecovery
        case wrongTeam, unreadableDate, buildFailed, verificationFailed, earlierVersion, earlierBuild
        case relocked, appChanged, profileChanged, installFailed, staleVersion, staleProfile, delayedConfirmation
    }
    private enum Action: String { case devices, lock, app, profile, build, verify, install }
    private struct Unexpected: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private final class Fixture: CommandRunner {
        typealias JSON = [String: Any]
        let test: Scenario
        let root: URL
        let device = "SYNTHETIC-IPAD-FOR-UNIT-TESTS"
        let team = "MOCKTEAM00"
        let bundle = "com.stringmate.StringMate"
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        var before: Date {
            now.addingTimeInterval(test == .renewExpired ? -3600 : 2 * 86400)
        }
        var after: Date {
            switch test {
            case .reuse, .acceptSameDate: return before
            case .shortened: return before.addingTimeInterval(-3600)
            default: return now.addingTimeInterval(6 * 86400)
            }
        }
        var newVersion: String {
            switch test {
            case .earlierVersion: return "1.8"
            case .earlierBuild: return "1.9"
            default: return "1.10"
            }
        }
        var newBuild: String { test == .earlierBuild ? "9" : "11" }
        var target: RenewalTarget {
            RenewalTarget(
                project: root.path, team: team, bundleID: bundle,
                deviceHash: RenewalTarget.hash(device.lowercased()), model: "Simulated iPad")
        }
        var expectedApp: URL {
            root.appendingPathComponent(".build/PadDerived/Build/Products/Release-iphoneos/StringMate.app")
        }
        var actions = [Action]()
        var events = [RenewalEvent]()
        var installed: Bool { actions.contains(.install) }
        var built: Bool { actions.contains(.build) }
        var confirmations = 0

        init(_ test: Scenario, _ root: URL) throws {
            self.test = test
            self.root = root
            let dir = root.appendingPathComponent("StringMate.xcodeproj")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let settings: JSON = [
                "DEVELOPMENT_TEAM": team, "PRODUCT_BUNDLE_IDENTIFIER": bundle,
                "CODE_SIGN_STYLE": test == .projectMismatch ? "Manual" : "Automatic",
            ]
            let objects: JSON = [
                "Target": ["isa": "PBXNativeTarget", "name": "StringMate", "buildConfigurationList": "Configs"],
                "Configs": ["buildConfigurations": ["Debug", "Release"]],
                "Debug": ["name": "Debug", "buildSettings": [:]] as JSON,
                "Release": ["name": "Release", "buildSettings": settings] as JSON,
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["objects": objects], format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent("project.pbxproj"))
        }

        func verify(_ url: URL, _ actualTeam: String, _ actualBundle: String, _ id: String, _ time: Date) throws
            -> VerifiedSignature
        {
            precondition(actions.last == .build && url.path == expectedApp.path)
            precondition(actualTeam == team && actualBundle == bundle && id == device)
            actions.append(.verify)
            if test == .verificationFailed { throw RenewalIssue("测试签名不匹配") }
            return VerifiedSignature(
                created: time.addingTimeInterval(-60), expires: after, version: newVersion, build: newBuild)
        }

        func execute(_ tool: String, _ args: [String], timeout: TimeInterval) throws -> CommandResult {
            func value(_ flag: String) -> String? {
                guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
                return args[i + 1]
            }
            func result(_ json: JSON) throws -> CommandResult {
                let data = try JSONSerialization.data(withJSONObject: ["result": json])
                return CommandResult(code: 0, data: data, diagnostics: "")
            }
            precondition(timeout > 0)
            if tool == "xcodebuild" {
                precondition(!built && !installed && args.contains("build"))
                precondition(value("-project") == root.appendingPathComponent("StringMate.xcodeproj").path)
                precondition(value("-configuration") == "Release" && value("-scheme") == "StringMate")
                precondition(value("-destination") == "platform=iOS,id=" + device)
                precondition(value("-derivedDataPath") == root.appendingPathComponent(".build/PadDerived").path)
                precondition(args.contains("-allowProvisioningUpdates"))
                actions.append(.build)
                if test == .buildFailed {
                    return CommandResult(code: 65, data: Data(), diagnostics: "error: authentication failed")
                }
                return CommandResult(code: 0, data: Data(), diagnostics: "")
            }
            precondition(tool == "xcrun" && args.first == "devicectl" && value("--json-output") == "-")
            if args.starts(with: ["devicectl", "list", "devices"]) {
                actions.append(.devices)
                func pad(_ id: String, _ type: String) -> JSON {
                    [
                        "hardwareProperties": ["deviceType": type, "udid": id],
                        "connectionProperties": ["pairingState": test == .unpaired ? "unpaired" : "paired"],
                        "deviceProperties": ["developerModeStatus": test == .developerOff ? "disabled" : "enabled"],
                    ]
                }
                // A different iPad must never be picked just because it appears first.
                var list = [pad("UNRELATED", "iPad")]
                list.append(pad(device, test == .wrongDevice ? "iPhone" : "iPad"))
                return try result(["devices": list])
            }
            precondition(value("--device") == device)
            switch Array(args.prefix(4)) {
            case ["devicectl", "device", "info", "lockState"]:
                actions.append(.lock)
                let locked = test == .locked || (test == .relocked && built)
                return try result(["passcodeRequired": locked, "unlockedSinceBoot": true])
            case ["devicectl", "device", "info", "apps"]:
                precondition(value("--bundle-id") == bundle)
                actions.append(.app)
                if installed { confirmations += 1 }
                let updated =
                    installed && test != .staleVersion && !(test == .delayedConfirmation && confirmations == 1)
                let changed = test == .appChanged && built
                let app: JSON = [
                    "bundleIdentifier": bundle, "builtByDeveloper": test != .notDevelopment,
                    "version": updated ? newVersion : "1.9",
                    "bundleVersion": updated ? newBuild : "10",
                    "dataContainerPath": changed ? "/test/other" : "/test/original",
                ]
                return try result(["apps": test == .absent ? [] : [app]])
            case ["devicectl", "device", "profile", "list"]:
                precondition(value("--search") == bundle && value("--type") == "provisioning")
                actions.append(.profile)
                if !installed && (test == .missingProfile || test == .confirmedRecovery) {
                    return try result(["provisioningProfiles": [] as [JSON]])
                }
                let expiry = (installed && test != .staleProfile) || (built && test == .profileChanged) ? after : before
                let iso = ISO8601DateFormatter()
                if installed { iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
                let profile: JSON = [
                    "name": "iOS Team Provisioning Profile: " + bundle,
                    "teamIdentifier": test == .wrongTeam ? "OTHERTEAM0" : team,
                    "expirationDate": test == .unreadableDate ? "invalid" : iso.string(from: expiry),
                ]
                let unrelated: JSON = ["name": bundle + ".unrelated", "teamIdentifier": "OTHERTEAM0"]
                return try result(["provisioningProfiles": [unrelated, profile]])
            case ["devicectl", "device", "install", "app"]:
                precondition(!installed && actions.contains(.verify) && args.contains(expectedApp.path))
                actions.append(.install)
                if test == .installFailed {
                    return CommandResult(code: 1, data: Data(), diagnostics: "error: device is locked")
                }
                return try result(["installedApplications": [["bundleIdentifier": bundle]]])
            default:
                preconditionFailure("Unexpected devicectl operation in \(test.rawValue)")
            }
        }

        func check() throws {
            var lock: Int32 = -1
            defer { if lock >= 0 { close(lock) } }
            if test == .busy {
                let build = root.appendingPathComponent(".build")
                try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
                lock = open(
                    build.appendingPathComponent("pad-renewal.lock").path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK,
                    0o600)
                precondition(lock >= 0)
            }
            let workflow = PadRenewal(
                target: target, commands: self, verify: verify, report: { self.events.append($0) })
            let read: [Action] = [.devices, .lock, .app, .profile]
            let verified = read + [.build, .verify]
            let ready = verified + [.lock, .app, .profile]
            func expect(_ expected: [Action]) throws {
                guard actions == expected else {
                    throw Unexpected("\(test.rawValue) 执行顺序错误，实际为 \(actions.map(\.rawValue))")
                }
            }
            func expectFailure(_ message: String, _ expected: [Action]) throws {
                do {
                    _ = try workflow.run()
                    throw Unexpected("\(test.rawValue) 应拒绝操作")
                } catch let failure as RenewalIssue {
                    guard failure.message.contains(message) else {
                        throw Unexpected("\(test.rawValue) 失败原因不符，\(failure.message)")
                    }
                }
                try expect(expected)
            }
            switch test {
            case .projectMismatch: try expectFailure("自动签名", [])
            case .busy: try expectFailure("另一项续签", [])
            case .wrongDevice: try expectFailure("未找到绑定", [.devices])
            case .unpaired: try expectFailure("信任", [.devices])
            case .developerOff: try expectFailure("开发者模式", [.devices])
            case .locked: try expectFailure("解锁", [.devices, .lock])
            case .absent, .notDevelopment: try expectFailure("原开发版", [.devices, .lock, .app])
            case .wrongTeam: try expectFailure("开发团队", read)
            case .unreadableDate: try expectFailure("到期日", read)
            case .buildFailed: try expectFailure("登录", read + [.build])
            case .verificationFailed: try expectFailure("测试签名", verified)
            case .earlierBuild, .earlierVersion: try expectFailure("降级", verified)
            case .shortened: try expectFailure("缩短", verified)
            case .relocked: try expectFailure("解锁", verified + [.lock])
            case .appChanged: try expectFailure("发生变化", verified + [.lock, .app])
            case .profileChanged: try expectFailure("发生变化", ready)
            case .installFailed: try expectFailure("解锁", ready + [.install])
            case .staleVersion, .staleProfile:
                try expectFailure(
                    "未能核对", ready + [.install] + Array(repeating: [Action.app, .profile], count: 4).flatMap { $0 })
            case .inspect:
                let outcome = try workflow.run(checkOnly: true)
                try expect(read)
                precondition(outcome.kind == .inspected && outcome.before == before && outcome.after == before)
            case .missingProfile:
                let outcome = try workflow.run()
                try expect(read)
                precondition(outcome.kind == .missingProfile && outcome.before == nil && outcome.after == nil)
            case .confirmedRecovery:
                let outcome = try workflow.run(allowMissingProfile: true)
                try expect(ready + [.install, .app, .profile])
                precondition(outcome.kind == .installed && outcome.before == nil && outcome.after == after)
            case .buildOnly:
                let outcome = try workflow.run(buildOnly: true)
                try expect(verified)
                precondition(outcome.kind == .inspected && outcome.before == before && outcome.after == before)
                precondition(events.map(\.step) == [.connect, .build, .verify])
            case .reuse:
                let outcome = try workflow.run()
                try expect(verified)
                precondition(outcome.kind == .unchanged && outcome.before == before && outcome.after == before)
                precondition(!events.contains { $0.step == .install })
            case .renewExpired, .acceptSameDate, .delayedConfirmation:
                let outcome = try workflow.run(allowSameDate: test == .acceptSameDate)
                let attempts = test == .delayedConfirmation ? 2 : 1
                try expect(
                    ready + [.install] + Array(repeating: [Action.app, .profile], count: attempts).flatMap { $0 })
                precondition(outcome.kind == (test == .acceptSameDate ? .installed : .renewed))
                precondition(outcome.before == before && outcome.after == after)
                precondition(outcome.detail.contains("原来的数据目录"))
                precondition(events.map(\.step) == RenewalStep.allCases)
                precondition(events.last?.current == before && events.last?.candidate == after)
            }
        }
    }

    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("续签 测试 " + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        for test in Scenario.allCases {
            let fixture = try Fixture(test, dir.appendingPathComponent(test.rawValue))
            try fixture.check()
        }
        print("续签工作流通过 \(Scenario.allCases.count) 项模拟测试，未调用 Xcode、设备或签名服务。")
    }
}
