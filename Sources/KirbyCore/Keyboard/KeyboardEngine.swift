import AppKit
import Foundation
import IOKit
import IOKit.hid

// MARK: - Kernel HID UserKeyMapping Engine (zero daemon, zero Accessibility needed)

final class KeyboardEngine {
    typealias CreateClientFn = @convention(c) (CFAllocator?) -> AnyObject?
    typealias CopyServicesFn = @convention(c) (AnyObject) -> CFArray?
    typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> CFTypeRef?
    typealias SetPropertyFn  = @convention(c) (AnyObject, CFString, CFTypeRef?) -> Bool

    private let createClient: CreateClientFn?
    private let copyServices: CopyServicesFn?
    private let copyProperty: CopyPropertyFn?
    private let setProperty: SetPropertyFn?

    private var manager: IOHIDManager?
    private var wakeObserver: NSObjectProtocol?
    private var onDevicesChanged: (() -> Void)?

    init() {
        func sym<T>(_ name: String) -> T? {
            guard let ptr = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }
        createClient = sym("IOHIDEventSystemClientCreate")
        copyServices = sym("IOHIDEventSystemClientCopyServices")
        copyProperty = sym("IOHIDServiceClientCopyProperty")
        setProperty  = sym("IOHIDServiceClientSetProperty")
    }

    deinit {
        stopMonitoring()
    }

    func startMonitoring(onChange: @escaping () -> Void) {
        guard manager == nil else { return }
        onDevicesChanged = onChange

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, _ in
            guard let context else { return }
            let engine = Unmanaged<KeyboardEngine>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                engine.onDevicesChanged?()
            }
        }, ctx)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, _ in
            guard let context else { return }
            let engine = Unmanaged<KeyboardEngine>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                engine.onDevicesChanged?()
            }
        }, ctx)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self?.onDevicesChanged?()
            }
        }
    }

    func stopMonitoring() {
        if let mgr = manager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        onDevicesChanged = nil
    }

    func connectedKeyboards() -> [ConnectedKeyboard] {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let devs = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> else { return [] }

        var byID: [String: ConnectedKeyboard] = [:]
        for dev in devs {
            let vid = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let name = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "Keyboard"
            let transport = (IOHIDDeviceGetProperty(dev, kIOHIDTransportKey as CFString) as? String) ?? ""
            let builtInProp = (IOHIDDeviceGetProperty(dev, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue ?? false

            // Skip virtual Karabiner keyboard devices
            if name.localizedCaseInsensitiveContains("karabiner") { continue }
            if vid == 0 && pid == 0 { continue }

            let isBuiltIn = builtInProp || transport.uppercased() == "SPI"
            let id = KeyboardProfile.makeID(vendorID: vid, productID: pid)
            let kb = ConnectedKeyboard(
                id: id,
                vendorID: vid,
                productID: pid,
                productName: name,
                transport: transport.isEmpty ? "HID" : transport,
                isBuiltIn: isBuiltIn
            )
            // Prefer non-built-in or richer name if duplicated
            if let existing = byID[id] {
                if existing.productName == "Keyboard" && name != "Keyboard" {
                    byID[id] = kb
                }
            } else {
                byID[id] = kb
            }
        }
        return byID.values.sorted {
            if $0.isBuiltIn != $1.isBuiltIn { return !$0.isBuiltIn }
            return $0.productName.localizedCaseInsensitiveCompare($1.productName) == .orderedAscending
        }
    }

    @discardableResult
    func apply(vendorID: Int, productID: Int, rules: [KeyMappingRule]) -> Bool {
        let mappingArray: [[String: NSNumber]] = rules
            .filter(\.enabled)
            .map { [
                "HIDKeyboardModifierMappingSrc": NSNumber(value: $0.fromUsage),
                "HIDKeyboardModifierMappingDst": NSNumber(value: $0.toUsage),
            ] }

        if let applied = applyViaIOHID(vendorID: vendorID, productID: productID, mappings: mappingArray), applied {
            return true
        }
        return applyViaHidutil(vendorID: vendorID, productID: productID, mappings: mappingArray)
    }

    private func applyViaIOHID(vendorID: Int, productID: Int, mappings: [[String: NSNumber]]) -> Bool? {
        guard let createClient, let copyServices, let copyProperty, let setProperty else {
            return nil
        }
        guard let client = createClient(kCFAllocatorDefault) else { return nil }
        guard let services = copyServices(client) as? [AnyObject] else { return false }

        var matched = 0
        var okCount = 0
        for service in services {
            let vid = (copyProperty(service, "VendorID" as CFString) as? NSNumber)?.intValue ?? -1
            let pid = (copyProperty(service, "ProductID" as CFString) as? NSNumber)?.intValue ?? -1
            guard vid == vendorID && pid == productID else { continue }

            let builtIn = (copyProperty(service, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
            let transport = (copyProperty(service, "Transport" as CFString) as? String) ?? ""
            if builtIn || transport.uppercased() == "SPI" { continue }

            let product = (copyProperty(service, "Product" as CFString) as? String) ?? ""
            if product.localizedCaseInsensitiveContains("karabiner") { continue }

            matched += 1
            if setProperty(service, "UserKeyMapping" as CFString, mappings as CFArray) {
                okCount += 1
            }
        }
        return matched > 0 && okCount > 0
    }

    private func applyViaHidutil(vendorID: Int, productID: Int, mappings: [[String: NSNumber]]) -> Bool {
        let matching = String(format: "{\"VendorID\":%d,\"ProductID\":%d}", vendorID, productID)
        let payloadDict: [String: Any] = ["UserKeyMapping": mappings.map { dict in
            [
                "HIDKeyboardModifierMappingSrc": dict["HIDKeyboardModifierMappingSrc"]!.uint64Value,
                "HIDKeyboardModifierMappingDst": dict["HIDKeyboardModifierMappingDst"]!.uint64Value,
            ]
        }]
        guard let data = try? JSONSerialization.data(withJSONObject: payloadDict),
              let payload = String(data: data, encoding: .utf8) else {
            return false
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        proc.arguments = ["property", "--matching", matching, "--set", payload]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// True only when Karabiner actually has an active virtual HID keyboard mounted
    /// (avoids false positives from Karabiner's idle background LaunchDaemons after quitting the app).
    static func isKarabinerRunning() -> Bool {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let devs = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> else { return false }
        for dev in devs {
            let name = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? ""
            if name.localizedCaseInsensitiveContains("karabiner") {
                return true
            }
        }
        return false
    }
}
