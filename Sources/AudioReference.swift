import AVFoundation
import Accelerate
import AudioToolbox

/// Waveform-similarity overlap-add for the 44.1 kHz stereo reference recordings.
/// All work, including file access, happens on the serial buffer producer queue.
/// Input hops follow musical time. Output grains always play at the native sample
/// rate. Matching is bounded about the absolute anchor, so it cannot drift.
final class AudioReference {
    private let file: ExtAudioFileRef
    private let length: Int
    private let cache: AVAudioPCMBuffer
    private var base = -1
    private let hop = 1024
    private let radius = 512
    private var cursor = 1024
    private var lastStart: Int?
    private var overlapL = [Float](repeating: 0, count: 1024)
    private var overlapR = [Float](repeating: 0, count: 1024)
    private var grainL = [Float](repeating: 0, count: 1024)
    private var grainR = [Float](repeating: 0, count: 1024)
    private static let transition = (0..<1024).map { 0.5 - 0.5 * cos(Float.pi * Float($0) / 1024) }

    init(url: URL) throws {
        guard let cache = AVAudioPCMBuffer(pcmFormat: AudioRender.format, frameCapacity: 176400)
        else { throw CocoaError(.fileReadTooLarge) }
        self.cache = cache
        var handle: ExtAudioFileRef?
        try Self.check(ExtAudioFileOpenURL(url as CFURL, &handle))
        guard let handle else { throw CocoaError(.fileReadCorruptFile) }
        do {
            var frames: Int64 = 0
            var size = UInt32(MemoryLayout<Int64>.size)
            try Self.check(ExtAudioFileGetProperty(handle, kExtAudioFileProperty_FileLengthFrames, &size, &frames))
            guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try Self.check(
                ExtAudioFileSetProperty(
                    handle, kExtAudioFileProperty_ClientDataFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), cache.format.streamDescription))
            file = handle
            length = Int(frames)
        } catch {
            ExtAudioFileDispose(handle)
            throw error
        }
    }

    deinit { ExtAudioFileDispose(file) }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func reset() {
        lastStart = nil
        cursor = hop
    }

    private func match(_ channel: UnsafePointer<Float>, relative: Int) -> Int {
        guard let last = lastStart else { return relative }
        if abs(last + hop - relative - base) <= 1 { return last + hop - base }
        let lo = max(0, relative - radius)
        let hi = min(Int(cache.frameLength) - hop * 2, relative + radius)
        if hi <= lo { return relative }
        return overlapL.withUnsafeBufferPointer { prior in
            var best = -Float.infinity
            var candidate = relative
            func compare(_ i: Int) {
                var xy: Float = 0
                var xx: Float = 0
                let sample = channel + i
                vDSP_dotpr(sample, 2, prior.baseAddress!, 2, &xy, vDSP_Length(hop / 2))
                vDSP_svesq(sample, 2, &xx, vDSP_Length(hop / 2))
                let match = xy / sqrt(xx + 1e-10) - 0.00001 * Float(abs(i - relative))
                if match > best {
                    best = match
                    candidate = i
                }
            }
            for index in stride(from: lo, through: hi, by: 4) { compare(index) }
            let vicinity = max(lo, candidate - 3)...min(hi, candidate + 3)
            for index in vicinity { compare(index) }
            return candidate
        }
    }

    private func fill(_ absolute: Int) throws {
        let minFrame = max(0, absolute - radius)
        let requiredEnd = min(length, absolute + 2 * hop + radius)
        if base < 0 || minFrame < base || requiredEnd > base + Int(cache.frameLength) {
            base = min(minFrame, length)
            // ExtAudioFile reports decoder/seek failures as OSStatus instead
            // of raising a non-recoverable exception in the Swift seek setter.
            try Self.check(ExtAudioFileSeek(file, Int64(base)))
            var frames = cache.frameCapacity
            cache.frameLength = frames
            try Self.check(ExtAudioFileRead(file, &frames, cache.mutableAudioBufferList))
            cache.frameLength = frames
        }
        guard let channels = cache.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        let l = channels[0]
        let r = channels[1]
        let start = match(l, relative: absolute - base)
        let end = Int(cache.frameLength)
        for j in 0..<hop {
            let i = start + j
            let fade = lastStart == nil ? 1 : Self.transition[j]
            let incomingL = i < end ? l[i] : 0
            let incomingR = i < end ? r[i] : 0
            grainL[j] = overlapL[j] + (incomingL - overlapL[j]) * fade
            grainR[j] = overlapR[j] + (incomingR - overlapR[j]) * fade
            overlapL[j] = i + hop < end ? l[i + hop] : 0
            overlapR[j] = i + hop < end ? r[i + hop] : 0
        }
        lastStart = start + base
        cursor = 0
    }

    func mix(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int,
        frame: Int, time: AudioTimeMap
    ) throws {
        var output = 0
        while output < count {
            if cursor >= hop { try fill(max(0, time.recordingFrame(frame + output))) }
            let amount = min(hop - cursor, count - output)
            for i in 0..<amount {
                left[output + i] += grainL[cursor + i]
                right[output + i] += grainR[cursor + i]
            }
            cursor += amount
            output += amount
        }
    }
}
