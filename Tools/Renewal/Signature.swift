import CryptoKit
import Foundation
import Security

struct VerifiedSignature {
    let created: Date
    let expires: Date
    let version: String
    let build: String
}

enum RenewalVerifier {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }
    private typealias Plist = [String: Any]
    private static func readPlist(_ data: Data, _ reason: String) throws -> Plist {
        guard let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Plist
        else { throw Failure(reason) }
        return fields
    }
    // Never include subprocess output in errors. Profiles contain device and signing identities.
    private static func run(_ path: String, _ arguments: [String], _ reason: String) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw Failure(reason) }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure(reason) }
        return output
    }
    private static func regular(_ file: URL) -> Bool {
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values?.isRegularFile == true && values?.isSymbolicLink == false
    }
    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func verifyAudio(_ folder: URL) throws {
        let failure = Failure("内置的 19 份录音缺失或与原版不符，请检查资源后重新构建。")
        guard
            let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter({ $0.lowercased().hasSuffix(".m4a") }), names.count == 19
        else { throw failure }
        var lines = [String]()
        for name in names {
            let file = folder.appendingPathComponent(name)
            guard regular(file), let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw failure }
            lines.append(hash(data) + "  " + name + "\n")
        }
        // From Assets/Audio: shasum -a 256 sm-*.m4a | LC_ALL=C sort | shasum -a 256
        guard
            hash(Data(lines.sorted().joined().utf8))
                == "0d56c89a759dd825d38ff74644c7d21f1a87f983c4c4684b997eae0ea1c2289e"
        else { throw failure }
    }
    static func verify(app: URL, team: String, bundleID: String, udid: String, now: Date = Date()) throws
        -> VerifiedSignature
    {
        let infoURL = app.appendingPathComponent("Info.plist")
        let profileURL = app.appendingPathComponent("embedded.mobileprovision")
        guard app.isFileURL, !team.isEmpty, !bundleID.isEmpty, !udid.isEmpty,
            regular(infoURL), let raw = try? Data(contentsOf: infoURL)
        else { throw Failure("安装包或续签参数不完整。") }
        let info = try readPlist(raw, "安装包信息无法读取。")
        guard info["CFBundleIdentifier"] as? String == bundleID,
            info["CFBundlePackageType"] as? String == "APPL",
            let version = info["CFBundleShortVersionString"] as? String, !version.isEmpty,
            let build = info["CFBundleVersion"] as? String, !build.isEmpty
        else { throw Failure("应用标识或版本不匹配，已阻止覆盖安装。") }
        guard (info["UIDeviceFamily"] as? [Int])?.contains(2) == true,
            (info["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneOS") == true
        else { throw Failure("安装包不支持 iPad 真机。") }
        guard regular(profileURL) else { throw Failure("未找到内嵌的签名描述文件。") }
        let profileBytes = try run("/usr/bin/security", ["cms", "-D", "-i", profileURL.path], "系统无法验证签名描述文件。")
        let profile = try readPlist(profileBytes, "签名描述文件损坏。")
        let appID = team + "." + bundleID
        guard (profile["TeamIdentifier"] as? [String]) == [team],
            let rights = profile["Entitlements"] as? Plist,
            rights["com.apple.developer.team-identifier"] as? String == team,
            rights["application-identifier"] as? String == appID,
            (profile["Platform"] as? [String])?.contains("iOS") == true
        else { throw Failure("描述文件的开发团队、平台或应用标识不匹配。") }
        guard
            (profile["ProvisionedDevices"] as? [String])?.contains(where: {
                $0.caseInsensitiveCompare(udid) == .orderedSame
            }) == true
        else { throw Failure("签名描述文件未授权这台 iPad。") }
        guard let created = profile["CreationDate"] as? Date, let expires = profile["ExpirationDate"] as? Date,
            created < expires, created <= now
        else { throw Failure("签名日期无效或尚未生效，请检查系统时间。") }
        guard expires > now else { throw Failure("签名已过期，请在 Xcode 中更新描述文件。") }

        try verifyAudio(app.appendingPathComponent("Assets/Audio"))
        _ = try run(
            "/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=anchor apple generic", app.path],
            "安装包签名或资源校验失败，请重新构建。")
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let fields = details as? Plist,
            fields[kSecCodeInfoIdentifier as String] as? String == bundleID,
            fields[kSecCodeInfoTeamIdentifier as String] as? String == team,
            let signed = fields[kSecCodeInfoEntitlementsDict as String] as? Plist,
            signed["application-identifier"] as? String == appID,
            signed["com.apple.developer.team-identifier"] as? String == team,
            let chain = fields[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = chain.first, let allowed = profile["DeveloperCertificates"] as? [Data],
            allowed.contains(SecCertificateCopyData(leaf) as Data)
        else { throw Failure("实际签名的证书、开发团队或应用标识与描述文件不匹配。") }
        return VerifiedSignature(created: created, expires: expires, version: version, build: build)
    }
}
