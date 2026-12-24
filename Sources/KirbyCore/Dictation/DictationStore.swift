import AppKit
import CoreAudio
import Foundation

final class DictationStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static var persistEnabled = true

    @Published var settings: DictationSettings = DictationSettings()
    @Published var phase: DictationPhase = .idle
    @Published var levels: [Float] = Array(repeating: 0.06, count: 12)
    @Published var elapsedSeconds: Int = 0
    @Published var workerLoaded = false
    @Published var hasAccessibility = false
    @Published var hasMicrophone = false
    @Published var inputDevices: [AudioDeviceInfo] = []
    @Published var history: [DictationHistoryItem] = []
    @Published var playingID: UUID? = nil
    @Published var isCapturingHotkey = false
    @Published var downloadingModelID: String? = nil
    @Published var downloadProgress: Double = 0
    @Published var downloadError: String? = nil
    @Published var availableModelIDs: Set<String> = []

    var isRecording: Bool { phase == .recording }

    private let hotkeys = DictationHotkeyManager()
    private let recorder = DictationRecorder()
    private let worker = DictationWorkerClient()
    private let overlay = DictationOverlayController()
    private let player = DictationAudioPlayer()

    private var elapsedTimer: Timer?
    private var recordingStartedAt: Date?
    private var mutedOutputBeforeRecord: (id: AudioObjectID, wasMuted: Bool)?
    private var downloadTask: URLSessionDownloadTask?
    private var downloadSession: URLSession?
    private var activeDownloadSpec: ASRModelSpec?

    private let settingsURL: URL
    private let historyURL: URL
    private let recordingsDir: URL

    init(baseDir: URL? = nil) {
        let dir = baseDir ?? Paths.dir
        self.settingsURL = dir.appendingPathComponent("dictation.json")
        self.historyURL = dir.appendingPathComponent("dictation-history.json")
        self.recordingsDir = dir.appendingPathComponent("recordings")
        super.init()
    }

    func start() {
        load()
        refreshPermissions()
        refreshDevices()
        refreshAvailableModels()
        if !availableModelIDs.contains(settings.selectedModelID) {
            if availableModelIDs.contains("qwen3-asr-1.7b-q6") {
                settings.selectedModelID = "qwen3-asr-1.7b-q6"
            } else if availableModelIDs.contains("qwen3-asr-0.6b-q8") {
                settings.selectedModelID = "qwen3-asr-0.6b-q8"
            } else if let first = ASRModelSpec.catalog.first(where: { availableModelIDs.contains($0.id) }) {
                settings.selectedModelID = first.id
            }
        }
        pruneHistory()

        recorder.onLevels = { [weak self] lvls in
            guard let self, self.phase == .recording else { return }
            self.levels = lvls
            self.overlay.update(phase: self.phase, levels: lvls, elapsedSeconds: self.elapsedSeconds)
        }

        worker.onLoadedStateChanged = { [weak self] loaded in
            self?.workerLoaded = loaded
        }

        player.onFinished = { [weak self] in
            self?.playingID = nil
        }

        hotkeys.enabled = settings.enabled
        hotkeys.activationMode = settings.activationMode
        hotkeys.hotkeyKeyCode = settings.hotkeyKeyCode
        hotkeys.hotkeyModifiers = settings.hotkeyModifiers
        hotkeys.onToggle = { [weak self] in self?.toggleRecording() }
        hotkeys.onHoldStart = { [weak self] in self?.startRecording() }
        hotkeys.onHoldStop = { [weak self] in self?.stopRecordingAndTranscribe() }
        hotkeys.onCancel = { [weak self] in self?.cancelRecording() }
        hotkeys.onShortcutCaptured = { [weak self] keyCode, mods in
            guard let self else { return }
            self.isCapturingHotkey = false
            self.settings.hotkeyKeyCode = keyCode
            self.settings.hotkeyModifiers = mods
            self.syncHotkeys()
            self.save()
        }
        _ = hotkeys.start()
    }

    func stop() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        hotkeys.stop()
        recorder.stopAndDiscard()
        player.stop()
        overlay.hide()
        restoreOutputMute()
        worker.shutdownSync()
    }

    func refreshWhenVisible() {
        refreshPermissions()
        refreshDevices()
        refreshAvailableModels()
        if settings.enabled && hasAccessibility {
            _ = hotkeys.start()
        }
    }

    func refreshPermissions() {
        hasAccessibility = DictationHotkeyManager.hasAccessibilityPermission()
        hasMicrophone = DictationRecorder.hasMicrophonePermission()
    }

    func requestAccessibility() {
        DictationHotkeyManager.requestAccessibilityPermission()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshPermissions()
            if self?.hasAccessibility == true {
                _ = self?.hotkeys.start()
            }
        }
    }

    func requestMicrophone() {
        DictationRecorder.requestMicrophonePermission { [weak self] granted in
            self?.hasMicrophone = granted
        }
    }

    func refreshDevices() {
        let ids = CoreAudioHAL.allDeviceIDs()
        inputDevices = ids.compactMap { CoreAudioHAL.deviceInfo($0) }.filter(\.hasInput)
    }

    func refreshAvailableModels() {
        var found = Set<String>()
        for spec in ASRModelSpec.catalog {
            if spec.localURL() != nil {
                found.insert(spec.id)
            }
        }
        availableModelIDs = found
    }

    func updateSettings(_ mutate: (inout DictationSettings) -> Void) {
        let oldModel = settings.selectedModelID
        mutate(&settings)
        syncHotkeys()
        save()
        if oldModel != settings.selectedModelID {
            worker.shutdown()
        }
    }

    func addVocabularyWord(_ raw: String) {
        let parts = raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return }
        var changed = false
        for word in parts {
            let exists = settings.customVocabulary.contains {
                $0.caseInsensitiveCompare(word) == .orderedSame
            }
            if !exists {
                settings.customVocabulary.append(word)
                changed = true
            }
        }
        if changed { save() }
    }

    func removeVocabularyWord(_ word: String) {
        settings.customVocabulary.removeAll { $0 == word }
        save()
    }

    func startShortcutCapture() {
        guard hasAccessibility else {
            requestAccessibility()
            return
        }
        _ = hotkeys.start()
        isCapturingHotkey = true
        hotkeys.isCapturingShortcut = true
    }

    func cancelShortcutCapture() {
        isCapturingHotkey = false
        hotkeys.isCapturingShortcut = false
    }

    // MARK: Recording Lifecycle

    func toggleRecording() {
        switch phase {
        case .recording:
            stopRecordingAndTranscribe()
        case .idle, .error:
            startRecording()
        case .transcribing:
            break
        }
    }

    func startRecording() {
        guard phase == .idle || { if case .error = phase { return true }; return false }() else { return }
        refreshPermissions()
        guard hasMicrophone else {
            requestMicrophone()
            setTransientError("Microphone permission needed")
            return
        }

        let spec = ASRModelSpec.spec(for: settings.selectedModelID)
        guard spec.localURL() != nil else {
            setTransientError("Model not downloaded")
            return
        }

        do {
            if settings.muteWhileRecording {
                let outID = CoreAudioHAL.defaultDeviceID(isInput: false)
                if outID != AudioObjectID(kAudioObjectUnknown) {
                    let wasMuted = CoreAudioHAL.isMuted(outID, scope: kAudioDevicePropertyScopeOutput) ?? false
                    mutedOutputBeforeRecord = (outID, wasMuted)
                    if !wasMuted {
                        _ = CoreAudioHAL.setMuted(true, on: outID, scope: kAudioDevicePropertyScopeOutput)
                    }
                }
            }
            try recorder.start(inputDeviceUID: settings.selectedInputDeviceUID)
            recordingStartedAt = Date()
            elapsedSeconds = 0
            levels = Array(repeating: 0.06, count: 12)
            phase = .recording
            hotkeys.isRecording = true
            overlay.update(phase: phase, levels: levels, elapsedSeconds: 0)

            elapsedTimer?.invalidate()
            elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self, let started = self.recordingStartedAt, self.phase == .recording else { return }
                self.elapsedSeconds = Int(Date().timeIntervalSince(started))
                self.overlay.update(phase: self.phase, levels: self.levels, elapsedSeconds: self.elapsedSeconds)
            }
        } catch {
            restoreOutputMute()
            setTransientError(error.localizedDescription)
        }
    }

    func stopRecordingAndTranscribe() {
        guard phase == .recording else { return }
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        hotkeys.isRecording = false
        let duration = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? Double(elapsedSeconds)
        recordingStartedAt = nil

        let pcm = recorder.stop()
        restoreOutputMute()

        // Ignore ultra-short accidental taps (< 0.15s)
        guard pcm.count >= 2_400 else {
            phase = .idle
            overlay.hide()
            return
        }

        let spec = ASRModelSpec.spec(for: settings.selectedModelID)
        guard let modelURL = spec.localURL() else {
            setTransientError("Model file missing")
            return
        }
        let vadURL = DictationWorkerClient.locateVadModel()
        let lang = settings.selectedLanguage == "auto" ? nil : settings.selectedLanguage
        let useVad = settings.useVad
        let removeFillers = settings.removeFillerWords
        let preserveClip = settings.preserveClipboard
        let unloadMinutes = settings.modelUnloadMinutes
        let vocabulary = settings.customVocabulary

        phase = .transcribing
        overlay.update(phase: .transcribing, levels: levels, elapsedSeconds: elapsedSeconds)

        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.worker.transcribe(
                    pcm: pcm,
                    modelPath: modelURL,
                    vadPath: vadURL,
                    language: lang,
                    useVad: useVad,
                    vocabulary: vocabulary,
                    unloadMinutes: unloadMinutes
                )
                let cleaned = DictationTextCleaner.clean(result.text, removeFillers: removeFillers)
                await MainActor.run {
                    if !cleaned.isEmpty {
                        DictationPaster.paste(cleaned, preserveClipboard: preserveClip)
                        self.recordHistory(
                            text: cleaned,
                            language: result.language ?? lang,
                            duration: duration,
                            pcm: pcm
                        )
                    }
                    self.phase = .idle
                    self.overlay.hide()
                }
            } catch {
                await MainActor.run {
                    self.setTransientError(error.localizedDescription)
                }
            }
        }
    }

    func cancelRecording() {
        guard phase == .recording else { return }
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        recordingStartedAt = nil
        hotkeys.isRecording = false
        recorder.stopAndDiscard()
        restoreOutputMute()
        phase = .idle
        overlay.hide()
    }

    private func restoreOutputMute() {
        guard let prev = mutedOutputBeforeRecord else { return }
        mutedOutputBeforeRecord = nil
        if !prev.wasMuted {
            _ = CoreAudioHAL.setMuted(false, on: prev.id, scope: kAudioDevicePropertyScopeOutput)
        }
    }

    private func setTransientError(_ msg: String) {
        phase = .error(msg)
        overlay.update(phase: .error(msg), levels: levels, elapsedSeconds: elapsedSeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            guard let self, case .error = self.phase else { return }
            self.phase = .idle
        }
    }

    private func syncHotkeys() {
        hotkeys.enabled = settings.enabled
        hotkeys.activationMode = settings.activationMode
        hotkeys.hotkeyKeyCode = settings.hotkeyKeyCode
        hotkeys.hotkeyModifiers = settings.hotkeyModifiers
        if settings.enabled && hasAccessibility {
            _ = hotkeys.start()
        } else if !settings.enabled {
            hotkeys.stop()
        }
    }

    // MARK: History & Retention

    func recordHistory(text: String, language: String?, duration: Double, pcm: [Float]) {
        var fileName: String? = nil
        if Self.persistEnabled && !pcm.isEmpty {
            try? FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
            let name = "kirby-\(Int(Date().timeIntervalSince1970)).wav"
            let url = recordingsDir.appendingPathComponent(name)
            let wav = WAVCodec.encode(pcm: pcm)
            if (try? wav.write(to: url, options: .atomic)) != nil {
                fileName = name
            }
        }
        let item = DictationHistoryItem(
            timestamp: Date(),
            text: text,
            language: language,
            durationSeconds: duration,
            audioFile: fileName
        )
        history.insert(item, at: 0)
        pruneHistory()
        saveHistory()
    }

    func pruneHistory(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(max(1, settings.retentionDays)) * 86_400)
        let fm = FileManager.default

        var kept: [DictationHistoryItem] = []
        for item in history {
            if item.timestamp >= cutoff && kept.count < max(1, settings.historyLimit) {
                kept.append(item)
            } else if let name = item.audioFile, Self.persistEnabled {
                let url = recordingsDir.appendingPathComponent(name)
                try? fm.removeItem(at: url)
            }
        }
        history = kept
    }

    func deleteHistoryItem(_ id: UUID) {
        if playingID == id {
            player.stop()
            playingID = nil
        }
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        let removed = history.remove(at: idx)
        if let name = removed.audioFile, Self.persistEnabled {
            try? FileManager.default.removeItem(at: recordingsDir.appendingPathComponent(name))
        }
        saveHistory()
    }

    func togglePlayback(_ item: DictationHistoryItem) {
        if playingID == item.id {
            player.stop()
            playingID = nil
            return
        }
        guard let name = item.audioFile else { return }
        let url = recordingsDir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        playingID = item.id
        player.play(url: url)
    }

    func copyHistoryText(_ item: DictationHistoryItem) {
        DictationPaster.copyToClipboard(item.text)
    }

    // MARK: Model Download

    func downloadModel(_ spec: ASRModelSpec) {
        guard downloadingModelID == nil else { return }
        downloadError = nil
        downloadingModelID = spec.id
        downloadProgress = 0
        activeDownloadSpec = spec

        let cfg = URLSessionConfiguration.default
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
        downloadSession = session
        let task = session.downloadTask(with: spec.downloadURL)
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadingModelID = nil
        activeDownloadSpec = nil
        downloadProgress = 0
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        downloadProgress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let spec = activeDownloadSpec else { return }
        let modelsDir = Paths.dir.appendingPathComponent("models")
        let dest = modelsDir.appendingPathComponent(spec.filename)
        do {
            try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            refreshAvailableModels()
            updateSettings { $0.selectedModelID = spec.id }
        } catch {
            downloadError = error.localizedDescription
        }
        downloadingModelID = nil
        activeDownloadSpec = nil
        self.downloadTask = nil
        downloadSession?.finishTasksAndInvalidate()
        downloadSession = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error as? NSError, error.code != NSURLErrorCancelled {
            downloadError = error.localizedDescription
        }
        if error != nil {
            downloadingModelID = nil
            activeDownloadSpec = nil
            downloadTask = nil
            downloadSession?.finishTasksAndInvalidate()
            downloadSession = nil
        }
    }

    // MARK: Persistence

    func save() {
        guard Self.persistEnabled else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: settingsURL, options: .atomic)
        }
    }

    func saveHistory() {
        guard Self.persistEnabled else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(history) {
            try? FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: historyURL, options: .atomic)
        }
    }

    func load() {
        guard Self.persistEnabled else { return }
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(DictationSettings.self, from: data) {
            settings = decoded
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? decoder.decode([DictationHistoryItem].self, from: data) {
            history = decoded
        }
    }
}
