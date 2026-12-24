import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

// MARK: - Pure Testable Cross-Keyboard Modifier State Machine

struct CrossKeyboardModifierState {
    private static let modifierFlagByKeyCode: [Int: CGEventFlags] = [
        56: .maskShift,     // kVK_Shift
        60: .maskShift,     // kVK_RightShift
        59: .maskControl,   // kVK_Control
        62: .maskControl,   // kVK_RightControl
        58: .maskAlternate, // kVK_Option
        61: .maskAlternate, // kVK_RightOption
        55: .maskCommand,   // kVK_Command
        54: .maskCommand,   // kVK_RightCommand
    ]

    private static let nonPrintableKeyCodes: Set<Int> = {
        var s: Set<Int> = [
            36, // Return
            48, // Tab
            51, // Delete
            53, // Escape
            71, // Clear
            76, // Keypad Enter
        ]
        s.formUnion(54...64)  // Modifiers, Caps Lock, Fn
        s.formUnion(96...126) // F-keys, Home, End, PageUp, PageDown, FwdDelete, Arrows
        return s
    }()

    private(set) var heldKeys: Set<Int> = []

    var activeFlags: CGEventFlags {
        var out: CGEventFlags = []
        for key in heldKeys {
            if let f = Self.modifierFlagByKeyCode[key] {
                out.formUnion(f)
            }
        }
        return out
    }

    mutating func handleFlagsChanged(keyCode: Int, flags: CGEventFlags) -> CGEventFlags {
        if let flag = Self.modifierFlagByKeyCode[keyCode] {
            if flags.contains(flag) {
                heldKeys.insert(keyCode)
            } else {
                heldKeys.remove(keyCode)
            }
        }
        return flags.union(activeFlags)
    }

    func mergedFlags(for eventFlags: CGEventFlags) -> (merged: CGEventFlags, added: CGEventFlags) {
        let extra = activeFlags.subtracting(eventFlags)
        return (eventFlags.union(activeFlags), extra)
    }

    mutating func reset() {
        heldKeys.removeAll()
    }

    static func isPrintableCharacterKey(_ keyCode: Int) -> Bool {
        !nonPrintableKeyCodes.contains(keyCode)
    }
}

// MARK: - Cached Keyboard Layout Translator (UCKeyTranslate)

final class KeyboardUnicodeTranslator {
    private var layoutData: Data?
    private var sourceObserver: NSObjectProtocol?

    init() {
        reloadLayout()
        sourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadLayout()
        }
    }

    deinit {
        if let sourceObserver {
            DistributedNotificationCenter.default().removeObserver(sourceObserver)
        }
    }

    func reloadLayout() {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else {
            layoutData = nil
            return
        }
        layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    }

    func translate(keyCode: UInt16, flags: CGEventFlags) -> [UniChar]? {
        if layoutData == nil { reloadLayout() }
        guard let data = layoutData else { return nil }

        var modState: UInt32 = 0
        if flags.contains(.maskShift) { modState |= UInt32(shiftKey) }
        if flags.contains(.maskAlphaShift) { modState |= UInt32(alphaLock) }
        if flags.contains(.maskAlternate) { modState |= UInt32(optionKey) }
        if flags.contains(.maskControl) { modState |= UInt32(controlKey) }
        if flags.contains(.maskCommand) { modState |= UInt32(cmdKey) }
        let carbonMods = (modState >> 8) & 0xFF

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var actualLen: Int = 0

        let status: OSStatus = data.withUnsafeBytes { buf in
            guard let ptr = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(-1)
            }
            return UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDown),
                carbonMods,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &actualLen,
                &chars
            )
        }
        guard status == noErr, actualLen > 0 else { return nil }
        return Array(chars.prefix(actualLen))
    }
}

// MARK: - Global CGEventTap for Cross-Keyboard Modifier Sharing
// Merges Shift/Option/Command/Control held on one physical keyboard onto events from any other keyboard.

final class KeyboardModifierSync {
    private var state = CrossKeyboardModifierState()
    private let translator = KeyboardUnicodeTranslator()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var wakeObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?

    var isRunning: Bool { eventTap != nil }

    static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if !AXIsProcessTrusted(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func start() -> Bool {
        guard eventTap == nil else { return true }
        guard Self.hasAccessibilityPermission() else { return false }

        let types: [CGEventType] = [
            .flagsChanged,
            .keyDown,
            .keyUp,
            .leftMouseDown,
            .leftMouseUp,
            .leftMouseDragged,
            .rightMouseDown,
            .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let sync = Unmanaged<KeyboardModifierSync>.fromOpaque(userInfo).takeUnretainedValue()
                return sync.handle(type: type, event: event)
            },
            userInfo: ctx
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetState()
        }
        resignObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetState()
        }

        return true
    }

    func stop() {
        state.reset()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let resignObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    func resetState() {
        state.reset()
    }

    deinit {
        stop()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            state.reset()
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .flagsChanged:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let merged = state.handleFlagsChanged(keyCode: keyCode, flags: event.flags)
            if merged != event.flags {
                event.flags = merged
            }

        case .keyDown, .keyUp:
            if state.activeFlags.isEmpty { break }
            let (merged, added) = state.mergedFlags(for: event.flags)
            if !added.isEmpty {
                event.flags = merged
                if type == .keyDown,
                   !added.intersection([.maskShift, .maskAlternate]).isEmpty,
                   !merged.contains(.maskCommand),
                   !merged.contains(.maskControl) {
                    let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
                    if CrossKeyboardModifierState.isPrintableCharacterKey(keyCode),
                       var chars = translator.translate(keyCode: UInt16(keyCode), flags: merged) {
                        event.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
                    }
                }
            }

        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .scrollWheel:
            if !state.activeFlags.isEmpty {
                event.flags.formUnion(state.activeFlags)
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }
}
