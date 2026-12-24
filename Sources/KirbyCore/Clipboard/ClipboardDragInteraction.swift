import AppKit
import SwiftUI

// MARK: - Native Click-and-Drag Out for Clipboard Items

enum ClipboardDragBuilder {
    private static let urlNameType = NSPasteboard.PasteboardType("public.url-name")

    static func pasteboardWriters(for item: ClipboardItem, blobsDir: URL) -> [NSPasteboardWriting] {
        switch item.kind {
        case .files:
            return item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }

        case .image:
            guard let ref = item.primaryImageBlob else { return [] }
            let url = blobsDir.appendingPathComponent(ref.filename)
            guard let data = try? Data(contentsOf: url) else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setData(data, forType: .png)
            if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                pbItem.setData(tiff, forType: .tiff)
            }
            if FileManager.default.fileExists(atPath: url.path) {
                pbItem.setString(url.absoluteString, forType: .fileURL)
            }
            return [pbItem]

        case .link:
            guard let urlStr = item.urlString ?? item.fullText else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setString(urlStr, forType: .string)
            pbItem.setString(urlStr, forType: .URL)
            if !item.previewText.isEmpty && item.previewText != urlStr {
                pbItem.setString(item.previewText, forType: urlNameType)
            }
            return [pbItem]

        case .richText:
            let pbItem = NSPasteboardItem()
            if let text = ClipboardCapture.loadText(for: item, blobsDir: blobsDir) {
                pbItem.setString(text, forType: .string)
            }
            for ref in item.blobs where ref.pasteboardType == NSPasteboard.PasteboardType.rtf.rawValue
                || ref.pasteboardType == NSPasteboard.PasteboardType.html.rawValue {
                if let data = try? Data(contentsOf: blobsDir.appendingPathComponent(ref.filename)) {
                    pbItem.setData(data, forType: NSPasteboard.PasteboardType(ref.pasteboardType))
                }
            }
            return [pbItem]

        case .color:
            let pbItem = NSPasteboardItem()
            if let hex = item.colorHex ?? item.fullText {
                pbItem.setString(hex, forType: .string)
            }
            if let ref = item.blobs.first(where: { $0.pasteboardType == NSPasteboard.PasteboardType.color.rawValue }),
               let data = try? Data(contentsOf: blobsDir.appendingPathComponent(ref.filename)) {
                pbItem.setData(data, forType: .color)
            }
            return [pbItem]

        case .text:
            guard let text = ClipboardCapture.loadText(for: item, blobsDir: blobsDir) else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setString(text, forType: .string)
            return [pbItem]

        case .other:
            let pbItem = NSPasteboardItem()
            var wroteAny = false
            for ref in item.blobs {
                let url = blobsDir.appendingPathComponent(ref.filename)
                if let data = try? Data(contentsOf: url) {
                    pbItem.setData(data, forType: NSPasteboard.PasteboardType(ref.pasteboardType))
                    wroteAny = true
                }
            }
            return wroteAny ? [pbItem] : []
        }
    }
}

struct ClipboardRowInteraction: NSViewRepresentable {
    var item: ClipboardItem
    var blobsDir: URL
    var previewImage: NSImage?
    var onHover: (Bool) -> Void
    var onClick: () -> Void
    var onCopyPlain: () -> Void
    var onOpenLink: () -> Void
    var onQuickLook: () -> Void
    var onSendToShelf: () -> Void
    var onTogglePin: () -> Void
    var onDelete: () -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ v: DragView, context: Context) {
        v.item = item
        v.blobsDir = blobsDir
        v.previewImage = previewImage
        v.onHover = onHover
        v.onClick = onClick
        v.onCopyPlain = onCopyPlain
        v.onOpenLink = onOpenLink
        v.onQuickLook = onQuickLook
        v.onSendToShelf = onSendToShelf
        v.onTogglePin = onTogglePin
        v.onDelete = onDelete
    }

    final class DragView: NSView, NSDraggingSource {
        var item: ClipboardItem?
        var blobsDir: URL?
        var previewImage: NSImage?
        var onHover: ((Bool) -> Void)?
        var onClick: (() -> Void)?
        var onCopyPlain: (() -> Void)?
        var onOpenLink: (() -> Void)?
        var onQuickLook: (() -> Void)?
        var onSendToShelf: (() -> Void)?
        var onTogglePin: (() -> Void)?
        var onDelete: (() -> Void)?

        private var downEvent: NSEvent?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            downEvent = event
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !dragging, let down = downEvent else { return }
            let dx = event.locationInWindow.x - down.locationInWindow.x
            let dy = event.locationInWindow.y - down.locationInWindow.y
            guard hypot(dx, dy) > 4 else { return }
            dragging = true
            startDrag(with: down)
        }

        override func mouseUp(with event: NSEvent) {
            defer { downEvent = nil }
            guard !dragging, event.clickCount == 1 else { return }
            onClick?()
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let item else { return nil }
            window?.makeKey()
            let m = NSMenu()
            func add(_ title: String, _ sel: Selector) {
                let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
                mi.target = self
                m.addItem(mi)
            }
            add("Copy & Paste", #selector(actCopy))
            if item.hasRichFormatting { add("Paste Plain Text", #selector(actCopyPlain)) }
            if item.kind == .link { add("Open Link", #selector(actOpenLink)) }
            if item.kind == .image || item.kind == .files {
                add("Quick Look", #selector(actQuickLook))
                add("Send to Shelf", #selector(actSendToShelf))
            }
            m.addItem(.separator())
            add(item.isPinned ? "Unpin" : "Pin", #selector(actPin))
            add("Delete", #selector(actDelete))
            return m
        }

        @objc private func actCopy() { onClick?() }
        @objc private func actCopyPlain() { onCopyPlain?() }
        @objc private func actOpenLink() { onOpenLink?() }
        @objc private func actQuickLook() { onQuickLook?() }
        @objc private func actSendToShelf() { onSendToShelf?() }
        @objc private func actPin() { onTogglePin?() }
        @objc private func actDelete() { onDelete?() }

        private func startDrag(with event: NSEvent) {
            guard let item, let blobsDir else { return }
            let writers = ClipboardDragBuilder.pasteboardWriters(for: item, blobsDir: blobsDir)
            guard !writers.isEmpty else { return }

            let p = convert(event.locationInWindow, from: nil)
            let dragImg = makeDragPreview(for: item)
            let dragSize = dragImg.size

            let items: [NSDraggingItem] = writers.enumerated().map { idx, writer in
                let di = NSDraggingItem(pasteboardWriter: writer)
                let off = CGFloat(min(idx, 3)) * 5
                di.setDraggingFrame(
                    NSRect(x: p.x - dragSize.width / 2 + off, y: p.y - dragSize.height / 2 - off, width: dragSize.width, height: dragSize.height),
                    contents: dragImg
                )
                return di
            }
            beginDraggingSession(with: items, event: event, source: self)
        }

        private func makeDragPreview(for item: ClipboardItem) -> NSImage {
            if let previewImage {
                let maxSide: CGFloat = 72
                let s = previewImage.size
                if s.width > 0 && s.height > 0 {
                    let scale = min(maxSide / s.width, maxSide / s.height, 1.0)
                    let outSize = NSSize(width: max(28, (s.width * scale).rounded()), height: max(24, (s.height * scale).rounded()))
                    let img = NSImage(size: outSize)
                    img.lockFocus()
                    NSBezierPath(roundedRect: NSRect(origin: .zero, size: outSize), xRadius: 6, yRadius: 6).addClip()
                    previewImage.draw(in: NSRect(origin: .zero, size: outSize))
                    img.unlockFocus()
                    return img
                }
            }
            if item.kind == .files, let first = item.filePaths.first {
                let icon = NSWorkspace.shared.icon(forFile: first)
                icon.size = NSSize(width: 48, height: 48)
                return icon
            }
            // Crisp pill snapshot for text / link / richText / color drags
            let label = String(item.previewText.prefix(28))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let textSize = (label as NSString).size(withAttributes: attrs)
            let pillSize = NSSize(width: min(200, max(54, textSize.width + 20)), height: 24)
            let img = NSImage(size: pillSize)
            img.lockFocus()
            let rect = NSRect(origin: .zero, size: pillSize)
            NSColor.controlAccentColor.withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            (label as NSString).draw(
                in: NSRect(x: 10, y: (pillSize.height - textSize.height) / 2, width: pillSize.width - 20, height: textSize.height),
                withAttributes: attrs
            )
            img.unlockFocus()
            return img
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            downEvent = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                dragging = false
                downEvent = nil
            }
        }
    }
}
