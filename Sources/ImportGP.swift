import Foundation
import JavaScriptCore

// No browser, DOM, remote modules, page scripts, or file access from JavaScript.
// Binary data is copied into typed arrays, never interpolated into script text.
enum ImportGP {
    private static func script(_ name: String) throws -> String {
        try String(contentsOf: Assets.root.appendingPathComponent("Parser/\(name).js"), encoding: .utf8)
    }
    private static let localScripts = Result { (try script("alphaTab"), try script("ReadGuitarPro")) }

    private static let gb = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    private static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)))

    // GP3–5 have no encoding declaration. Prefer UTF-8, then the file's
    // likely legacy encoding. A GB decode with private-use characters is
    // a common sign of an original Big5 title.
    private static func legacyEncoding(_ data: Data, ext: String) -> String.Encoding {
        guard ["gp3", "gp4", "gp5"].contains(ext), data.count >= 512 else { return gb }
        var pos = 31
        for _ in 0..<6 {
            guard pos + 5 <= data.count else { break }
            let count = Int(data[pos + 4])
            guard pos + 5 + count <= data.count, data[pos + 1] == 0, data[pos + 2] == 0, data[pos + 3] == 0,
                Int(data[pos]) == count + 1
            else { break }
            let sample = data.subdata(in: pos + 5..<pos + 5 + count)
            if let title = String(data: sample, encoding: gb),
                title.unicodeScalars.contains(where: { (0xe000...0xf8ff).contains($0.value) }),
                String(data: sample, encoding: big5) != nil
            {
                return big5
            }
            pos += 5 + count
        }
        return gb
    }

    private static func decode(_ bytes: JSValue, _ encoding: String, _ legacy: String.Encoding) -> String {
        guard let context = bytes.context?.jsGlobalContextRef, let ref = bytes.jsValueRef,
            let object = JSValueToObject(context, ref, nil)
        else { return "" }
        let size = JSObjectGetTypedArrayByteLength(context, object, nil)
        let offset = JSObjectGetTypedArrayByteOffset(context, object, nil)
        guard size > 0 && size <= 32 << 20,
            let ptr = JSObjectGetTypedArrayBytesPtr(context, object, nil)
        else { return "" }
        let data = Data(bytes: ptr.advanced(by: offset), count: size)
        if encoding.hasPrefix("utf-16") { return String(data: data, encoding: .utf16) ?? "" }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: legacy) ?? String(data: data, encoding: .windowsCP1252) ?? ""
    }

    // GP7/8 keep the full score's staff visibility outside the GPIF. Read
    // only the first view (BE view count, rest flag, BE track count, flags).
    // Missing or unfamiliar layout data must not prevent importing the music.
    static func numberedParts(_ data: Data) -> [Bool] {
        guard data.count >= 9 else { return [] }
        let views = data.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        let count = data.dropFirst(5).prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard views > 0, (1...128).contains(count), data.count >= 9 + count else { return [] }
        return data.dropFirst(9).prefix(count).map { $0 & 8 != 0 }
    }

    static func read(_ data: Data, ext: String) throws -> Score {
        let mismatch = ImportFailure("文件内容与 .\(ext) 格式或版本不符")
        let xml: String?
        var numbered = [Bool]()
        switch ext {
        case "gp":
            let archive = try ImportArchive(data)
            let bytes = try archive.read("Content/score.gpif")
            guard let text = String(data: bytes, encoding: .utf8),
                text.prefix(4096).contains("<GPIF>"),
                text.prefix(4096).range(
                    of: "<GPVersion>\\s*[78]([.][0-9]+)*\\s*</GPVersion>", options: .regularExpression) != nil,
                !text.contains("<!ENTITY"), text.contains("</GPIF>")
            else { throw mismatch }
            xml = text
            if let layout = try? archive.read("Content/PartConfiguration") {
                numbered = numberedParts(layout)
            }
        case "gpx":
            guard data.count > 32, ["BCFS", "BCFZ"].contains(String(decoding: data.prefix(4), as: UTF8.self)) else {
                throw mismatch
            }
            xml = nil
        default:
            guard data.count >= 512, (22...30).contains(Int(data[0])),
                String(decoding: data[1...Int(data[0])], as: UTF8.self)
                    .range(
                        of: "^FICHIER GUITAR PRO v\(ext.suffix(1))[.][0-9]{2}[A-Za-z]?$", options: .regularExpression)
                    != nil
            else { throw mismatch }
            xml = nil
        }
        guard let ctx = JSContext() else { throw ImportFailure("无法初始化离线 Guitar Pro 解析器") }
        let fallback = legacyEncoding(data, ext: ext)
        let decoder: @convention(block) (JSValue, String) -> String = { decode($0, $1, fallback) }
        ctx.setObject(decoder, forKeyedSubscript: "stringMateDecode" as NSString)
        let scripts = try localScripts.get()
        ctx.evaluateScript(
            """
            globalThis.process=Object.freeze({[Symbol.toStringTag]:"process"});
            globalThis.console={log(){},warn(){},error(){},info(){},debug(){}};
            globalThis.TextDecoder = class { constructor(enc){ this.enc=enc||"utf-8"; }
                decode(a){ return stringMateDecode(a,this.enc); } };
            """)
        for source in [scripts.0, scripts.1] {
            ctx.evaluateScript(source)
            if let e = ctx.exception { throw ImportFailure("离线解析器加载失败 · \(e.toString() ?? "")") }
        }
        let input: Any
        if let xml {
            input = xml
        } else {
            guard
                let object = JSObjectMakeTypedArray(
                    ctx.jsGlobalContextRef, kJSTypedArrayTypeUint8Array, data.count, nil),
                let addr = JSObjectGetTypedArrayBytesPtr(ctx.jsGlobalContextRef, object, nil),
                let value = JSValue(jsValueRef: object, in: ctx)
            else { throw mismatch }
            data.copyBytes(to: addr.assumingMemoryBound(to: UInt8.self), count: data.count)
            input = value
        }
        let result = ctx.objectForKeyedSubscript("readGuitarPro")?.call(withArguments: [ext, input, numbered])
        if let e = ctx.exception {
            throw ImportFailure("无法解析 Guitar Pro 曲谱 · \((e.toString() ?? "").prefix(150))")
        }
        guard let raw = result?.toString(), raw.utf8.count <= 96 << 20 else { throw mismatch }
        do {
            return try JSONDecoder().decode(Score.self, from: Data(raw.utf8))
        } catch {
            #if DEBUG
                print(error)
            #endif
            throw ImportFailure("Guitar Pro 乐谱中的节奏、音符或音轨信息不完整")
        }
    }
}
