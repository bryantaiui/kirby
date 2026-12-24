import AppKit
import CoreGraphics
import Foundation

// MARK: - Clipboard-Safe Text Injection (Cmd+V via CGEvent)

enum DictationPaster {
    private static let internalMarkerType = NSPasteboard.PasteboardType("local.kirby.internal")
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private struct SavedPasteboardItem {
        let entries: [(NSPasteboard.PasteboardType, Data)]
    }

    static func paste(_ text: String, preserveClipboard: Bool) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general

        let saved: [SavedPasteboardItem] = preserveClipboard ? snapshot(pb) : []

        pb.clearContents()
        let transientItem = NSPasteboardItem()
        transientItem.setString(text, forType: .string)
        transientItem.setData(Data(), forType: internalMarkerType)
        transientItem.setData(Data(), forType: transientType)
        pb.writeObjects([transientItem])
        let writtenCount = pb.changeCount

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            postCommandV()

            if preserveClipboard && !saved.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    if pb.changeCount == writtenCount {
                        restore(saved, to: pb)
                    }
                }
            }
        }
    }

    static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private static func snapshot(_ pb: NSPasteboard) -> [SavedPasteboardItem] {
        guard let items = pb.pasteboardItems else { return [] }
        return items.compactMap { item in
            let entries: [(NSPasteboard.PasteboardType, Data)] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
            return entries.isEmpty ? nil : SavedPasteboardItem(entries: entries)
        }
    }

    private static func restore(_ saved: [SavedPasteboardItem], to pb: NSPasteboard) {
        pb.clearContents()
        let restored: [NSPasteboardItem] = saved.map { s in
            let item = NSPasteboardItem()
            for (type, data) in s.entries {
                item.setData(data, forType: type)
            }
            item.setData(Data(), forType: internalMarkerType)
            item.setData(Data(), forType: transientType)
            return item
        }
        pb.writeObjects(restored)
    }

    static func postCommandV() {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgAnnotatedSessionEventTap)
        up.post(tap: .cgAnnotatedSessionEventTap)
    }
}
