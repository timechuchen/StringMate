import Foundation

// All musical times are integer ticks. One beat (a quarter note) = 960.
let ppq = 960
struct Score: Codable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var key: String
    var shapeKey: String
    var bpm: Double
    var tracks: [Track]
    var order: [Int]  // zero-based indices into each track's bars
    var practice: [Int]
    var sections: [SectionMark]  // absolute ticks per route
    var shortSections: [SectionMark]
    var audio: String? = nil  // bundled filename in Audio
    var offset: Double = 0  // practice route start, seconds in recording
    var tail: Double = 0
    var note: String = ""
    var chords: [String: [Int]] = [:]  // low string to high
    var fingers: [String: [Int]] = [:]
    var warnings: [String] = []
    var authors: String = ""
    var schema: Int = 1

    // A muted vocal staff can carry the entire numbered part. Instrumental
    // scores may instead identify it explicitly in Guitar Pro's full score.
    func defaultMelody(for track: Int) -> Int {
        guard tracks.count > 1 else { return track }
        let candidates = tracks.indices.filter { tracks[$0].hasLyrics }
        if candidates.count == 1 { return candidates[0] }
        let numbered = tracks.indices.filter { tracks[$0].gpNumbered == true }
        return numbered.count == 1 ? numbered[0] : track
    }
}
struct SectionMark: Codable, Hashable {
    var name: String
    var tick: Int
}
struct Track: Codable {
    var name: String
    var bars: [Bar]
    var capo: Int = 0
    var tuning: [Int] = [64, 59, 55, 50, 45, 40]  // string 1 first, excludes capo
    var muted: Bool = false
    var guitar: Bool = true
    var source: String = "原谱弦品 · 参考指法"
    var program: Int = 25
    var gpNumbered: Bool?  // nil for non-GP sources and older import caches

    var hasLyrics: Bool { bars.contains { $0.mel.contains(where: \.hasLyrics) } }
}
struct Bar: Codable {
    var number: Int
    var ticks: Int
    var bpm: Double
    var meter: String
    var tab: [Attack]
    var mel: [Degree]
    var pass: Int = 1
    var ending: String = ""
    var repeatStart: Bool = false
    var repeatEnd: Bool = false
    var tempos: [TempoChange] = []
    var key: String? = nil
}
struct TempoChange: Codable {
    var t: Int
    var bpm: Double
}
struct Attack: Codable {
    var t: Int
    var d: Int
    var notes: [Tone]
    var c: String = ""
    var arp: Bool = false
    var brush: String = ""  // up/down
    var hopo: String = ""  // H/P/S
    var tri: Bool = false
    var special: String = ""  // slap/tap/chord (chord only)
    var voice: Int = 0
}
struct Tone: Codable {
    var s: Int  // 1 highest, 0 unknown
    var f: Int  // 0 open, -1 unknown
    var midi: Int  // sounding MIDI pitch
    var from: Bool = false  // tied continuation
    var to: Bool = false
    var tech: String = ""
    var dest: String = ""
    var harmonic: Bool = false
    var dead: Bool = false
    var ring: Bool = false
    var finger: Int = 0  // 1...4, 5 thumb
    var right: String = ""
    var velocity: Int = 90
    var inferred: Bool = false
    var duration: Int? = nil
    var effects: [String] = []
}
struct Degree: Codable {
    var t: Int
    var d: Int
    var p: String
    var oct: Int
    var w: String = ""
    var from: Bool = false
    var to: Bool = false
    var slurFrom: Bool = false
    var slurTo: Bool = false
    var tri: Bool = false
    var midi: Int? = nil  // sounding pitch for playback
    var writtenMidi: Int? = nil  // staff transposition and octave lines, for notation only
    var verses: [String]? = nil

    var hasLyrics: Bool {
        w.contains { !$0.isWhitespace } || verses?.contains { $0.contains { !$0.isWhitespace } } == true
    }
}
enum Assets {
    static var root: URL {
        let packaged = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Assets")
        if FileManager.default.fileExists(atPath: packaged.path) { return packaged }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Assets")
    }
}
