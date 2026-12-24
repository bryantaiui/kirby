import CoreGraphics
import Foundation

// MARK: - Settings & Models

enum ActivationMode: String, Codable, CaseIterable, Identifiable {
    case toggle
    case hold

    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggle: "Toggle"
        case .hold: "Hold"
        }
    }
}

struct DictationSettings: Codable, Equatable {
    static let defaultVocabulary: [String] = ["Kirby", "Bryant", "Karabiner", "Handy", "LaTeX"]

    var enabled: Bool = true
    var activationMode: ActivationMode = .toggle
    var hotkeyKeyCode: Int = 49                                    // Space
    var hotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue // Option
    var selectedModelID: String = "qwen3-asr-1.7b-q6"
    var selectedLanguage: String = "auto"                          // "auto", "en", "id"
    var useVad: Bool = true
    var removeFillerWords: Bool = true
    var preserveClipboard: Bool = true
    var muteWhileRecording: Bool = false
    var selectedInputDeviceUID: String? = nil
    var modelUnloadMinutes: Int = 5                                // 0 = never unload
    var historyLimit: Int = 10
    var retentionDays: Int = 3
    var customVocabulary: [String] = DictationSettings.defaultVocabulary

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        activationMode = try c.decodeIfPresent(ActivationMode.self, forKey: .activationMode) ?? .toggle
        hotkeyKeyCode = try c.decodeIfPresent(Int.self, forKey: .hotkeyKeyCode) ?? 49
        hotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .hotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        selectedModelID = try c.decodeIfPresent(String.self, forKey: .selectedModelID) ?? "qwen3-asr-1.7b-q6"
        selectedLanguage = try c.decodeIfPresent(String.self, forKey: .selectedLanguage) ?? "auto"
        useVad = try c.decodeIfPresent(Bool.self, forKey: .useVad) ?? true
        removeFillerWords = try c.decodeIfPresent(Bool.self, forKey: .removeFillerWords) ?? true
        preserveClipboard = try c.decodeIfPresent(Bool.self, forKey: .preserveClipboard) ?? true
        muteWhileRecording = try c.decodeIfPresent(Bool.self, forKey: .muteWhileRecording) ?? false
        selectedInputDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedInputDeviceUID)
        modelUnloadMinutes = try c.decodeIfPresent(Int.self, forKey: .modelUnloadMinutes) ?? 5
        historyLimit = try c.decodeIfPresent(Int.self, forKey: .historyLimit) ?? 10
        retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 3
        customVocabulary = try c.decodeIfPresent([String].self, forKey: .customVocabulary) ?? Self.defaultVocabulary
    }

    var hotkeyDisplayString: String {
        Self.formatHotkey(keyCode: hotkeyKeyCode, modifiers: hotkeyModifiers)
    }

    static func formatHotkey(keyCode: Int, modifiers: UInt64) -> String {
        let flags = CGEventFlags(rawValue: modifiers)
        var parts: [String] = []
        if flags.contains(.maskControl) { parts.append("⌃") }
        if flags.contains(.maskAlternate) { parts.append("⌥") }
        if flags.contains(.maskShift) { parts.append("⇧") }
        if flags.contains(.maskCommand) { parts.append("⌘") }
        parts.append(keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    static func keyName(for keyCode: Int) -> String {
        switch keyCode {
        case 49: "Space"
        case 36: "Return"
        case 48: "Tab"
        case 53: "Esc"
        case 51: "Delete"
        case 0: "A"
        case 1: "S"
        case 2: "D"
        case 3: "F"
        case 4: "H"
        case 5: "G"
        case 6: "Z"
        case 7: "X"
        case 8: "C"
        case 9: "V"
        case 11: "B"
        case 12: "Q"
        case 13: "W"
        case 14: "E"
        case 15: "R"
        case 16: "Y"
        case 17: "T"
        case 31: "O"
        case 32: "U"
        case 34: "I"
        case 35: "P"
        case 37: "L"
        case 38: "J"
        case 40: "K"
        case 45: "N"
        case 46: "M"
        case 122: "F1"
        case 120: "F2"
        case 99: "F3"
        case 118: "F4"
        case 96: "F5"
        case 97: "F6"
        case 98: "F7"
        case 100: "F8"
        case 101: "F9"
        case 109: "F10"
        case 103: "F11"
        case 111: "F12"
        default: "Key \(keyCode)"
        }
    }
}

struct ASRModelSpec: Identifiable, Equatable {
    let id: String
    let name: String
    let filename: String
    let hfRepo: String
    let downloadURL: URL
    let approxMB: Int
    let note: String

    static let catalog: [ASRModelSpec] = [
        ASRModelSpec(
            id: "qwen3-asr-1.7b-q6",
            name: "Qwen3 ASR 1.7B (Q6_K)",
            filename: "Qwen3-ASR-1.7B-Q6_K.gguf",
            hfRepo: "handy-computer/Qwen3-ASR-1.7B-gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/Qwen3-ASR-1.7B-gguf/resolve/main/Qwen3-ASR-1.7B-Q6_K.gguf")!,
            approxMB: 1614,
            note: "Best EN/ID accuracy"
        ),
        ASRModelSpec(
            id: "qwen3-asr-1.7b-q8",
            name: "Qwen3 ASR 1.7B (Q8_0)",
            filename: "Qwen3-ASR-1.7B-Q8_0.gguf",
            hfRepo: "handy-computer/Qwen3-ASR-1.7B-gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/Qwen3-ASR-1.7B-gguf/resolve/main/Qwen3-ASR-1.7B-Q8_0.gguf")!,
            approxMB: 2083,
            note: "Max precision EN/ID"
        ),
        ASRModelSpec(
            id: "qwen3-asr-0.6b-q8",
            name: "Qwen3 ASR 0.6B",
            filename: "Qwen3-ASR-0.6B-Q8_0.gguf",
            hfRepo: "handy-computer/Qwen3-ASR-0.6B-gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/Qwen3-ASR-0.6B-gguf/resolve/main/Qwen3-ASR-0.6B-Q8_0.gguf")!,
            approxMB: 811,
            note: "Fast & compact"
        ),
        ASRModelSpec(
            id: "whisper-large-v3-q8",
            name: "Whisper Large v3",
            filename: "whisper-large-v3-Q8_0.gguf",
            hfRepo: "handy-computer/whisper-large-v3-gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/whisper-large-v3-gguf/resolve/main/whisper-large-v3-Q8_0.gguf")!,
            approxMB: 1591,
            note: "Broad multilingual"
        ),
        ASRModelSpec(
            id: "whisper-large-v3-turbo-q8",
            name: "Whisper Large v3 Turbo",
            filename: "whisper-large-v3-turbo-Q8_0.gguf",
            hfRepo: "handy-computer/whisper-large-v3-turbo-gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/whisper-large-v3-turbo-gguf/resolve/main/whisper-large-v3-turbo-Q8_0.gguf")!,
            approxMB: 845,
            note: "Fast multilingual"
        ),
    ]

    static func spec(for id: String) -> ASRModelSpec {
        catalog.first { $0.id == id } ?? catalog[0]
    }

    /// Locate an already-downloaded model in Kirby's model folder or HuggingFace's local cache.
    func localURL() -> URL? {
        let fm = FileManager.default
        let kirbyModels = Paths.dir.appendingPathComponent("models").appendingPathComponent(filename)
        if fm.fileExists(atPath: kirbyModels.path) {
            return kirbyModels
        }

        // Check ~/.cache/huggingface/hub/models--<owner>--<repo>/snapshots/*/<filename>
        let hfSlug = "models--" + hfRepo.replacingOccurrences(of: "/", with: "--")
        let hfSnapshots = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
            .appendingPathComponent(hfSlug)
            .appendingPathComponent("snapshots")
        if let snaps = try? fm.contentsOfDirectory(at: hfSnapshots, includingPropertiesForKeys: nil) {
            for snap in snaps {
                let candidate = snap.appendingPathComponent(filename)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate.resolvingSymlinksInPath()
                }
            }
        }
        return nil
    }
}

struct DictationHistoryItem: Codable, Identifiable, Equatable {
    var id: UUID
    var timestamp: Date
    var text: String
    var language: String?
    var durationSeconds: Double
    var audioFile: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        text: String,
        language: String? = nil,
        durationSeconds: Double,
        audioFile: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.language = language
        self.durationSeconds = durationSeconds
        self.audioFile = audioFile
    }
}

enum DictationPhase: Equatable {
    case idle
    case recording
    case transcribing
    case error(String)
}

// MARK: - Filler-Word Cleaner (English + Indonesian)

enum DictationTextCleaner {
    private static let fillerRegex: NSRegularExpression = {
        let words = ["um", "umm", "uh", "uhh", "erm", "hmm", "mhm", "eh"]
        let pattern = "(?i)(?<!\\p{L})(?:" + words.joined(separator: "|") + ")(?!\\p{L})[,.]?"
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static let multiSpaceRegex = try! NSRegularExpression(pattern: "\\s{2,}")
    private static let spaceBeforePunctRegex = try! NSRegularExpression(pattern: "\\s+([,.?!;:])")

    static func clean(_ input: String, removeFillers: Bool) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        if removeFillers {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = fillerRegex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }

        let r1 = NSRange(text.startIndex..<text.endIndex, in: text)
        text = spaceBeforePunctRegex.stringByReplacingMatches(in: text, range: r1, withTemplate: "$1")

        let r2 = NSRange(text.startIndex..<text.endIndex, in: text)
        text = multiSpaceRegex.stringByReplacingMatches(in: text, range: r2, withTemplate: " ")

        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        // Strip leading stray comma/period left after removing a leading filler word
        while let first = text.first, first == "," || first == "." {
            text.removeFirst()
            text = text.trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}

// MARK: - Pure Swift 16 kHz Mono PCM16 WAV Writer

enum WAVCodec {
    static let sampleRate: UInt32 = 16_000

    static func encode(pcm: [Float], sampleRate: UInt32 = WAVCodec.sampleRate) -> Data {
        let numSamples = pcm.count
        let dataBytes = UInt32(numSamples * 2)
        let riffSize = UInt32(36) + dataBytes
        var data = Data(capacity: 44 + Int(dataBytes))

        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendU16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: "RIFF".utf8)
        appendU32(riffSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendU32(16)                      // PCM chunk size
        appendU16(1)                       // PCM format
        appendU16(1)                       // mono
        appendU32(sampleRate)
        appendU32(sampleRate * 2)          // byte rate
        appendU16(2)                       // block align
        appendU16(16)                      // bits per sample
        data.append(contentsOf: "data".utf8)
        appendU32(dataBytes)

        for s in pcm {
            let clamped = max(-1.0, min(1.0, s))
            var intSample = Int16((clamped * Float(Int16.max)).rounded()).littleEndian
            withUnsafeBytes(of: &intSample) { data.append(contentsOf: $0) }
        }
        return data
    }
}
