import CryptoKit
import Foundation

// MARK: - Clipboard Item Kinds & Filters

enum ClipboardItemKind: String, Codable, CaseIterable, Identifiable {
    case text
    case link
    case image
    case files
    case richText
    case color
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .image: "Image"
        case .files: "Files"
        case .richText: "Rich"
        case .color: "Color"
        case .other: "Data"
        }
    }

    var symbol: String {
        switch self {
        case .text: "doc.text"
        case .link: "link"
        case .image: "photo"
        case .files: "folder"
        case .richText: "doc.richtext"
        case .color: "paintpalette"
        case .other: "shippingbox"
        }
    }
}

enum ClipboardFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case links
    case images
    case files
    case pinned

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .links: "Links"
        case .images: "Images"
        case .files: "Files"
        case .pinned: "Pinned"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .text: "doc.text"
        case .links: "link"
        case .images: "photo"
        case .files: "folder"
        case .pinned: "pin.fill"
        }
    }

    func matches(_ item: ClipboardItem) -> Bool {
        switch self {
        case .all: true
        case .text: item.kind == .text || item.kind == .richText || item.kind == .color
        case .links: item.kind == .link
        case .images: item.kind == .image
        case .files: item.kind == .files
        case .pinned: item.isPinned
        }
    }
}

enum ClipboardRetention: String, Codable, CaseIterable, Identifiable {
    case minutes30
    case hour1
    case hours24
    case days7
    case forever

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minutes30: "30 min"
        case .hour1: "1 hour"
        case .hours24: "24 hours"
        case .days7: "7 days"
        case .forever: "Forever"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .minutes30: 1_800
        case .hour1: 3_600
        case .hours24: 86_400
        case .days7: 604_800
        case .forever: nil
        }
    }
}

struct ClipboardSettings: Codable, Equatable {
    var enabled: Bool = true
    var retention: ClipboardRetention = .hours24
    var maxItems: Int = 200
    var maxBlobBudgetMB: Int = 150
    var autoPasteOnSelect: Bool = true
    var globalHotkeyEnabled: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        retention = try c.decodeIfPresent(ClipboardRetention.self, forKey: .retention) ?? .hours24
        maxItems = try c.decodeIfPresent(Int.self, forKey: .maxItems) ?? 200
        maxBlobBudgetMB = try c.decodeIfPresent(Int.self, forKey: .maxBlobBudgetMB) ?? 150
        autoPasteOnSelect = try c.decodeIfPresent(Bool.self, forKey: .autoPasteOnSelect) ?? true
        globalHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalHotkeyEnabled) ?? true
    }
}

struct ClipboardBlobRef: Codable, Equatable {
    var pasteboardType: String
    var filename: String
    var byteCount: Int
}

struct ClipboardItem: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: ClipboardItemKind
    var contentHash: String
    var copiedAt: Date
    var sourceAppName: String?
    var sourceBundleID: String?
    var isPinned: Bool
    var previewText: String
    var fullText: String?
    var urlString: String?
    var urlHost: String?
    var filePaths: [String]
    var imageWidth: Int?
    var imageHeight: Int?
    var colorHex: String?
    var totalBytes: Int
    var blobs: [ClipboardBlobRef]

    init(
        id: UUID = UUID(),
        kind: ClipboardItemKind,
        contentHash: String,
        copiedAt: Date = Date(),
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        isPinned: Bool = false,
        previewText: String,
        fullText: String? = nil,
        urlString: String? = nil,
        urlHost: String? = nil,
        filePaths: [String] = [],
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        colorHex: String? = nil,
        totalBytes: Int = 0,
        blobs: [ClipboardBlobRef] = []
    ) {
        self.id = id
        self.kind = kind
        self.contentHash = contentHash
        self.copiedAt = copiedAt
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.isPinned = isPinned
        self.previewText = previewText
        self.fullText = fullText
        self.urlString = urlString
        self.urlHost = urlHost
        self.filePaths = filePaths
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.colorHex = colorHex
        self.totalBytes = totalBytes
        self.blobs = blobs
    }

    var primaryImageBlob: ClipboardBlobRef? {
        blobs.first { $0.pasteboardType == "public.png" } ?? blobs.first
    }

    var hasRichFormatting: Bool {
        kind == .richText && blobs.contains {
            $0.pasteboardType == "public.rtf" || $0.pasteboardType == "public.html"
        }
    }

    var byteSummary: String {
        if totalBytes <= 0 { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
    }
}

// MARK: - Pure Classification & Formatting Helpers

enum ClipboardClassifier {
    static let maxInlineTextBytes = 8_192
    static let maxPreviewChars = 240

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    static func makePreview(from text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxPreviewChars { return collapsed }
        return String(collapsed.prefix(maxPreviewChars)) + "…"
    }

    static func detectURL(in raw: String) -> (url: String, host: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isNewline || $0.isWhitespace }),
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host,
              !host.isEmpty else {
            return nil
        }
        return (trimmed, host.lowercased())
    }

    static func detectHexColor(in raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())
        guard (hex.count == 3 || hex.count == 6 || hex.count == 8),
              hex.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        if hex.count == 3 {
            let expanded = hex.map { "\($0)\($0)" }.joined()
            return "#" + expanded.uppercased()
        }
        return "#" + hex.uppercased()
    }

    static func relativeAgeString(from date: Date, now: Date = Date()) -> String {
        let secs = max(0, Int(now.timeIntervalSince(date)))
        if secs < 60 { return "now" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        return "\(days)d"
    }
}
