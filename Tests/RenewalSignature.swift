import Foundation

@main enum RenewalSignatureChecks {
    private enum Problem: Error { case fixture, unexpectedSuccess }
    static func main() {
        do { try check() } catch {
            if let message = (error as? LocalizedError)?.errorDescription {
                print(message)
            } else {
                print("续签测试失败，未输出描述文件或设备信息。")
            }
            exit(1)
        }
    }

    private static func check() throws {
        let app = URL(
            fileURLWithPath: CommandLine.arguments.dropFirst().first
                ?? ".build/PadDerived/Build/Products/Release-iphoneos/StringMate.app")
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let p = Process()
        let output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["cms", "-D", "-i", app.appendingPathComponent("embedded.mobileprovision").path]
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
            let profile = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let team = (profile["TeamIdentifier"] as? [String])?.first,
            let udid = (profile["ProvisionedDevices"] as? [String])?.first,
            let info = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any],
            let bundle = info["CFBundleIdentifier"] as? String
        else { throw Problem.fixture }
        let verified = try RenewalVerifier.verify(app: app, team: team, bundleID: bundle, udid: udid)
        guard profile["ExpirationDate"] as? Date == verified.expires,
            profile["CreationDate"] as? Date == verified.created,
            info["CFBundleVersion"] as? String == verified.build,
            info["CFBundleShortVersionString"] as? String == verified.version
        else { throw Problem.fixture }
        print("实际签名、内嵌描述文件、版本和 19 份原始录音通过。")
        let copy = tmp.appendingPathComponent("StringMate.app")
        try fm.copyItem(at: app, to: copy)
        func reject(
            _ expected: String, _ wrongTeam: String? = nil, id: String? = nil, device: String? = nil, now: Date = Date()
        ) throws {
            do {
                _ = try RenewalVerifier.verify(
                    app: copy, team: wrongTeam ?? team, bundleID: id ?? bundle, udid: device ?? udid, now: now)
            } catch let e as LocalizedError {
                guard e.localizedDescription.contains(expected) else { throw e }
                return
            }
            throw Problem.unexpectedSuccess
        }
        try reject("团队", "WRONG")
        try reject("应用标识", id: "example.invalid")
        try reject("未授权", device: "INVALID")
        try reject("尚未生效", now: verified.created.addingTimeInterval(-1))
        try reject("已过期", now: verified.expires)
        let resources = copy.appendingPathComponent("_CodeSignature/CodeResources")
        let signature = try Data(contentsOf: resources)
        try Data().write(to: resources, options: .atomic)
        try reject("校验失败")
        try signature.write(to: resources, options: .atomic)
        let audio = copy.appendingPathComponent("Assets/Audio/sm-174c194fe64f6a34.m4a")
        try Data("bad".utf8).write(to: audio, options: .atomic)
        try reject("录音")
        try fm.removeItem(at: audio)
        try reject("录音")
        let profileURL = copy.appendingPathComponent("embedded.mobileprovision")
        try Data("bad".utf8).write(to: profileURL, options: .atomic)
        try reject("描述文件")
        try fm.removeItem(at: profileURL)
        try reject("未找到")
        var invalid = info
        invalid["UIDeviceFamily"] = [1]
        try PropertyListSerialization.data(fromPropertyList: invalid, format: .binary, options: 0)
            .write(to: copy.appendingPathComponent("Info.plist"), options: .atomic)
        try reject("不支持")
        print("11 项反例均拒绝，测试副本已隔离。")
    }
}
