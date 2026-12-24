import AppKit
import Foundation

extension SelfTest {
    static let iconTests: [(String, () -> Void)] = [
        ("testMenuBarIconIsTemplateAndSized", testMenuBarIconBasics),
        ("testMenuBarIconStatePriority", testMenuBarIconPriority),
        ("testKirbyArtworkGeometry", testKirbyArtworkGeometry),
        ("testAppIconIconset", testAppIconIconset),
    ]

    /// Alpha-coverage helper: (count of pixels with alpha > 20, bounding box in pixel coords).
    private static func coverage(_ rep: NSBitmapImageRep) -> (count: Int, minX: Int, maxX: Int, minY: Int, maxY: Int) {
        var n = 0, x0 = Int.max, x1 = -1, y0 = Int.max, y1 = -1
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.08 {
                n += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        } }
        return (n, x0, x1, y0, y1)
    }

    private static func testMenuBarIconBasics() {
        let img = MenuBarIcon.image(for: .resting(hasItems: false))
        check(img.size == NSSize(width: 18, height: 18), "menu bar icon is 18×18 pt")
        check(img.isTemplate, "menu bar icon is a template image (macOS tints it)")
        for st: MenuBarIconState in [.resting(hasItems: true), .downloading, .dropHover, .flash, .micMuted] {
            check(MenuBarIcon.image(for: st).isTemplate, "every state stays a template: \(st)")
        }
        guard let rep = MenuBarIcon.bitmap(img, scale: 4) else { check(false, "rasterize icon"); return }
        let c = coverage(rep)
        check(c.count > 600, "the Kirby glyph actually draws pixels (\(c.count))")
        // ~15.5 pt glyph box centred in 18 pt: 4× → pixels ~4…68 of 72.
        check(c.minX >= 3 && c.maxX <= 69 && c.minY >= 3 && c.maxY <= 69, "glyph stays inside the ~15.5 pt box (\(c.minX)…\(c.maxX), \(c.minY)…\(c.maxY))")
        check(c.maxX - c.minX > 40 && c.maxY - c.minY > 35, "glyph fills most of its box")
        let mid = Double(c.minX + c.maxX) / 2
        check(abs(mid - 36) < 4, "glyph is horizontally centred (\(mid))")
        if let dotRep = MenuBarIcon.bitmap(MenuBarIcon.image(for: .resting(hasItems: true)), scale: 4) {
            let d = coverage(dotRep)
            check(d.count != c.count, "the 'has items' indicator changes the image")
            check(d.maxX <= 71 && d.maxY <= 71, "indicator stays inside the 18 pt slot")
        } else { check(false, "rasterize dotted icon") }
    }

    private static func testMenuBarIconPriority() {
        typealias I = MenuBarIcon
        check(I.state(dropHover: true, flash: true, downloading: true, micMuted: true, hasItems: true) == .dropHover, "drop hover wins")
        check(I.state(dropHover: false, flash: true, downloading: true, micMuted: true, hasItems: true) == .flash, "flash beats mic-mute")
        check(I.state(dropHover: false, flash: false, downloading: true, micMuted: true, hasItems: true) == .micMuted, "mic-mute beats downloading")
        check(I.state(dropHover: false, flash: false, downloading: true, micMuted: false, hasItems: true) == .downloading, "downloading beats resting")
        check(I.state(dropHover: false, flash: false, downloading: false, micMuted: false, hasItems: true) == .resting(hasItems: true), "resting with items")
        check(I.state(dropHover: false, flash: false, downloading: false, micMuted: false, hasItems: false) == .resting(hasItems: false), "resting empty")
        check(I.symbolName(for: .downloading) == "arrow.down.circle", "downloading symbol")
        check(I.symbolName(for: .dropHover) == "tray.and.arrow.down.fill", "drop symbol")
        check(I.symbolName(for: .flash) == "checkmark.circle.fill", "flash symbol")
        check(I.symbolName(for: .micMuted) == "mic.slash.fill", "mic muted symbol")
        check(I.symbolName(for: .resting(hasItems: true)) == nil && I.symbolName(for: .resting(hasItems: false)) == nil, "resting uses Kirby mark, not a symbol")
    }

    private static func testKirbyArtworkGeometry() {
        let img = KirbyArtwork.trimmedImage
        check(img.size.width > 50 && img.size.height > 50, "trimmed Kirby artwork loaded (\(img.size))")
        check(img.isTemplate, "Kirby artwork is marked as template")
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
            check(false, "decode trimmed Kirby bitmap")
            return
        }
        check((rep.colorAt(x: 2, y: 2)?.alphaComponent ?? 1) < 0.05, "trimmed corners stay transparent")
        let center = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)
        check((center?.alphaComponent ?? 0) > 0.9, "Kirby body center is opaque")
    }

    private static func testAppIconIconset() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-iconset-\(UUID().uuidString).iconset")
        defer { try? FileManager.default.removeItem(at: dir) }
        check(AppIconArt.writeIconset(to: dir), "iconset written")
        let names = ["icon_16x16", "icon_16x16@2x", "icon_32x32", "icon_32x32@2x", "icon_128x128", "icon_128x128@2x",
                     "icon_256x256", "icon_256x256@2x", "icon_512x512", "icon_512x512@2x"]
        for n in names { check(FileManager.default.fileExists(atPath: dir.appendingPathComponent(n + ".png").path), "\(n).png exists") }
        guard let big = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent("icon_512x512@2x.png"))) ?? Data()) else {
            check(false, "decode 1024 icon"); return
        }
        check(big.pixelsWide == 1024 && big.pixelsHigh == 1024, "largest icon is 1024²")
        check((big.colorAt(x: 2, y: 2)?.alphaComponent ?? 1) < 0.05, "corners are transparent (squircle, not a full-bleed square)")
        let body = big.colorAt(x: 150, y: 512)
        check((body?.alphaComponent ?? 0) > 0.95 && (body?.brightnessComponent ?? 1) < 0.35, "tile body is dark and opaque")
        let glyphPx = big.colorAt(x: 512, y: 512)
        check((glyphPx?.brightnessComponent ?? 0) > 0.8, "the Kirby emblem is white")
    }
}
