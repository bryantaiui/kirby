import AppKit
import Foundation
import ImageIO

// MARK: - Clipboard History Store (Persistent, Private 0o600, Bounded LRU Thumbnails)

final class ClipboardStore: ObservableObject {
    static var persistEnabled = true

    @Published var items: [ClipboardItem] = []
    @Published var settings: ClipboardSettings = ClipboardSettings()
    @Published var searchQuery: String = ""
    @Published var filter: ClipboardFilter = .all
    @Published var selectedID: UUID? = nil
    @Published var copiedToastID: UUID? = nil
    @Published var canUndo: Bool = false

    var onQuickLook: (([URL], Int) -> Void)?
    var onPasteIntoFrontApp: (() -> Void)?
    var onHotkeySettingChanged: ((Bool) -> Void)?

    let baseDir: URL
    let metadataURL: URL
    let settingsURL: URL
    let blobsDir: URL

    private let watcher: ClipboardWatcher
    private let ioQueue = DispatchQueue(label: "kirby.clipboard.io", qos: .utility)
    private var undoStack: [ClipboardItem] = []
    private var toastRevert: DispatchWorkItem?

    // Bounded in-memory image thumbnail cache
    private let maxThumbCache = 24
    private var thumbCache: [String: NSImage] = [:]
    private var thumbOrder: [String] = []

    init(baseDir: URL? = nil, pasteboard: NSPasteboard = .general) {
        let root = baseDir ?? Paths.dir.appendingPathComponent("clipboard")
        self.baseDir = root
        self.metadataURL = root.appendingPathComponent("clipboard.json")
        self.settingsURL = root.appendingPathComponent("settings.json")
        self.blobsDir = root.appendingPathComponent("blobs")
        self.watcher = ClipboardWatcher(pasteboard: pasteboard)
    }

    func start() {
        load()
        prune()
        watcher.onChange = { [weak self] payload in
            guard let self, self.settings.enabled else { return }
            self.ingest(payload)
        }
        if settings.enabled {
            watcher.start()
        }
    }

    func stop() {
        watcher.stop()
    }

    func refreshWhenVisible() {
        prune()
    }

    // MARK: Settings

    func updateSettings(_ mutate: (inout ClipboardSettings) -> Void) {
        let oldEnabled = settings.enabled
        let oldHotkey = settings.globalHotkeyEnabled
        mutate(&settings)
        saveSettings()
        if oldEnabled != settings.enabled {
            if settings.enabled { watcher.start() } else { watcher.stop() }
        }
        if oldHotkey != settings.globalHotkeyEnabled {
            onHotkeySettingChanged?(settings.globalHotkeyEnabled)
        }
        prune()
    }

    // MARK: Query & Filtering

    func filteredItems() -> [ClipboardItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = items.filter { item in
            guard filter.matches(item) else { return false }
            guard !query.isEmpty else { return true }
            if item.previewText.lowercased().contains(query) { return true }
            if let full = item.fullText, full.lowercased().contains(query) { return true }
            if let url = item.urlString, url.lowercased().contains(query) { return true }
            if let app = item.sourceAppName, app.lowercased().contains(query) { return true }
            if let hex = item.colorHex, hex.lowercased().contains(query) { return true }
            if item.filePaths.contains(where: { $0.lowercased().contains(query) }) { return true }
            return false
        }
        return filtered.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
            return a.copiedAt > b.copiedAt
        }
    }

    // MARK: Ingest & Deduplication

    func ingest(_ payload: CapturedClipboardPayload) {
        var newItem = payload.item

        // Deduplicate by contentHash: bump existing entry to top while preserving pin state.
        if let idx = items.firstIndex(where: { $0.contentHash == newItem.contentHash }) {
            var existing = items.remove(at: idx)
            existing.copiedAt = newItem.copiedAt
            if let src = newItem.sourceAppName, !src.isEmpty {
                existing.sourceAppName = src
                existing.sourceBundleID = newItem.sourceBundleID
            }
            items.insert(existing, at: 0)
            prune(now: newItem.copiedAt)
            saveMetadata()
            return
        }

        // Persist blobs privately (0o600)
        if Self.persistEnabled && !payload.blobPayloads.isEmpty {
            ensureDirectories()
            var keptRefs: [ClipboardBlobRef] = []
            for ref in newItem.blobs {
                if let entry = payload.blobPayloads.first(where: { $0.filename == ref.filename }) {
                    let dst = blobsDir.appendingPathComponent(ref.filename)
                    FS.writePrivate(entry.data, to: dst)
                    keptRefs.append(ref)
                }
            }
            newItem.blobs = keptRefs
        }

        items.insert(newItem, at: 0)
        prune(now: newItem.copiedAt)
        saveMetadata()
    }

    // MARK: Actions

    @discardableResult
    func copyItem(
        _ item: ClipboardItem,
        plainTextOnly: Bool = false,
        autoPaste: Bool = false,
        to pb: NSPasteboard = .general
    ) -> Bool {
        let ok = ClipboardCapture.restore(item, blobsDir: blobsDir, to: pb, plainTextOnly: plainTextOnly)
        guard ok else { return false }
        watcher.ignoreNextChangeCount(pb.changeCount)
        flashCopied(item.id)
        if autoPaste && settings.autoPasteOnSelect && AXIsProcessTrusted() {
            onPasteIntoFrontApp?()
        }
        return true
    }

    func togglePin(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        saveMetadata()
    }

    func delete(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        undoStack = [removed]
        canUndo = true
        if selectedID == id { selectedID = nil }
        removeOrphanBlobs()
        saveMetadata()
    }

    func clearUnpinned() {
        let unpinned = items.filter { !$0.isPinned }
        guard !unpinned.isEmpty else { return }
        undoStack = unpinned
        canUndo = true
        items.removeAll { !$0.isPinned }
        if let sel = selectedID, !items.contains(where: { $0.id == sel }) {
            selectedID = nil
        }
        removeOrphanBlobs()
        saveMetadata()
    }

    func undo() {
        guard !undoStack.isEmpty else { return }
        let restored = undoStack
        undoStack.removeAll()
        canUndo = false
        let existingIDs = Set(items.map(\.id))
        for r in restored where !existingIDs.contains(r.id) {
            items.append(r)
        }
        items.sort { $0.copiedAt > $1.copiedAt }
        saveMetadata()
    }

    func quickLook(_ item: ClipboardItem) {
        switch item.kind {
        case .files:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) }
            guard !urls.isEmpty else { return }
            onQuickLook?(urls, 0)
        case .image:
            guard let ref = item.primaryImageBlob else { return }
            let url = blobsDir.appendingPathComponent(ref.filename)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            onQuickLook?([url], 0)
        default:
            break
        }
    }

    func openLink(_ item: ClipboardItem) {
        guard let s = item.urlString ?? item.fullText, let url = URL(string: s) else { return }
        NSWorkspace.shared.open(url)
    }

    func sendToShelf(_ item: ClipboardItem, shelf: ShelfModel) {
        switch item.kind {
        case .files:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) }
            _ = shelf.addToShelf(urls)
        case .image:
            guard let ref = item.primaryImageBlob else { return }
            let url = blobsDir.appendingPathComponent(ref.filename)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = shelf.addToShelf([url])
            }
        default:
            break
        }
    }

    // MARK: Thumbnails (Downsampled LRU)

    func thumbnail(for item: ClipboardItem) -> NSImage? {
        guard item.kind == .image, let ref = item.primaryImageBlob else { return nil }
        let key = ref.filename
        if let cached = thumbCache[key] {
            touchThumb(key)
            return cached
        }
        let url = blobsDir.appendingPathComponent(key)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbCache[key] = img
        touchThumb(key)
        while thumbOrder.count > maxThumbCache {
            let oldest = thumbOrder.removeFirst()
            thumbCache.removeValue(forKey: oldest)
        }
        return img
    }

    private func touchThumb(_ key: String) {
        if let idx = thumbOrder.firstIndex(of: key) {
            thumbOrder.remove(at: idx)
        }
        thumbOrder.append(key)
    }

    // MARK: Pruning & Storage Hygiene

    func prune(now: Date = Date()) {
        var changed = false

        // 1. Retention window (pinned items are always immune)
        if let maxAge = settings.retention.seconds {
            let cutoff = now.addingTimeInterval(-maxAge)
            let before = items.count
            items.removeAll { !$0.isPinned && $0.copiedAt < cutoff }
            if items.count != before { changed = true }
        }

        // 2. Max unpinned item count
        let limit = max(1, settings.maxItems)
        var unpinnedSeen = 0
        let beforeCount = items.count
        items = items.filter { item in
            if item.isPinned { return true }
            unpinnedSeen += 1
            return unpinnedSeen <= limit
        }
        if items.count != beforeCount { changed = true }

        // 3. Total blob byte budget (drop oldest unpinned blob items first)
        let maxBytes = max(10, settings.maxBlobBudgetMB) * 1024 * 1024
        var totalBlobBytes = items.reduce(0) { sum, item in
            sum + item.blobs.reduce(0) { $0 + $1.byteCount }
        }
        if totalBlobBytes > maxBytes {
            for idx in items.indices.reversed() {
                if totalBlobBytes <= maxBytes { break }
                if items[idx].isPinned { continue }
                let b = items[idx].blobs.reduce(0) { $0 + $1.byteCount }
                if b > 0 {
                    totalBlobBytes -= b
                    items.remove(at: idx)
                    changed = true
                }
            }
        }

        if changed {
            saveMetadata()
        }
        removeOrphanBlobs()
    }

    private func removeOrphanBlobs() {
        guard Self.persistEnabled else { return }
        // Keep blobs referenced by either active items or the undo stack.
        var liveFiles = Set<String>()
        for item in items {
            for b in item.blobs { liveFiles.insert(b.filename) }
        }
        for item in undoStack {
            for b in item.blobs { liveFiles.insert(b.filename) }
        }
        thumbOrder.removeAll { key in
            if liveFiles.contains(key) { return false }
            thumbCache.removeValue(forKey: key)
            return true
        }
        let dir = blobsDir
        ioQueue.async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for name in files where !liveFiles.contains(name) {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    // MARK: Keyboard Navigation

    func handleKey(keyCode: Int, mods: NSEvent.ModifierFlags, key: String?, quickLookVisible: Bool) -> Bool {
        if mods.contains(.command) && key == "z" && canUndo {
            undo()
            return true
        }
        if quickLookVisible && (keyCode == 125 || keyCode == 126 || keyCode == 123 || keyCode == 124) {
            return false
        }
        let list = filteredItems()
        guard !list.isEmpty else { return false }

        switch keyCode {
        case 125: // Down arrow
            if let sel = selectedID, let idx = list.firstIndex(where: { $0.id == sel }) {
                selectedID = list[min(list.count - 1, idx + 1)].id
            } else {
                selectedID = list[0].id
            }
            return true
        case 126: // Up arrow
            if let sel = selectedID, let idx = list.firstIndex(where: { $0.id == sel }) {
                selectedID = list[max(0, idx - 1)].id
            } else {
                selectedID = list[list.count - 1].id
            }
            return true
        case 36: // Return -> copy & paste selected
            let target = list.first { $0.id == selectedID } ?? list[0]
            return copyItem(target, autoPaste: true)
        case 49: // Space -> Quick Look for image/files
            if let target = list.first(where: { $0.id == selectedID }),
               target.kind == .image || target.kind == .files {
                quickLook(target)
                return true
            }
            return false
        case 51: // Delete -> remove selected
            if let sel = selectedID {
                delete(sel)
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: Persistence

    func saveMetadata() {
        guard Self.persistEnabled else { return }
        ensureDirectories()
        let snapshot = items
        let url = metadataURL
        ioQueue.async {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(snapshot) {
                FS.writePrivate(data, to: url)
            }
        }
    }

    func saveMetadataSync() {
        guard Self.persistEnabled else { return }
        ensureDirectories()
        let snapshot = items
        let url = metadataURL
        ioQueue.sync {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(snapshot) {
                FS.writePrivate(data, to: url)
            }
        }
    }

    func saveSettings() {
        guard Self.persistEnabled else { return }
        ensureDirectories()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(settings) {
            FS.writePrivate(data, to: settingsURL)
        }
    }

    func load() {
        guard Self.persistEnabled else { return }
        ensureDirectories()
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(ClipboardSettings.self, from: data) {
            settings = decoded
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? dec.decode([ClipboardItem].self, from: data) {
            items = decoded
        }
    }

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: blobsDir, withIntermediateDirectories: true)
    }

    private func flashCopied(_ id: UUID) {
        toastRevert?.cancel()
        copiedToastID = id
        let w = DispatchWorkItem { [weak self] in
            if self?.copiedToastID == id { self?.copiedToastID = nil }
        }
        toastRevert = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }
}
