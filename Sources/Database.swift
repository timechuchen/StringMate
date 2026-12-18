import CryptoKit
import Foundation
import SQLite3

struct MateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Score {
    func checked() throws -> Score {
        guard schema == 1, !id.isEmpty, !tracks.isEmpty, !order.isEmpty, bpm > 0,
            tracks.count <= 256, order.count <= 100000, practice.count <= 100000,
            let last = (order + practice).max(), (order + practice).min()! >= 0,
            tracks.allSatisfy({
                $0.bars.indices.contains(last)
                    && $0.bars.allSatisfy {
                        $0.ticks > 0 && $0.ticks < 10_000_000 && $0.bpm > 0
                    }
            })
        else { throw MateError("谱面版本、音轨或演奏路线不完整") }
        return self
    }
    var guitarIndex: Int {
        tracks.firstIndex(where: { $0.guitar && !$0.muted }) ?? tracks.firstIndex(where: \.guitar) ?? 0
    }
    var duration: Double {
        let t = Timeline(score: self, track: guitarIndex)
        return t.seconds(t.total, bpm: bpm, fixed: false) + tail
    }
}
struct StoredImport: Codable {
    var filename: String
    var data: Data
    var score: Score
    var added: Date
}
final class Database {
    private var db: OpaquePointer?
    init(url: URL, readonly: Bool = false) throws {
        let flags = readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        if sqlite3_open_v2(url.path, &db, flags, nil) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            throw MateError("无法打开曲库 · " + url.lastPathComponent)
        }
        if !readonly {
            try execute("CREATE TABLE IF NOT EXISTS documents (id TEXT PRIMARY KEY, contents BLOB NOT NULL)")
        }
    }
    deinit { sqlite3_close(db) }
    private func failure() -> MateError { MateError("本地曲库错误 · " + String(cString: sqlite3_errmsg(db))) }
    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    func write<T: Encodable>(_ value: T, key: String) throws {
        let data = try JSONEncoder().encode(value)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO documents VALUES (?,?)", -1, &statement, nil) == SQLITE_OK
        else { throw failure() }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, key, -1, copy) == SQLITE_OK,
            data.withUnsafeBytes({ sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), copy) })
                == SQLITE_OK,
            sqlite3_step(statement) == SQLITE_DONE
        else { throw failure() }
    }
    func read<T: Decodable>(_ type: T.Type, query: String) throws -> [T] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        var values = [T]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return values
            case SQLITE_ROW:
                guard let blob = sqlite3_column_blob(statement, 0) else { throw failure() }
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0)))
                values.append(try JSONDecoder().decode(type, from: data))
            default: throw failure()
            }
        }
    }
    static func bundled() throws -> [Score] {
        let source = try Database(url: Assets.root.appendingPathComponent("catalog.sqlite"), readonly: true)
        return try source.read(Score.self, query: "SELECT score FROM scores ORDER BY rowid").map { try $0.checked() }
    }
    func imported() throws -> [StoredImport] {
        try read(StoredImport.self, query: "SELECT contents FROM documents WHERE id LIKE 'file:%' ORDER BY rowid")
    }
    func removeImport(_ id: String) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db, "DELETE FROM documents WHERE id = ?", -1, &statement, nil) == SQLITE_OK,
            sqlite3_bind_text(statement, 1, "file:" + id, -1, copy) == SQLITE_OK,
            sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1
        else { throw MateError("找不到导入副本，已保留个人记录。") }
    }
    func transaction(_ action: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try action()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
