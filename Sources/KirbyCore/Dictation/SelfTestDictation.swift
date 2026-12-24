import Foundation

extension SelfTest {
    static let dictationTests: [(String, () -> Void)] = [
        ("testDictationFramingAndWAVCodec", testDictationFramingAndWAVCodec),
        ("testDictationTextCleanerAndHistory", testDictationTextCleanerAndHistory),
        ("testDictationWorkerHelloAndVadSmoke", testDictationWorkerHelloAndVadSmoke),
    ]

    private static func testDictationFramingAndWAVCodec() {
        let pcm: [Float] = [0.0, 0.25, -0.5, 1.0, -1.0]
        let req: [String: Any] = [
            "op": "transcribe",
            "use_vad": true,
            "language": "en",
            "vocabulary": ["Kirby", "Bryant"],
        ]
        do {
            let encoded = try DictationWire.encodeFrame(json: req, pcm: pcm)
            let (decodedJSON, decodedPCM) = try DictationWire.decodeFrame(from: encoded)
            check((decodedJSON["op"] as? String) == "transcribe", "frame op round-trip")
            check((decodedJSON["use_vad"] as? Bool) == true, "frame bool round-trip")
            check((decodedJSON["language"] as? String) == "en", "frame language round-trip")
            check((decodedJSON["vocabulary"] as? [String]) == ["Kirby", "Bryant"], "frame vocabulary round-trip")
            check(decodedPCM == pcm, "frame PCM float32 round-trip")
        } catch {
            check(false, "DictationWire round-trip threw: \(error)")
        }

        // Backward-compatible decode when older dictation.json lacks customVocabulary
        let legacyJSON = #"{"enabled":true,"selectedModelID":"qwen3-asr-0.6b-q8","selectedLanguage":"auto"}"#
        if let decoded = try? JSONDecoder().decode(DictationSettings.self, from: Data(legacyJSON.utf8)) {
            check(decoded.customVocabulary == DictationSettings.defaultVocabulary, "legacy settings default vocabulary")
            check(decoded.selectedModelID == "qwen3-asr-0.6b-q8", "legacy selectedModelID preserved")
        } else {
            check(false, "legacy DictationSettings failed to decode")
        }

        let wav = WAVCodec.encode(pcm: pcm, sampleRate: 16_000)
        check(wav.count == 44 + pcm.count * 2, "WAV size = 44 header + 2*N samples, got \(wav.count)")
        check(String(data: wav.prefix(4), encoding: .ascii) == "RIFF", "WAV starts with RIFF")
        check(String(data: wav.subdata(in: 8..<12), encoding: .ascii) == "WAVE", "WAV contains WAVE")
        check(String(data: wav.subdata(in: 36..<40), encoding: .ascii) == "data", "WAV contains data chunk")
    }

    private static func testDictationTextCleanerAndHistory() {
        check(
            DictationTextCleaner.clean("Um, I want to uh test, hmm, this eh feature.", removeFillers: true)
                == "I want to test, this feature.",
            "EN/ID filler removal and punctuation cleanup"
        )
        check(
            DictationTextCleaner.clean("Um, keep this", removeFillers: false) == "Um, keep this",
            "filler removal can be disabled"
        )

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-dict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let savedPersist = DictationStore.persistEnabled
        DictationStore.persistEnabled = false
        defer { DictationStore.persistEnabled = savedPersist }

        let store = DictationStore(baseDir: tmpDir)
        store.settings.historyLimit = 2
        store.settings.retentionDays = 3

        let old = DictationHistoryItem(timestamp: Date().addingTimeInterval(-5 * 86_400), text: "old", durationSeconds: 1.0)
        let r1 = DictationHistoryItem(timestamp: Date(), text: "one", durationSeconds: 1.2)
        let r2 = DictationHistoryItem(timestamp: Date(), text: "two", durationSeconds: 1.4)
        let r3 = DictationHistoryItem(timestamp: Date(), text: "three", durationSeconds: 1.6)
        store.history = [r3, r2, r1, old]
        store.pruneHistory()
        check(store.history.map(\.text) == ["three", "two"], "retention + limit pruning keeps newest 2")
    }

    private static func testDictationWorkerHelloAndVadSmoke() {
        guard DictationWorkerClient.locateWorkerBinary() != nil,
              let vadPath = DictationWorkerClient.locateVadModel() else {
            print("  SKIP (kirby-asr binary or silero-vad model not built yet)")
            return
        }

        let client = DictationWorkerClient()
        defer { client.shutdownSync() }
        do {
            let (devices, frameSamples) = try client.helloAndLoadVad(vadPath: vadPath)
            check(!devices.isEmpty, "kirby-asr reports at least 1 compute device")
            check(frameSamples > 0, "Silero VAD reports positive frame_samples: \(frameSamples)")
        } catch {
            check(false, "kirby-asr hello/vad smoke failed: \(error)")
        }
    }
}
