import Foundation

/// Personal playback settings. None of these values modify the score.
struct AudioConfig: Codable, Equatable {
    var bpm: Double = 0  // 0 selects the score's original tempo
    var fixed = false
    var reference = true  // use embedded M4A if available
    var volume = 0.85
    var click = false
    var clickVolume = 0.55
    var countIn = 0  // bars
    var a: Int?
    var b: Int?  // exclusive end
    var repeats = 0  // total passes, 0 = infinity
    var rest: Double = 0  // seconds between passes
    var step = 0
    var every = 3
    var target = 120
    var timbre = 0  // 0 steel, 1 nylon, 2 electric
    var mix = 0  // 0 selected, 1 all, 2 melody, 3 low strings, 4 mute, 5 backing
    var levels: [Int: Double] = [:]  // zero-based track IDs. 0 = muted.
    var solo: Int?  // track index
    var subdivision = 1  // 1 beat, 2 eighths, 3 triplets, 4 sixteenths
    var clickTone = 0  // 0 wood, 1 digital, 2 shaker
    var loopCountIn = true
}
