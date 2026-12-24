import AppKit
import Foundation

extension SelfTest {
    static let clipboardTests: [(String, () -> Void)] = [
        ("testClipboardClassificationAndFinderFilePriority", testClipboardClassificationAndFinderFilePriority),
        ("testClipboardPrivacyIgnoreMarkers", testClipboardPrivacyIgnoreMarkers),
        ("testClipboardDedupePinSearchRetentionAndUndo", testClipboardDedupePinSearchRetentionAndUndo),
        ("testClipboardPersistenceAndPasteboardRoundTrip", testClipboardPersistenceAndPasteboardRoundTrip),
    ]

    private static func makeTempPNG(width: Int = 8, height: Int = 6) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private static func testClipboardClassificationAndFinderFilePriority() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-clip-file-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: tmpFile.path, contents: Data("hello".utf8))
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        // 1. Finder-style copy of non-image file: file URL + TIFF icon must classify as .files, NOT .image.
        pb.clearContents()
        let imgData = makeTempPNG()
        let tiffData = NSImage(data: imgData)!.tiffRepresentation!
        let finderItem = NSPasteboardItem()
        finderItem.setString(tmpFile.absoluteString, forType: .fileURL)
        finderItem.setData(tiffData, forType: .tiff)
        pb.writeObjects([finderItem])
        let fileCap = ClipboardCapture.capture(from: pb, sourceApp: ("Finder", "com.apple.finder"))
        check(fileCap?.item.kind == .files, "non-image file URL + TIFF icon classifies as .files")
        check(fileCap?.item.filePaths == [tmpFile.standardizedFileURL.path], "file path preserved")

        // 1b. Apple Photos-style copy: public.jpeg + Photos library file-url + asset ref -> MUST be .image!
        let jpegData = NSBitmapImageRep(data: imgData)!.representation(using: .jpeg, properties: [:])!
        let fakePhotosURL = URL(fileURLWithPath: "/Users/test/Pictures/CURRENT.photoslibrary/resources/derivatives/2/sample.jpeg")
        pb.clearContents()
        let photosItem = NSPasteboardItem()
        photosItem.setData(jpegData, forType: NSPasteboard.PasteboardType("public.jpeg"))
        photosItem.setString(fakePhotosURL.absoluteString, forType: .fileURL)
        photosItem.setData(Data([0x01, 0x02]), forType: NSPasteboard.PasteboardType("com.apple.photos.object-reference.asset"))
        pb.writeObjects([photosItem])
        let photosCap = ClipboardCapture.capture(from: pb, sourceApp: ("Photos", "com.apple.Photos"))
        check(photosCap?.item.kind == .image, "Apple Photos copy classifies as .image, got \(String(describing: photosCap?.item.kind))")
        check(photosCap?.blobPayloads.count == 1, "Apple Photos image stores PNG blob")

        // 1c. Single real image file copied in Finder -> decodes as .image with PNG blob.
        let tmpImg = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-img-\(UUID().uuidString).png")
        try? imgData.write(to: tmpImg)
        defer { try? FileManager.default.removeItem(at: tmpImg) }
        pb.clearContents()
        let finderImgItem = NSPasteboardItem()
        finderImgItem.setString(tmpImg.absoluteString, forType: .fileURL)
        finderImgItem.setData(tiffData, forType: .tiff)
        pb.writeObjects([finderImgItem])
        let finderImgCap = ClipboardCapture.capture(from: pb, sourceApp: ("Finder", "com.apple.finder"))
        check(finderImgCap?.item.kind == .image, "single Finder PNG file classifies as .image")
        check(finderImgCap?.item.previewText == tmpImg.lastPathComponent, "Finder image keeps filename preview")

        // 2. Pure PNG image without file URL -> .image with dimensions & PNG blob.
        pb.clearContents()
        pb.setData(imgData, forType: .png)
        let imgCap = ClipboardCapture.capture(from: pb, sourceApp: ("Preview", "com.apple.Preview"))
        check(imgCap?.item.kind == .image, "PNG classifies as .image")
        check(imgCap?.item.imageWidth == 8 && imgCap?.item.imageHeight == 6, "image pixel dimensions captured")
        check(imgCap?.blobPayloads.count == 1, "image PNG blob saved")

        // 3. Link -> .link with host extracted.
        pb.clearContents()
        pb.setString("https://github.com/pqrs-org/Karabiner-Elements", forType: .string)
        let linkCap = ClipboardCapture.capture(from: pb, sourceApp: ("Dia", "company.thebrowser.dia"))
        check(linkCap?.item.kind == .link, "https URL classifies as .link")
        check(linkCap?.item.urlHost == "github.com", "link host extracted: \(linkCap?.item.urlHost ?? "nil")")

        // 4. Hex color string -> .color normalized uppercase.
        pb.clearContents()
        pb.setString("#3b82f6", forType: .string)
        let colCap = ClipboardCapture.capture(from: pb, sourceApp: nil)
        check(colCap?.item.kind == .color && colCap?.item.colorHex == "#3B82F6", "hex color detected & uppercased")

        // 5. Short hex #abc -> #AABBCC.
        check(ClipboardClassifier.detectHexColor(in: "#abc") == "#AABBCC", "3-digit hex expanded")

        // 6. RTF + plain text -> .richText.
        pb.clearContents()
        let attr = NSAttributedString(string: "Hello rich world", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        let rtf = try! attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let richItem = NSPasteboardItem()
        richItem.setString("Hello rich world", forType: .string)
        richItem.setData(rtf, forType: .rtf)
        pb.writeObjects([richItem])
        let richCap = ClipboardCapture.capture(from: pb, sourceApp: ("Notes", "com.apple.Notes"))
        check(richCap?.item.kind == .richText && richCap?.item.hasRichFormatting == true, "RTF + string classifies as .richText")

        // 7. Plain text -> .text.
        pb.clearContents()
        pb.setString("just plain text here", forType: .string)
        let txtCap = ClipboardCapture.capture(from: pb, sourceApp: nil)
        check(txtCap?.item.kind == .text && txtCap?.item.fullText == "just plain text here", "plain text captured inline")

        // 8. Custom UTI -> .other preserving raw bytes.
        let customType = NSPasteboard.PasteboardType("com.kirby.test.custom")
        let customBytes = Data([0x01, 0x02, 0x03, 0xFE, 0xFF])
        pb.clearContents()
        pb.setData(customBytes, forType: customType)
        let otherCap = ClipboardCapture.capture(from: pb, sourceApp: nil)
        check(otherCap?.item.kind == .other, "custom UTI classifies as .other")
        check(otherCap?.blobPayloads.first?.data == customBytes, "custom UTI raw bytes preserved")
    }

    private static func testClipboardPrivacyIgnoreMarkers() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        let markers = [
            "org.nspasteboard.ConcealedType",
            "org.nspasteboard.TransientType",
            "org.nspasteboard.AutoGeneratedType",
            "local.kirby.internal",
        ]
        for marker in markers {
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString("super-secret-password", forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
            pb.writeObjects([item])
            check(ClipboardCapture.capture(from: pb) == nil, "marker \(marker) must be ignored")
        }
    }

    private static func testClipboardDedupePinSearchRetentionAndUndo() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-clip-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let savedPersist = ClipboardStore.persistEnabled
        ClipboardStore.persistEnabled = true
        defer { ClipboardStore.persistEnabled = savedPersist }

        let store = ClipboardStore(baseDir: tmpDir)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        pb.clearContents()
        pb.setString("alpha note", forType: .string)
        let c1 = ClipboardCapture.capture(from: pb, sourceApp: ("Notes", nil), now: t0)!
        store.ingest(c1)

        pb.clearContents()
        pb.setString("https://example.com/docs", forType: .string)
        let c2 = ClipboardCapture.capture(from: pb, sourceApp: ("Dia", nil), now: t0.addingTimeInterval(10))!
        store.ingest(c2)

        // Duplicate alpha note bumps to top instead of creating 3rd row.
        pb.clearContents()
        pb.setString("alpha note", forType: .string)
        let c1Dup = ClipboardCapture.capture(from: pb, sourceApp: ("Notes", nil), now: t0.addingTimeInterval(20))!
        store.ingest(c1Dup)
        check(store.items.count == 2, "duplicate copy should not create duplicate entry, got \(store.items.count)")
        check(store.items[0].previewText == "alpha note", "duplicate bumped to top")

        // Pin old item and prune with 1-hour retention.
        let alphaID = store.items[0].id
        store.togglePin(alphaID)
        store.settings.retention = .hour1
        store.prune(now: t0.addingTimeInterval(7_200))
        check(store.items.count == 1 && store.items[0].id == alphaID, "pinned item survives retention pruning")

        // Delete + undo restores it.
        store.delete(alphaID)
        check(store.items.isEmpty && store.canUndo, "delete removes entry and enables undo")
        store.undo()
        check(store.items.count == 1 && store.items[0].id == alphaID, "undo restores deleted entry")

        // Search & filter.
        pb.clearContents()
        pb.setString("https://apple.com", forType: .string)
        store.ingest(ClipboardCapture.capture(from: pb, sourceApp: ("Safari", nil), now: t0.addingTimeInterval(7_201))!)
        store.filter = .links
        check(store.filteredItems().count == 1 && store.filteredItems()[0].urlHost == "apple.com", "links filter works")
        store.filter = .pinned
        check(store.filteredItems().count == 1 && store.filteredItems()[0].id == alphaID, "pinned filter works")
        store.filter = .all
        store.searchQuery = "APPLE"
        check(store.filteredItems().count == 1, "case-insensitive search works")
    }

    private static func testClipboardPersistenceAndPasteboardRoundTrip() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("kirby-clip-rt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let savedPersist = ClipboardStore.persistEnabled
        ClipboardStore.persistEnabled = true
        defer { ClipboardStore.persistEnabled = savedPersist }

        let srcPB = NSPasteboard.withUniqueName()
        let dstPB = NSPasteboard.withUniqueName()
        defer {
            srcPB.releaseGlobally()
            dstPB.releaseGlobally()
        }

        let store = ClipboardStore(baseDir: tmpDir, pasteboard: srcPB)

        // Capture & persist an image + link + custom UTI + text.
        let png = makeTempPNG(width: 10, height: 10)
        srcPB.clearContents()
        srcPB.setData(png, forType: .png)
        store.ingest(ClipboardCapture.capture(from: srcPB, sourceApp: ("Preview", nil))!)

        let customType = NSPasteboard.PasteboardType("com.kirby.test.blob")
        let customData = Data("binary-payload-123".utf8)
        srcPB.clearContents()
        srcPB.setData(customData, forType: customType)
        store.ingest(ClipboardCapture.capture(from: srcPB, sourceApp: ("CustomApp", nil))!)

        srcPB.clearContents()
        srcPB.setString("https://swift.org", forType: .string)
        store.ingest(ClipboardCapture.capture(from: srcPB, sourceApp: ("Dia", nil))!)

        store.saveMetadataSync()

        // Verify metadata file is private (0o600).
        let attrs = try? FileManager.default.attributesOfItem(atPath: store.metadataURL.path)
        let posix = (attrs?[.posixPermissions] as? NSNumber)?.intValue
        check(posix == 0o600, "clipboard.json must be mode 0o600, got \(String(describing: posix))")

        // Reload in a brand-new store instance.
        let reloaded = ClipboardStore(baseDir: tmpDir, pasteboard: dstPB)
        reloaded.load()
        check(reloaded.items.count == 3, "reloaded store preserves all 3 items")

        // Restore image -> verify PNG & TIFF exist on dstPB (and drag writers include fileURL).
        if let imgItem = reloaded.items.first(where: { $0.kind == .image }) {
            check(reloaded.copyItem(imgItem, autoPaste: false, to: dstPB), "restore image succeeded")
            check(dstPB.data(forType: .png) == png, "restored PNG matches original bytes")
            check(dstPB.data(forType: .tiff) != nil, "restored TIFF present for universal pasting")
            let writers = ClipboardDragBuilder.pasteboardWriters(for: imgItem, blobsDir: reloaded.blobsDir)
            check(writers.count == 1, "image drag builder emits 1 writer")
            if let dragItem = writers.first as? NSPasteboardItem {
                check(dragItem.data(forType: .png) == png && dragItem.string(forType: .fileURL) != nil,
                      "image drag writer carries PNG + fileURL")
            }
        } else {
            check(false, "missing image item after reload")
        }

        // Restore custom UTI -> verify exact bytes.
        if let otherItem = reloaded.items.first(where: { $0.kind == .other }) {
            check(reloaded.copyItem(otherItem, autoPaste: false, to: dstPB), "restore custom UTI succeeded")
            check(dstPB.data(forType: customType) == customData, "restored custom UTI bytes match")
        } else {
            check(false, "missing other item after reload")
        }

        // Restore link -> verify .URL & .string + drag writer.
        if let linkItem = reloaded.items.first(where: { $0.kind == .link }) {
            check(reloaded.copyItem(linkItem, autoPaste: false, to: dstPB), "restore link succeeded")
            check(dstPB.string(forType: .string) == "https://swift.org" && dstPB.string(forType: .URL) == "https://swift.org",
                  "restored link preserves both string and URL types")
            let linkWriters = ClipboardDragBuilder.pasteboardWriters(for: linkItem, blobsDir: reloaded.blobsDir)
            check(linkWriters.count == 1, "link drag builder emits 1 writer")
        } else {
            check(false, "missing link item after reload")
        }
    }
}
