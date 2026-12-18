import Compression
import Foundation

/// Only read the requested entry into memory. No archive-controlled path is
/// ever passed to the file manager. Data descriptors use central-directory sizes.
struct ImportArchive {
    private struct Entry {
        let local: Int
        let method: Int
        let packed: Int
        let size: Int
        let crc: Int
    }
    private var entries = [String: Entry]()
    private let raw: Data
    private let directory: Int
    private static let crcTable = (0..<256).map { byte -> UInt32 in
        var x = UInt32(byte)
        for _ in 0..<8 { x = (x >> 1) ^ (x & 1 == 0 ? 0 : 0xedb8_8320) }
        return x
    }
    private static func check(_ condition: Bool) throws {
        if !condition { throw ImportFailure("压缩曲谱已损坏、加密或超出安全解包范围") }
    }
    private static func number(_ data: Data, _ index: Int, _ width: Int = 4) -> Int {
        guard index >= 0, index + width <= data.count else { return -1 }
        var n = 0
        for i in 0..<width { n |= Int(data[index + i]) << (i * 8) }
        return n
    }
    init(_ data: Data) throws {
        let size = data.count
        try Self.check(size >= 22 && Self.number(data, 0) == 0x0403_4b50)
        func n(_ offset: Int, _ bytes: Int = 4) -> Int { Self.number(data, offset, bytes) }
        guard
            let eof = stride(from: size - 22, through: max(0, size - 65557), by: -1).first(where: {
                n($0) == 0x0605_4b50 && $0 + 22 + n($0 + 20, 2) == size
            })
        else { throw ImportFailure("未找到完整 ZIP 目录") }
        let count = n(eof + 10, 2)
        let pos = n(eof + 16)
        try Self.check(
            (1...2048).contains(count) && n(eof + 4) == 0 && n(eof + 8, 2) == count && pos + n(eof + 12) == eof)
        self.raw = data
        self.directory = pos
        var i = pos
        var total = 0
        for _ in 0..<count {
            try Self.check(i + 46 <= eof && n(i) == 0x0201_4b50 && n(i + 8, 2) & 1 == 0)
            let end = i + 46 + n(i + 28, 2)
            try Self.check(end <= eof && end - i < 2100)
            let name = String(decoding: data[i + 46..<end], as: UTF8.self)
            try Self.check(
                !name.isEmpty && !name.hasPrefix("/") && !name.contains("\\") && !name.contains("\0")
                    && !name.split(separator: "/").contains("..") && entries[name] == nil)
            let entry = Entry(
                local: n(i + 42), method: n(i + 10, 2), packed: n(i + 20), size: n(i + 24), crc: n(i + 16))
            total += entry.size
            try Self.check(
                entry.local + 30 <= pos && entry.size <= 32 << 20 && total <= 128 << 20
                    && entry.size <= max(4096, entry.packed * 500))
            entries[name] = entry
            i = end + n(i + 30, 2) + n(i + 32, 2)
        }
        try Self.check(i == eof)
    }

    func read(_ name: String) throws -> Data {
        guard let e = entries[name], e.size > 0, e.packed > 0 else {
            throw ImportFailure("压缩包缺少有效的 \(name.prefix(120))，请检查文件后缀和内容")
        }
        let i = e.local
        let end = i + 30 + Self.number(raw, i + 26, 2)
        let start = end + Self.number(raw, i + 28, 2)
        try Self.check(
            start + e.packed <= directory && Self.number(raw, i) == 0x0403_4b50 && Self.number(raw, i + 6, 2) & 1 == 0
                && Self.number(raw, i + 8, 2) == e.method && String(decoding: raw[i + 30..<end], as: UTF8.self) == name)
        let output: Data
        if e.method == 0 && e.packed == e.size {
            output = raw.subdata(in: start..<start + e.packed)
        } else if e.method == 8 {
            var bytes = Data(count: e.size + 1)
            let length = bytes.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { base in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, e.size + 1,
                        base.bindMemory(to: UInt8.self).baseAddress! + start, e.packed, nil, COMPRESSION_ZLIB)
                }
            }
            try Self.check(length == e.size)
            bytes.removeLast()
            output = bytes
        } else {
            throw ImportFailure("无法读取此 ZIP 压缩方式")
        }
        let crc = output.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> UInt32 in
            var crc = UInt32.max
            for byte in buffer { crc = (crc >> 8) ^ Self.crcTable[Int((crc ^ UInt32(byte)) & 255)] }
            return ~crc
        }
        try Self.check(Int(crc) == e.crc)
        return output
    }
}
