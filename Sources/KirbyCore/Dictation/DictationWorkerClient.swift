import Foundation

// MARK: - Framed Stdio Client for bundled `kirby-asr` Rust Worker
// Wire format: [u32 le json_len][json utf-8 bytes][u32 le pcm_len][f32 le PCM bytes]

enum DictationWorkerError: LocalizedError {
    case binaryMissing
    case failedToLaunch(String)
    case protocolError(String)
    case workerError(String)

    var errorDescription: String? {
        switch self {
        case .binaryMissing: "kirby-asr helper binary not found in app bundle."
        case .failedToLaunch(let m): "Failed to start dictation engine: \(m)"
        case .protocolError(let m): "Dictation worker protocol error: \(m)"
        case .workerError(let m): m
        }
    }
}

enum DictationWire {
    static let maxSectionBytes = 1 << 30

    static func encodeFrame(json: [String: Any], pcm: [Float] = []) throws -> Data {
        let jsonData = try JSONSerialization.data(withJSONObject: json)
        let pcmByteCount = pcm.count * 4
        var out = Data(capacity: 8 + jsonData.count + pcmByteCount)

        var jsonLen = UInt32(jsonData.count).littleEndian
        withUnsafeBytes(of: &jsonLen) { out.append(contentsOf: $0) }
        out.append(jsonData)

        var pcmLen = UInt32(pcmByteCount).littleEndian
        withUnsafeBytes(of: &pcmLen) { out.append(contentsOf: $0) }
        if !pcm.isEmpty {
            pcm.withUnsafeBytes { raw in
                out.append(contentsOf: raw)
            }
        }
        return out
    }

    static func decodeFrame(from handle: FileHandle) throws -> ([String: Any], [Float]) {
        guard let jsonLenData = try readExact(from: handle, count: 4) else {
            throw DictationWorkerError.protocolError("Worker closed stdout unexpectedly.")
        }
        let jsonLen = Int(jsonLenData.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
        guard jsonLen > 0, jsonLen <= maxSectionBytes else {
            throw DictationWorkerError.protocolError("Invalid JSON frame size: \(jsonLen)")
        }
        guard let jsonData = try readExact(from: handle, count: jsonLen) else {
            throw DictationWorkerError.protocolError("Truncated JSON payload.")
        }
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw DictationWorkerError.protocolError("Response JSON is not an object.")
        }

        guard let pcmLenData = try readExact(from: handle, count: 4) else {
            throw DictationWorkerError.protocolError("Missing PCM length header.")
        }
        let pcmLen = Int(pcmLenData.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
        guard pcmLen >= 0, pcmLen <= maxSectionBytes, pcmLen % 4 == 0 else {
            throw DictationWorkerError.protocolError("Invalid PCM byte size: \(pcmLen)")
        }

        var pcm: [Float] = []
        if pcmLen > 0 {
            guard let pcmData = try readExact(from: handle, count: pcmLen) else {
                throw DictationWorkerError.protocolError("Truncated PCM payload.")
            }
            pcm = Array(unsafeUninitializedCapacity: pcmLen / 4) { buf, initialized in
                pcmData.withUnsafeBytes { raw in
                    buf.baseAddress!.withMemoryRebound(to: UInt8.self, capacity: pcmLen) { dst in
                        dst.update(from: raw.bindMemory(to: UInt8.self).baseAddress!, count: pcmLen)
                    }
                }
                initialized = pcmLen / 4
            }
        }
        return (obj, pcm)
    }

    static func decodeFrame(from data: Data) throws -> ([String: Any], [Float]) {
        guard data.count >= 8 else {
            throw DictationWorkerError.protocolError("Frame too short.")
        }
        let jsonLen = Int(data.prefix(4).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
        guard jsonLen > 0, 4 + jsonLen + 4 <= data.count else {
            throw DictationWorkerError.protocolError("Invalid JSON length in frame.")
        }
        let jsonData = data.subdata(in: 4..<(4 + jsonLen))
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw DictationWorkerError.protocolError("Frame JSON is not an object.")
        }
        let pcmOffset = 4 + jsonLen
        let pcmLen = Int(data.subdata(in: pcmOffset..<(pcmOffset + 4)).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
        guard pcmLen >= 0, pcmLen % 4 == 0, pcmOffset + 4 + pcmLen <= data.count else {
            throw DictationWorkerError.protocolError("Invalid PCM length in frame.")
        }
        let pcmStart = pcmOffset + 4
        var pcm: [Float] = []
        if pcmLen > 0 {
            let sub = data.subdata(in: pcmStart..<(pcmStart + pcmLen))
            pcm = sub.withUnsafeBytes { raw in
                let floats = raw.bindMemory(to: Float.self)
                return Array(floats)
            }
        }
        return (obj, pcm)
    }

    private static func readExact(from handle: FileHandle, count: Int) throws -> Data? {
        var acc = Data(capacity: count)
        while acc.count < count {
            let remaining = count - acc.count
            guard let chunk = try handle.read(upToCount: remaining), !chunk.isEmpty else {
                return nil
            }
            acc.append(chunk)
        }
        return acc
    }
}

final class DictationWorkerClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "kirby.dictation.worker", qos: .userInitiated)
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var loadedModelPath: String?
    private var loadedVadPath: String?
    private var unloadWork: DispatchWorkItem?

    var onLoadedStateChanged: ((Bool) -> Void)?

    static func locateWorkerBinary() -> URL? {
        let fm = FileManager.default
        if let helperURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/kirby-asr") as URL?,
           fm.isExecutableFile(atPath: helperURL.path) {
            return helperURL
        }
        let devCandidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Tools/kirby-asr/target/release/kirby-asr"),
            URL(fileURLWithPath: "/Users/bryantneil/Programming/versace/Tools/kirby-asr/target/release/kirby-asr"),
        ]
        return devCandidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func locateVadModel() -> URL? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL?
            .appendingPathComponent("models/silero-vad-v6.2-F32.gguf"),
           fm.fileExists(atPath: resURL.path) {
            return resURL
        }
        let candidates = [
            URL(fileURLWithPath: "/Users/bryantneil/Programming/versace/Resources/models/silero-vad-v6.2-F32.gguf"),
            URL(fileURLWithPath: "/Applications/Handy.app/Contents/Resources/resources/models/silero-vad-v6.2-F32.gguf"),
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    func transcribe(
        pcm: [Float],
        modelPath: URL,
        vadPath: URL?,
        language: String?,
        useVad: Bool,
        vocabulary: [String] = [],
        unloadMinutes: Int
    ) async throws -> (text: String, language: String?) {
        try await withCheckedThrowingContinuation { cont in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: DictationWorkerError.workerError("Worker deallocated"))
                    return
                }
                do {
                    self.cancelUnloadTimer()
                    try self.ensureRunning()
                    if let vadPath, self.loadedVadPath != vadPath.path {
                        let resp = try self.send(["op": "load_vad", "path": vadPath.path, "threshold": 0.4])
                        if (resp["op"] as? String) == "error" {
                            throw DictationWorkerError.workerError(resp["message"] as? String ?? "VAD load failed")
                        }
                        self.loadedVadPath = vadPath.path
                    }
                    if self.loadedModelPath != modelPath.path {
                        let resp = try self.send(["op": "load_model", "path": modelPath.path, "use_gpu": true])
                        if (resp["op"] as? String) == "error" {
                            throw DictationWorkerError.workerError(resp["message"] as? String ?? "Model load failed")
                        }
                        self.loadedModelPath = modelPath.path
                        DispatchQueue.main.async { self.onLoadedStateChanged?(true) }
                    }

                    var req: [String: Any] = [
                        "op": "transcribe",
                        "use_vad": useVad && self.loadedVadPath != nil,
                        "vocabulary": vocabulary,
                    ]
                    if let language, !language.isEmpty, language != "auto" {
                        req["language"] = language
                    } else {
                        req["language"] = NSNull()
                    }
                    let resp = try self.send(req, pcm: pcm)
                    self.scheduleUnload(minutes: unloadMinutes)
                    let op = resp["op"] as? String ?? ""
                    if op == "transcript" {
                        let text = resp["text"] as? String ?? ""
                        let lang = resp["language"] as? String
                        cont.resume(returning: (text, lang))
                    } else if op == "error" {
                        throw DictationWorkerError.workerError(resp["message"] as? String ?? "Transcription error")
                    } else {
                        throw DictationWorkerError.protocolError("Unexpected response op: \(op)")
                    }
                } catch {
                    // Tear down unhealthy worker so next request starts clean.
                    self.shutdownLocked()
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func helloAndLoadVad(vadPath: URL) throws -> ([String], Int) {
        try queue.sync {
            try ensureRunning()
            let h = try send(["op": "hello"])
            guard (h["op"] as? String) == "hello" else {
                throw DictationWorkerError.workerError(h["message"] as? String ?? "Hello failed")
            }
            let devices = h["devices"] as? [String] ?? []
            let v = try send(["op": "load_vad", "path": vadPath.path, "threshold": 0.4])
            guard (v["op"] as? String) == "vad_loaded" else {
                throw DictationWorkerError.workerError(v["message"] as? String ?? "VAD load failed")
            }
            loadedVadPath = vadPath.path
            let frameSamples = (v["frame_samples"] as? NSNumber)?.intValue ?? 0
            return (devices, frameSamples)
        }
    }

    func shutdown() {
        queue.async { [weak self] in
            self?.shutdownLocked()
        }
    }

    func shutdownSync() {
        queue.sync {
            shutdownLocked()
        }
    }

    private func ensureRunning() throws {
        if let proc = process, proc.isRunning { return }
        shutdownLocked()

        guard let binary = Self.locateWorkerBinary() else {
            throw DictationWorkerError.binaryMissing
        }
        let proc = Process()
        proc.executableURL = binary
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            throw DictationWorkerError.failedToLaunch(error.localizedDescription)
        }

        process = proc
        stdinPipe = inPipe
        stdoutPipe = outPipe

        let hello = try send(["op": "hello"])
        if (hello["op"] as? String) == "error" {
            let msg = hello["message"] as? String ?? "Backend init error"
            shutdownLocked()
            throw DictationWorkerError.workerError(msg)
        }
    }

    private func send(_ json: [String: Any], pcm: [Float] = []) throws -> [String: Any] {
        guard let inHandle = stdinPipe?.fileHandleForWriting,
              let outHandle = stdoutPipe?.fileHandleForReading else {
            throw DictationWorkerError.protocolError("Worker pipes not open.")
        }
        let frame = try DictationWire.encodeFrame(json: json, pcm: pcm)
        try inHandle.write(contentsOf: frame)
        let (resp, _) = try DictationWire.decodeFrame(from: outHandle)
        return resp
    }

    private func scheduleUnload(minutes: Int) {
        cancelUnloadTimer()
        guard minutes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.shutdownLocked()
        }
        unloadWork = work
        queue.asyncAfter(deadline: .now() + .seconds(minutes * 60), execute: work)
    }

    private func cancelUnloadTimer() {
        unloadWork?.cancel()
        unloadWork = nil
    }

    private func shutdownLocked() {
        cancelUnloadTimer()
        let hadModel = loadedModelPath != nil
        loadedModelPath = nil
        loadedVadPath = nil
        try? stdinPipe?.fileHandleForWriting.close()
        if let proc = process, proc.isRunning {
            // EOF triggers clean _exit(0) in kirby-asr; terminate only if still alive.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                if proc.isRunning { proc.terminate() }
            }
        }
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
        if hadModel {
            DispatchQueue.main.async { [weak self] in
                self?.onLoadedStateChanged?(false)
            }
        }
    }
}
