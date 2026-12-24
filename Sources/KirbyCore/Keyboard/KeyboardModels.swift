import Foundation

// MARK: - USB HID Keyboard Usage Catalog

struct HIDKeyUsage: Identifiable, Hashable {
    let usage: UInt64
    let label: String
    let shortLabel: String
    let karabinerName: String

    var id: UInt64 { usage }

    static let modifierPage: UInt64 = 0x700000000

    static let leftControl  = HIDKeyUsage(usage: 0x7000000E0, label: "Left Control",  shortLabel: "⌃ L",   karabinerName: "left_control")
    static let leftShift    = HIDKeyUsage(usage: 0x7000000E1, label: "Left Shift",    shortLabel: "⇧ L",   karabinerName: "left_shift")
    static let leftOption   = HIDKeyUsage(usage: 0x7000000E2, label: "Left Option / Alt", shortLabel: "⌥ L", karabinerName: "left_option")
    static let leftCommand  = HIDKeyUsage(usage: 0x7000000E3, label: "Left Command / Win", shortLabel: "⌘ L", karabinerName: "left_command")
    static let rightControl = HIDKeyUsage(usage: 0x7000000E4, label: "Right Control", shortLabel: "⌃ R",   karabinerName: "right_control")
    static let rightShift   = HIDKeyUsage(usage: 0x7000000E5, label: "Right Shift",   shortLabel: "⇧ R",   karabinerName: "right_shift")
    static let rightOption  = HIDKeyUsage(usage: 0x7000000E6, label: "Right Option / Alt", shortLabel: "⌥ R", karabinerName: "right_option")
    static let rightCommand = HIDKeyUsage(usage: 0x7000000E7, label: "Right Command / Win", shortLabel: "⌘ R", karabinerName: "right_command")
    static let capsLock     = HIDKeyUsage(usage: 0x700000039, label: "Caps Lock",     shortLabel: "⇪",     karabinerName: "caps_lock")
    static let fnGlobe      = HIDKeyUsage(usage: 0xFF00000003, label: "Fn / Globe",   shortLabel: "fn",    karabinerName: "fn")
    static let escape       = HIDKeyUsage(usage: 0x700000029, label: "Escape",        shortLabel: "esc",   karabinerName: "escape")
    static let returnKey    = HIDKeyUsage(usage: 0x700000028, label: "Return",        shortLabel: "↩",     karabinerName: "return_or_enter")
    static let tab          = HIDKeyUsage(usage: 0x70000002B, label: "Tab",           shortLabel: "⇥",     karabinerName: "tab")
    static let delete       = HIDKeyUsage(usage: 0x70000002A, label: "Delete",        shortLabel: "⌫",     karabinerName: "delete_or_backspace")
    static let fwdDelete    = HIDKeyUsage(usage: 0x70000004C, label: "Forward Delete", shortLabel: "⌦",    karabinerName: "delete_forward")
    static let grave        = HIDKeyUsage(usage: 0x700000035, label: "Grave / ~",     shortLabel: "`",     karabinerName: "grave_accent_and_tilde")
    static let space        = HIDKeyUsage(usage: 0x70000002C, label: "Space",         shortLabel: "Space", karabinerName: "spacebar")

    static let modifiers: [HIDKeyUsage] = [
        leftControl, leftOption, leftCommand, leftShift,
        rightControl, rightOption, rightCommand, rightShift,
        capsLock, fnGlobe, escape,
    ]

    static let catalog: [HIDKeyUsage] = {
        var items: [HIDKeyUsage] = modifiers + [returnKey, tab, delete, fwdDelete, grave, space]
        // Arrows
        items.append(HIDKeyUsage(usage: 0x70000004F, label: "Right Arrow", shortLabel: "→", karabinerName: "right_arrow"))
        items.append(HIDKeyUsage(usage: 0x700000050, label: "Left Arrow",  shortLabel: "←", karabinerName: "left_arrow"))
        items.append(HIDKeyUsage(usage: 0x700000051, label: "Down Arrow",  shortLabel: "↓", karabinerName: "down_arrow"))
        items.append(HIDKeyUsage(usage: 0x700000052, label: "Up Arrow",    shortLabel: "↑", karabinerName: "up_arrow"))
        // F1-F12
        for i in 1...12 {
            let code = UInt64(0x39 + i)
            items.append(HIDKeyUsage(usage: modifierPage | code, label: "F\(i)", shortLabel: "F\(i)", karabinerName: "f\(i)"))
        }
        // A-Z
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for (idx, ch) in letters.enumerated() {
            let code = UInt64(0x04 + idx)
            let s = String(ch)
            items.append(HIDKeyUsage(usage: modifierPage | code, label: s, shortLabel: s, karabinerName: s.lowercased()))
        }
        // 1-9, 0
        let digits = Array("1234567890")
        for (idx, ch) in digits.enumerated() {
            let code = UInt64(0x1E + idx)
            let s = String(ch)
            items.append(HIDKeyUsage(usage: modifierPage | code, label: s, shortLabel: s, karabinerName: s))
        }
        return items
    }()

    static let byUsage: [UInt64: HIDKeyUsage] = {
        Dictionary(uniqueKeysWithValues: catalog.map { ($0.usage, $0) })
    }()

    static let byKarabinerName: [String: UInt64] = {
        var map = Dictionary(uniqueKeysWithValues: catalog.map { ($0.karabinerName, $0.usage) })
        // Common Karabiner aliases
        map["left_alt"] = leftOption.usage
        map["right_alt"] = rightOption.usage
        map["left_gui"] = leftCommand.usage
        map["right_gui"] = rightCommand.usage
        map["apple_vendor_top_case_key_code"] = fnGlobe.usage
        map["fn"] = fnGlobe.usage
        return map
    }()

    static func displayName(for usage: UInt64) -> String {
        byUsage[usage]?.label ?? String(format: "0x%llX", usage)
    }

    static func shortName(for usage: UInt64) -> String {
        byUsage[usage]?.shortLabel ?? String(format: "0x%llX", usage)
    }

    static func usage(forKarabinerKeyCode name: String) -> UInt64? {
        byKarabinerName[name.lowercased()]
    }
}

// MARK: - Models

struct KeyMappingRule: Codable, Equatable, Identifiable {
    var id: UUID
    var fromUsage: UInt64
    var toUsage: UInt64
    var enabled: Bool

    init(id: UUID = UUID(), fromUsage: UInt64, toUsage: UInt64, enabled: Bool = true) {
        self.id = id
        self.fromUsage = fromUsage
        self.toUsage = toUsage
        self.enabled = enabled
    }

    /// Windows keyboard → Mac modifier layout:
    /// Control stays Control, Windows (Left Command in macOS HID) → Left Option, Alt (Left Option) → Left Command.
    static func windowsToMacPreset() -> [KeyMappingRule] {
        [
            KeyMappingRule(fromUsage: HIDKeyUsage.leftCommand.usage, toUsage: HIDKeyUsage.leftOption.usage),
            KeyMappingRule(fromUsage: HIDKeyUsage.leftOption.usage, toUsage: HIDKeyUsage.leftCommand.usage),
        ]
    }
}

struct KeyboardProfile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var vendorID: Int
    var productID: Int
    var enabled: Bool
    var rules: [KeyMappingRule]

    static func makeID(vendorID: Int, productID: Int) -> String {
        String(format: "%04x:%04x", vendorID, productID)
    }

    var vidPidLabel: String {
        String(format: "%04X:%04X", vendorID, productID)
    }
}

struct ConnectedKeyboard: Equatable, Identifiable {
    var id: String
    var vendorID: Int
    var productID: Int
    var productName: String
    var transport: String
    var isBuiltIn: Bool

    var vidPidLabel: String {
        String(format: "%04X:%04X", vendorID, productID)
    }
}

// MARK: - Karabiner-Elements Simple Modifications Importer

enum KarabinerImporter {
    static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/karabiner/karabiner.json")
    }

    static func parseSimpleModifications(data: Data) -> [KeyboardProfile] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]] else {
            return []
        }

        let active = profiles.first(where: { ($0["selected"] as? Bool) == true }) ?? profiles.first
        guard let devices = active?["devices"] as? [[String: Any]] else {
            return []
        }

        var result: [KeyboardProfile] = []
        for dev in devices {
            guard let idents = dev["identifiers"] as? [String: Any],
                  let vendorID = (idents["vendor_id"] as? NSNumber)?.intValue,
                  let productID = (idents["product_id"] as? NSNumber)?.intValue,
                  let mods = dev["simple_modifications"] as? [[String: Any]],
                  !mods.isEmpty else {
                continue
            }

            let rules: [KeyMappingRule] = mods.compactMap { entry in
                guard let fromDict = entry["from"] as? [String: Any],
                      let fromCode = fromDict["key_code"] as? String,
                      let toArr = entry["to"] as? [[String: Any]],
                      let toCode = toArr.first?["key_code"] as? String,
                      let fromUsage = HIDKeyUsage.usage(forKarabinerKeyCode: fromCode),
                      let toUsage = HIDKeyUsage.usage(forKarabinerKeyCode: toCode) else {
                    return nil
                }
                return KeyMappingRule(fromUsage: fromUsage, toUsage: toUsage, enabled: true)
            }

            guard !rules.isEmpty else { continue }
            let id = KeyboardProfile.makeID(vendorID: vendorID, productID: productID)
            let name = (dev["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name! : "External Keyboard (\(id.uppercased()))")
            result.append(KeyboardProfile(
                id: id,
                name: displayName,
                vendorID: vendorID,
                productID: productID,
                enabled: true,
                rules: rules
            ))
        }
        return result
    }
}
