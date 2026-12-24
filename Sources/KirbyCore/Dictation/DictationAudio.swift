import AVFoundation
import CoreAudio
import Foundation

// MARK: - 16 kHz Mono PCM Recorder (tears down AVAudioEngine immediately when idle)

final class DictationRecorder {
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let bufferLock = NSLock()
    private var samples: [Float] = []
    private var levelWindow: [Float] = Array(repeating: 0.04, count: 12)
    private var lastLevelEmit: CFAbsoluteTime = 0

    var onLevels: (([Float]) -> Void)?

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    static func hasMicrophonePermission() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestMicrophonePermission(completion: @escaping (Bool) -> Void) {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            completion(false)
        }
    }

    func start(inputDeviceUID: String? = nil) throws {
        stopAndDiscard()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        if let uid = inputDeviceUID, !uid.isEmpty, let devID = Self.audioDeviceID(forUID: uid) {
            if let audioUnit = inputNode.audioUnit {
                var id = devID
                AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &id,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            throw NSError(domain: "KirbyDictation", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone input format available."])
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: Self.targetFormat) else {
            throw NSError(domain: "KirbyDictation", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to initialize 16 kHz audio converter."])
        }
        self.converter = converter

        bufferLock.lock()
        samples.removeAll(keepingCapacity: true)
        levelWindow = Array(repeating: 0.04, count: 12)
        lastLevelEmit = 0
        bufferLock.unlock()

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer: buffer)
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    func stop() -> [Float] {
        teardown()
        bufferLock.lock()
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        bufferLock.unlock()
        return captured
    }

    func stopAndDiscard() {
        teardown()
        bufferLock.lock()
        samples.removeAll(keepingCapacity: false)
        bufferLock.unlock()
    }

    private func teardown() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        converter = nil
    }

    private func process(buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: outCapacity) else { return }

        var error: NSError?
        var provided = false
        let status = converter.convert(to: outBuf, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, error == nil, let ch = outBuf.floatChannelData?[0] else { return }
        let count = Int(outBuf.frameLength)
        guard count > 0 else { return }

        var sumSq: Float = 0
        for i in 0..<count {
            let v = ch[i]
            sumSq += v * v
        }
        let rms = sqrtf(sumSq / Float(count))
        // Map RMS into a pleasing 0.05…1.0 visual height
        let norm = max(0.05, min(1.0, rms * 11.0))

        let now = CFAbsoluteTimeGetCurrent()
        var snapshot: [Float]?
        bufferLock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: ch, count: count))
        if now - lastLevelEmit >= 0.05 {
            lastLevelEmit = now
            levelWindow.removeFirst()
            levelWindow.append(norm)
            snapshot = levelWindow
        }
        bufferLock.unlock()

        if let snapshot {
            DispatchQueue.main.async { [weak self] in
                self?.onLevels?(snapshot)
            }
        }
    }

    static func audioDeviceID(forUID uid: String) -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return nil
        }
        for id in ids {
            var uidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: CFString = "" as CFString
            var uidSize = UInt32(MemoryLayout<CFString>.size)
            let ok = withUnsafeMutablePointer(to: &cfUID) { ptr in
                AudioObjectGetPropertyData(id, &uidAddr, 0, nil, &uidSize, ptr)
            }
            if ok == noErr && (cfUID as String) == uid {
                return id
            }
        }
        return nil
    }
}

// MARK: - History Audio Playback

final class DictationAudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    var onFinished: (() -> Void)?

    func play(url: URL) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else {
            onFinished?()
            return
        }
        p.delegate = self
        p.prepareToPlay()
        p.play()
        player = p
    }

    func stop() {
        player?.stop()
        player = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        self.player = nil
        DispatchQueue.main.async { [weak self] in
            self?.onFinished?()
        }
    }
}
