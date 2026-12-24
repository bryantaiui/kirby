import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Global Dictation Hotkey Listener (CGEventTap)
// Supports Option+Space (or custom shortcut) in Toggle or Hold mode, plus Escape to cancel while recording.

final class DictationHotkeyManager {
    var onToggle: (() -> Void)?
    var onHoldStart: (() -> Void)?
    var onHoldStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onShortcutCaptured: ((Int, UInt64) -> Void)?

    var enabled = true
    var activationMode: ActivationMode = .toggle
    var hotkeyKeyCode: Int = 49
    var hotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue
    var isRecording = false
    var isCapturingShortcut = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var holdActive = false
    private var swallowedKeyDown = false

    static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !AXIsProcessTrusted(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func start() -> Bool {
        guard eventTap == nil else { return true }
        guard Self.hasAccessibilityPermission() else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let mgr = Unmanaged<DictationHotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
                return mgr.handle(type: type, event: event)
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
        return true
    }

    func stop() {
        holdActive = false
        swallowedKeyDown = false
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

    deinit {
        stop()
    }

    private func relevantModifiers(_ flags: CGEventFlags) -> CGEventFlags {
        flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
    }

    private func matchesShortcut(keyCode: Int, flags: CGEventFlags) -> Bool {
        guard keyCode == hotkeyKeyCode else { return false }
        let wanted = relevantModifiers(CGEventFlags(rawValue: hotkeyModifiers))
        let actual = relevantModifiers(flags)
        return actual == wanted
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Live shortcut capture inside DictationView
        if isCapturingShortcut {
            if type == .keyDown {
                let mods = relevantModifiers(flags)
                if keyCode == 53 && mods.isEmpty {
                    isCapturingShortcut = false
                    DispatchQueue.main.async { [weak self] in
                        self?.onShortcutCaptured?(self?.hotkeyKeyCode ?? 49, self?.hotkeyModifiers ?? CGEventFlags.maskAlternate.rawValue)
                    }
                    return nil
                }
                if !mods.isEmpty || (keyCode >= 96 && keyCode <= 122) {
                    isCapturingShortcut = false
                    let capturedMods = mods.rawValue
                    DispatchQueue.main.async { [weak self] in
                        self?.hotkeyKeyCode = keyCode
                        self?.hotkeyModifiers = capturedMods
                        self?.onShortcutCaptured?(keyCode, capturedMods)
                    }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard enabled else { return Unmanaged.passUnretained(event) }

        // While recording, Escape cancels dictation and is swallowed.
        if isRecording && type == .keyDown && keyCode == 53 && relevantModifiers(flags).isEmpty {
            holdActive = false
            swallowedKeyDown = false
            DispatchQueue.main.async { [weak self] in self?.onCancel?() }
            return nil
        }

        if type == .keyDown {
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if matchesShortcut(keyCode: keyCode, flags: flags) {
                if isRepeat { return nil }
                swallowedKeyDown = true
                if activationMode == .toggle {
                    DispatchQueue.main.async { [weak self] in self?.onToggle?() }
                } else {
                    if !holdActive {
                        holdActive = true
                        DispatchQueue.main.async { [weak self] in self?.onHoldStart?() }
                    }
                }
                return nil
            }
        } else if type == .keyUp {
            if keyCode == hotkeyKeyCode && (swallowedKeyDown || holdActive) {
                swallowedKeyDown = false
                if activationMode == .hold && holdActive {
                    holdActive = false
                    DispatchQueue.main.async { [weak self] in self?.onHoldStop?() }
                }
                return nil
            }
        } else if type == .flagsChanged {
            if activationMode == .hold && holdActive {
                let wanted = relevantModifiers(CGEventFlags(rawValue: hotkeyModifiers))
                let actual = relevantModifiers(flags)
                if !wanted.isEmpty && !actual.contains(wanted) {
                    holdActive = false
                    swallowedKeyDown = false
                    DispatchQueue.main.async { [weak self] in self?.onHoldStop?() }
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }
}
