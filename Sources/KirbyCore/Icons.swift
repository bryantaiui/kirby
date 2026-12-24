import AppKit
import SwiftUI

// MARK: - Kirby brand artwork (shared by the menu bar icon, panel header, and app icon)

enum KirbyArtwork {
    /// Tightly trimmed 160x143 white silhouette fallback (alpha-masked) so tests and headless runs match Kirby.app.
    private static let fallbackBase64: String = [
        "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"
    ].joined()

    /// Loads `Resources/KirbyMark.png` when bundled, falling back to the embedded trimmed silhouette.
    static let rawImage: NSImage = {
        if let url = Bundle.main.url(forResource: "KirbyMark", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let data = Data(base64Encoded: fallbackBase64),
           let img = NSImage(data: data) {
            return img
        }
        return NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Kirby") ?? NSImage(size: NSSize(width: 18, height: 18))
    }()

    /// Cached tightly-trimmed alpha-only bitmap image so Kirby fills icon boxes optically without dead margin.
    static let trimmedImage: NSImage = {
        if let trimmed = trimTransparentEdges(rawImage) {
            trimmed.isTemplate = true
            return trimmed
        }
        let copy = (rawImage.copy() as? NSImage) ?? rawImage
        copy.isTemplate = true
        return copy
    }()

    static func drawTinted(in rect: NSRect, color: NSColor) {
        let imgSize = trimmedImage.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let scale = min(rect.width / imgSize.width, rect.height / imgSize.height)
        let w = imgSize.width * scale
        let h = imgSize.height * scale
        let drawRect = NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)

        let tinted = NSImage(size: drawRect.size, flipped: false, drawingHandler: { bounds in
            trimmedImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
            color.setFill()
            bounds.fill(using: .sourceAtop)
            return true
        })
        tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
    }

    private static func trimTransparentEdges(_ image: NSImage) -> NSImage? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                if let a = rep.colorAt(x: x, y: y)?.alphaComponent, a > 0.05 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY, let cg = rep.cgImage else { return nil }
        let cropRect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = cg.cropping(to: cropRect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
    }
}

/// SwiftUI template mark (matches Vorssaint's `BrandMark`).
struct KirbyBrandMark: View {
    var width: CGFloat
    var tint: Color = .primary

    var body: some View {
        Image(nsImage: KirbyArtwork.trimmedImage)
            .renderingMode(.template)
            .interpolation(.high)
            .antialiased(true)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .foregroundStyle(tint)
            .frame(width: width)
    }
}

// MARK: - Menu bar icon

enum MenuBarIconState: Equatable {
    case resting(hasItems: Bool)
    case downloading
    case dropHover
    case flash
    case micMuted
}

enum MenuBarIcon {
    static let size = NSSize(width: 18, height: 18)
    /// macOS menu bar glyphs sit in roughly a 15–16 pt box inside the 18 pt slot.
    static let glyphBox: CGFloat = 15.5

    /// What the icon should show right now. Transient feedback (hover/flash) wins, then the mic-mute safety indicator,
    /// then a download in progress, then the resting Kirby glyph (with a dot when the Shelf has items).
    static func state(dropHover: Bool, flash: Bool, downloading: Bool, micMuted: Bool, hasItems: Bool) -> MenuBarIconState {
        if dropHover { return .dropHover }
        if flash { return .flash }
        if micMuted { return .micMuted }
        if downloading { return .downloading }
        return .resting(hasItems: hasItems)
    }

    static func symbolName(for s: MenuBarIconState) -> String? {
        switch s {
        case .resting: nil
        case .downloading: "arrow.down.circle"
        case .dropHover: "tray.and.arrow.down.fill"
        case .flash: "checkmark.circle.fill"
        case .micMuted: "mic.slash.fill"
        }
    }

    static var glyphOrigin: NSPoint { NSPoint(x: (size.width - glyphBox) / 2, y: (size.height - glyphBox) / 2) }

    /// A crisp 18×18 pt template image (alpha only: macOS tints it for light/dark menu bars and the pressed state).
    static func image(for state: MenuBarIconState) -> NSImage {
        let img: NSImage
        if let name = symbolName(for: state),
           let sym = NSImage(systemSymbolName: name, accessibilityDescription: "Kirby")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)) {
            img = sym
        } else {
            let hasItems: Bool = { if case .resting(let h) = state { return h }; return false }()
            img = NSImage(size: size, flipped: false) { _ in
                let box = NSRect(origin: glyphOrigin, size: NSSize(width: glyphBox, height: glyphBox))
                KirbyArtwork.drawTinted(in: box, color: .black)
                if hasItems {
                    // A small corner dot, with a clear gap cut around it so it reads cleanly against Kirby.
                    let c = NSPoint(x: 14.8, y: 14.6)
                    NSGraphicsContext.current?.compositingOperation = .destinationOut
                    NSBezierPath(ovalIn: NSRect(x: c.x - 3.3, y: c.y - 3.3, width: 6.6, height: 6.6)).fill()
                    NSGraphicsContext.current?.compositingOperation = .sourceOver
                    NSBezierPath(ovalIn: NSRect(x: c.x - 2.1, y: c.y - 2.1, width: 4.2, height: 4.2)).fill()
                }
                return true
            }
        }
        img.isTemplate = true
        img.accessibilityDescription = "Kirby"
        return img
    }

    /// Rasterize at `scale`× for tests and previews (alpha channel is the shape).
    static func bitmap(_ image: NSImage, scale: Int) -> NSBitmapImageRep? {
        let w = Int(size.width) * scale, h = Int(size.height) * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

// MARK: - App icon (obsidian squircle with the white Kirby mark)

enum AppIconArt {
    /// The macOS icon grid: the squircle fills 824 of 1024 units, leaving room for the shadow.
    static let canvas: CGFloat = 1024
    static let body: CGFloat = 824

    static func draw(pixels: Int) {
        let s = CGFloat(pixels) / canvas
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.scaleBy(x: s, y: s)
        let inset = (canvas - body) / 2
        let rect = NSRect(x: inset, y: inset, width: body, height: body)
        let squircle = NSBezierPath(roundedRect: rect, xRadius: body * 0.2237, yRadius: body * 0.2237)

        // Soft drop shadow under the tile.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        NSColor(calibratedWhite: 0.06, alpha: 1).setFill()
        squircle.fill()
        ctx.restoreGState()

        // Obsidian body matching Vorssaint's Theme.spaceGradient.
        NSGraphicsContext.saveGraphicsState()
        squircle.addClip()
        NSGradient(colors: [NSColor(calibratedWhite: 0.12, alpha: 1),
                            NSColor(calibratedWhite: 0.04, alpha: 1),
                            NSColor(calibratedWhite: 0.01, alpha: 1)])!
            .draw(in: rect, angle: -90)
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.06), NSColor.white.withAlphaComponent(0)])!
            .draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        // Subtle rim hairline.
        NSColor.white.withAlphaComponent(0.10).setStroke()
        squircle.lineWidth = 2
        squircle.stroke()

        // White Kirby mark, optically centered.
        let box = body * 0.68
        let drawRect = NSRect(x: rect.midX - box / 2, y: rect.midY - box / 2, width: box, height: box)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: NSColor.black.withAlphaComponent(0.50).cgColor)
        KirbyArtwork.drawTinted(in: drawRect, color: .white)
        ctx.restoreGState()
        ctx.restoreGState()
    }

    static func png(pixels: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        draw(pixels: pixels)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Writes a complete `.iconset` folder (feed it to `iconutil -c icns`).
    @discardableResult
    static func writeIconset(to dir: URL) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let entries: [(String, Int)] = [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
                                        ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
                                        ("icon_512x512", 512), ("icon_512x512@2x", 1024)]
        for (name, px) in entries {
            guard let d = png(pixels: px), (try? d.write(to: dir.appendingPathComponent(name + ".png"))) != nil else { return false }
        }
        return true
    }
}
