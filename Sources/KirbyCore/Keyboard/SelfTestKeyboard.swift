import Foundation

extension SelfTest {
    static let keyboardTests: [(String, () -> Void)] = [
        ("testKeyboardHIDUsagesAndPresets", testKeyboardHIDUsagesAndPresets),
        ("testKarabinerJSONImportAndStoreRoundTrip", testKarabinerJSONImportAndStoreRoundTrip),
        ("testCrossKeyboardModifierSyncStateAndTranslation", testCrossKeyboardModifierSyncStateAndTranslation),
    ]

    private static func testKeyboardHIDUsagesAndPresets() {
        let preset = KeyMappingRule.windowsToMacPreset()
        check(preset.count == 2, "Win→Mac preset should contain 2 swap rules")
        check(preset[0].fromUsage == HIDKeyUsage.leftCommand.usage && preset[0].toUsage == HIDKeyUsage.leftOption.usage,
              "left_command (Win) maps to left_option")
        check(preset[1].fromUsage == HIDKeyUsage.leftOption.usage && preset[1].toUsage == HIDKeyUsage.leftCommand.usage,
              "left_option (Alt) maps to left_command")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "left_control") == HIDKeyUsage.leftControl.usage,
              "left_control lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "left_option") == HIDKeyUsage.leftOption.usage,
              "left_option lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "left_command") == HIDKeyUsage.leftCommand.usage,
              "left_command lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "left_alt") == HIDKeyUsage.leftOption.usage,
              "left_alt alias lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "left_gui") == HIDKeyUsage.leftCommand.usage,
              "left_gui alias lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "caps_lock") == HIDKeyUsage.capsLock.usage,
              "caps_lock lookup")
        check(HIDKeyUsage.usage(forKarabinerKeyCode: "fn") == HIDKeyUsage.fnGlobe.usage,
              "fn lookup")
    }

    private static func testKarabinerJSONImportAndStoreRoundTrip() {
        let sample = """
        {
          "profiles": [
            {
              "name": "Default profile",
              "selected": true,
              "devices": [
                {
                  "identifiers": {
                    "is_keyboard": true,
                    "product_id": 854,
                    "vendor_id": 1241
                  },
                  "simple_modifications": [
                    { "from": { "key_code": "left_command" }, "to": [{ "key_code": "left_option" }] },
                    { "from": { "key_code": "left_option" }, "to": [{ "key_code": "left_command" }] }
                  ]
                }
              ]
            }
          ]
        }
        """
        let imported = KarabinerImporter.parseSimpleModifications(data: Data(sample.utf8))
        check(imported.count == 1, "expected 1 imported profile, got \(imported.count)")
        guard let prof = imported.first else { return }
        check(prof.vendorID == 1241 && prof.productID == 854, "Ducky VID/PID preserved")
        check(prof.id == "04d9:0356", "profile ID formatting: \(prof.id)")
        check(prof.rules.count == 2, "expected 2 imported rules")

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-kb-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let savedPersist = KeyboardStore.persistEnabled
        KeyboardStore.persistEnabled = true
        defer { KeyboardStore.persistEnabled = savedPersist }

        let store = KeyboardStore(fileURL: tmp)
        store.profiles = imported
        store.save()

        let reloaded = KeyboardStore(fileURL: tmp)
        reloaded.load()
        check(reloaded.profiles == imported, "keyboard.json persistence round-trip")
    }

    private static func testCrossKeyboardModifierSyncStateAndTranslation() {
        var state = CrossKeyboardModifierState()

        // Hold Left Shift (56) on external keyboard.
        let shiftDown = state.handleFlagsChanged(keyCode: 56, flags: .maskShift)
        check(shiftDown.contains(.maskShift), "Left Shift activates .maskShift")

        let (mergedShift, addedShift) = state.mergedFlags(for: [])
        check(mergedShift == .maskShift && addedShift == .maskShift, "Shift merges onto key event from other keyboard")

        // Also hold Right Option (61) on MacBook keyboard.
        let shiftOpt = state.handleFlagsChanged(keyCode: 61, flags: .maskAlternate)
        check(shiftOpt.contains(.maskShift) && shiftOpt.contains(.maskAlternate),
              "Holding Shift + Right Option across keyboards combines both flags")

        // Release Right Option (61) while Left Shift (56) stays held.
        let afterOptUp = state.handleFlagsChanged(keyCode: 61, flags: [])
        check(afterOptUp.contains(.maskShift) && !afterOptUp.contains(.maskAlternate),
              "Releasing Right Option keeps Left Shift active")

        // Release Left Shift (56).
        let afterShiftUp = state.handleFlagsChanged(keyCode: 56, flags: [])
        check(afterShiftUp.isEmpty && state.activeFlags.isEmpty, "Releasing Left Shift clears all modifiers")

        // Printable vs non-printable classification.
        for kc in [0, 18, 44] {
            check(CrossKeyboardModifierState.isPrintableCharacterKey(kc), "keyCode \(kc) should be printable")
        }
        for kc in [123, 124, 36, 53, 51] {
            check(!CrossKeyboardModifierState.isPrintableCharacterKey(kc), "keyCode \(kc) should NOT be printable")
        }

        // UCKeyTranslate verification (Shift+a -> "A", Shift+1 -> "!").
        let translator = KeyboardUnicodeTranslator()
        if let charsA = translator.translate(keyCode: 0, flags: .maskShift) {
            check(String(utf16CodeUnits: charsA, count: charsA.count) == "A", "Shift+a translates to A")
        } else {
            check(false, "UCKeyTranslate returned nil for Shift+a")
        }
        if let charsBang = translator.translate(keyCode: 18, flags: .maskShift) {
            check(String(utf16CodeUnits: charsBang, count: charsBang.count) == "!", "Shift+1 translates to !")
        } else {
            check(false, "UCKeyTranslate returned nil for Shift+1")
        }
    }
}
