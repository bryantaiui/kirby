import Foundation

final class KeyboardStore: ObservableObject {
    static var persistEnabled = true

    @Published var profiles: [KeyboardProfile] = []
    @Published var connectedDevices: [ConnectedKeyboard] = []
    @Published var karabinerActive = false
    @Published var shareModifiersAcrossKeyboards: Bool = UserDefaults.standard.object(forKey: "keyboardCrossModifierSync") as? Bool ?? true
    @Published var hasAccessibility = false
    @Published var statusMessage: String? = nil

    private let engine = KeyboardEngine()
    private let modifierSync = KeyboardModifierSync()
    private let fileURL: URL

    var externalDevices: [ConnectedKeyboard] {
        connectedDevices.filter { !$0.isBuiltIn }
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Paths.dir.appendingPathComponent("keyboard.json")
    }

    func start() {
        load()
        if profiles.isEmpty && Self.persistEnabled {
            importFromKarabiner(silent: true)
        }
        engine.startMonitoring { [weak self] in
            self?.modifierSync.resetState()
            self?.refresh()
        }
        refresh()
    }

    func stop() {
        modifierSync.stop()
        engine.stopMonitoring()
    }

    func refresh() {
        connectedDevices = engine.connectedKeyboards()
        // Update stored names from live connected hardware when available
        var changed = false
        for dev in connectedDevices where !dev.isBuiltIn {
            if let idx = profiles.firstIndex(where: { $0.id == dev.id }),
               profiles[idx].name != dev.productName && !dev.productName.isEmpty {
                profiles[idx].name = dev.productName
                changed = true
            }
        }
        if changed { save() }
        karabinerActive = KeyboardEngine.isKarabinerRunning()
        hasAccessibility = KeyboardModifierSync.hasAccessibilityPermission()
        syncModifierTap()
        applyAllEnabled()
    }

    func setShareModifiersAcrossKeyboards(_ on: Bool) {
        shareModifiersAcrossKeyboards = on
        UserDefaults.standard.set(on, forKey: "keyboardCrossModifierSync")
        syncModifierTap()
    }

    func requestAccessibility() {
        KeyboardModifierSync.requestAccessibilityPermission()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.hasAccessibility = KeyboardModifierSync.hasAccessibilityPermission()
            self.syncModifierTap()
        }
    }

    private func syncModifierTap() {
        guard Self.persistEnabled else { return }
        if shareModifiersAcrossKeyboards && hasAccessibility {
            _ = modifierSync.start()
        } else {
            modifierSync.stop()
        }
    }

    func profile(for device: ConnectedKeyboard) -> KeyboardProfile? {
        profiles.first { $0.id == device.id }
    }

    func savedOnlyProfiles() -> [KeyboardProfile] {
        let liveIDs = Set(externalDevices.map(\.id))
        return profiles.filter { !liveIDs.contains($0.id) }
    }

    func ensureProfile(for device: ConnectedKeyboard) -> KeyboardProfile {
        if let existing = profile(for: device) { return existing }
        let created = KeyboardProfile(
            id: device.id,
            name: device.productName,
            vendorID: device.vendorID,
            productID: device.productID,
            enabled: true,
            rules: []
        )
        profiles.append(created)
        save()
        return created
    }

    func toggleProfile(_ id: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx].enabled.toggle()
        save()
        applyProfile(profiles[idx])
    }

    func applyWindowsToMacPreset(for device: ConnectedKeyboard) {
        var prof = ensureProfile(for: device)
        prof.enabled = true
        prof.rules = KeyMappingRule.windowsToMacPreset()
        upsertProfile(prof)
        applyProfile(prof)
        statusMessage = "Applied Win → Mac preset to \(device.productName)"
        clearStatusLater()
    }

    func addRule(for device: ConnectedKeyboard, from: UInt64 = HIDKeyUsage.leftCommand.usage, to: UInt64 = HIDKeyUsage.leftOption.usage) {
        var prof = ensureProfile(for: device)
        prof.rules.append(KeyMappingRule(fromUsage: from, toUsage: to, enabled: true))
        upsertProfile(prof)
        applyProfile(prof)
    }

    func addRule(profileID: String, from: UInt64, to: UInt64) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].rules.append(KeyMappingRule(fromUsage: from, toUsage: to, enabled: true))
        save()
        applyProfile(profiles[idx])
    }

    func updateRule(profileID: String, rule: KeyMappingRule) {
        guard let pIdx = profiles.firstIndex(where: { $0.id == profileID }),
              let rIdx = profiles[pIdx].rules.firstIndex(where: { $0.id == rule.id }) else { return }
        profiles[pIdx].rules[rIdx] = rule
        save()
        applyProfile(profiles[pIdx])
    }

    func removeRule(profileID: String, ruleID: UUID) {
        guard let pIdx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[pIdx].rules.removeAll { $0.id == ruleID }
        save()
        applyProfile(profiles[pIdx])
    }

    func removeProfile(_ id: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        let removed = profiles.remove(at: idx)
        save()
        _ = engine.apply(vendorID: removed.vendorID, productID: removed.productID, rules: [])
    }

    func importFromKarabiner(silent: Bool = false) {
        let url = KarabinerImporter.defaultConfigURL
        guard let data = try? Data(contentsOf: url) else {
            if !silent {
                statusMessage = "No karabiner.json found"
                clearStatusLater()
            }
            return
        }
        let imported = KarabinerImporter.parseSimpleModifications(data: data)
        guard !imported.isEmpty else {
            if !silent {
                statusMessage = "No simple modifications found"
                clearStatusLater()
            }
            return
        }
        for prof in imported {
            upsertProfile(prof)
            if !silent { applyProfile(prof) }
        }
        if !silent {
            statusMessage = "Imported \(imported.count) device\(imported.count == 1 ? "" : "s") from Karabiner"
            clearStatusLater()
        }
    }

    func save() {
        guard Self.persistEnabled else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(profiles) {
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func load() {
        guard Self.persistEnabled else { return }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([KeyboardProfile].self, from: data) else {
            return
        }
        profiles = decoded
    }

    private func upsertProfile(_ profile: KeyboardProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        save()
    }

    private func applyAllEnabled() {
        for prof in profiles {
            applyProfile(prof)
        }
    }

    private func applyProfile(_ prof: KeyboardProfile) {
        guard Self.persistEnabled else { return }
        let rules = prof.enabled ? prof.rules : []
        _ = engine.apply(vendorID: prof.vendorID, productID: prof.productID, rules: rules)
    }

    private func clearStatusLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.statusMessage = nil
        }
    }
}
