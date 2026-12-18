import AVFoundation
import Combine

/// The input tap only hands over PCM snapshots. The detector runs on its own
/// serial queue. Neither the windows nor the waveform are persisted.
private final class PitchWorker: @unchecked Sendable {
    let detector = PitchDetector()
    let work = DispatchQueue(label: "StringMate.pitch", qos: .userInitiated)
    let deliver: @MainActor (PitchFrame) -> Void
    init(deliver: @escaping @MainActor (PitchFrame) -> Void) { self.deliver = deliver }

    func accept(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let rate = buffer.format.sampleRate
        let clock =
            time.isHostTimeValid
            ? AVAudioTime.seconds(forHostTime: time.hostTime) : Double(time.sampleTime) / max(1, rate)
        let count = Int(buffer.frameLength)
        let samples =
            buffer.stride == 1
            ? Array(UnsafeBufferPointer(start: channel, count: count))
            : (0..<count).map { channel[$0 * buffer.stride] }
        work.async { [self] in
            // Device taps can be larger than requested. Split for onset
            // detection so a repeated note is not hidden in a 100 ms buffer.
            let chunks = max(1, Int((Double(samples.count) / rate / 0.022).rounded()))
            for index in 0..<chunks {
                let i = samples.count * index / chunks
                let end = samples.count * (index + 1) / chunks
                let data = Array(samples[i..<end])
                let frame = detector.process(data, rate: rate, time: clock + Double(end) / rate)
                DispatchQueue.main.async { [deliver] in deliver(frame) }
            }
        }
    }

    func install(_ node: AVAudioInputNode) throws {
        #if compiler(>=6.4)
            if #available(macOS 27, iOS 27, *) {
                try node.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] pcm, time in
                    self?.accept(AVAudioPCMBuffer(copying: pcm), time: time)
                }
                return
            }
        #endif
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] pcm, time in
            self?.accept(pcm, time: time)
        }
    }
}

@MainActor final class PitchInput: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var pending = false
    @Published private(set) var message = ""
    @Published private(set) var latest: PitchFrame?
    private var worker: PitchWorker?
    private var engine: AVAudioEngine?
    private var ticket = 0
    private var interruption: NSObjectProtocol?
    #if os(iOS)
        private var sessionInterruption: NSObjectProtocol?
        private var recordingSession = false
    #endif

    func start() {
        guard !pending && !active else { return }
        ticket += 1
        let current = ticket
        pending = true
        message = ""
        Task { [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self, self.ticket == current else { return }
            self.pending = false
            guard allowed else {
                self.message = "未获麦克风权限。可在系统设置的“隐私与安全性 → 麦克风”中允许弦伴访问。"
                return
            }
            self.record(current)
        }
    }

    private func record(_ current: Int) {
        do {
            #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
                recordingSession = true
                try session.setActive(true)
            #endif
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate >= 8000 && format.channelCount > 0 else {
                throw NSError(
                    domain: "StringMate.Audio", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "没有可用的音频输入设备。"])
            }
            let worker = PitchWorker { [weak self] frame in
                guard let self, self.ticket == current, self.active else { return }
                self.latest = frame
            }
            try worker.install(node)
            self.worker = worker
            self.engine = engine
            engine.prepare()
            try engine.start()
            active = true
            #if os(iOS)
                sessionInterruption = NotificationCenter.default.addObserver(
                    forName: AVAudioSession.interruptionNotification,
                    object: nil, queue: .main
                ) { [weak self] note in
                    guard
                        note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                            == AVAudioSession.InterruptionType.began.rawValue
                    else { return }
                    Task { @MainActor in
                        guard let self, self.ticket == current else { return }
                        self.stop()
                        self.message = "麦克风被系统暂停，可在中断结束后重新听音。"
                    }
                }
            #endif
            interruption = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.ticket == current, self.engine?.isRunning == false else { return }
                    self.stop()
                    self.message = "音频输入已改变，请重新启动识别。"
                }
            }
        } catch {
            stop()
            message = "未能开启麦克风。" + error.localizedDescription
        }
    }

    func stop() {
        ticket += 1
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        #if os(iOS)
            if let sessionInterruption { NotificationCenter.default.removeObserver(sessionInterruption) }
            sessionInterruption = nil
            if recordingSession {
                let session = AVAudioSession.sharedInstance()
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                try? session.setCategory(.playback)
                recordingSession = false
            }
        #endif
        engine = nil
        worker = nil
        pending = false
        active = false
        latest = nil
    }
}
