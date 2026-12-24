import AppKit
import SwiftUI

// MARK: - Simplified Menu-Style Clipboard View (Drag & Drop, Zero Clutter)

struct ClipboardView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var shelf: ShelfModel
    @Binding var editing: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let visible = store.filteredItems()
        VStack(alignment: .leading, spacing: 6) {
            header(count: visible.count)
            Divider().opacity(0.45)
            content(visible)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            editing = false
            store.searchQuery = ""
            store.filter = .all
        }
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(spacing: 6) {
            sectionTitle("Clipboard")
            if count > 0 {
                Chip(text: "\(count)")
            }
            if !store.settings.enabled {
                Chip(text: "Paused", fg: PanelMetricColor.orange(for: colorScheme))
            }
            Spacer()
            if store.canUndo {
                IconActionButton(
                    symbol: "arrow.uturn.backward",
                    help: "Undo delete (⌘Z)",
                    active: true,
                    size: 22
                ) {
                    store.undo()
                }
            }
            IconActionButton(
                symbol: store.settings.enabled ? "pause.circle" : "play.circle",
                help: store.settings.enabled ? "Pause capture" : "Resume capture",
                active: !store.settings.enabled,
                tint: store.settings.enabled ? nil : PanelMetricColor.orange(for: colorScheme),
                size: 22,
                iconSize: 11.5
            ) {
                store.updateSettings { $0.enabled.toggle() }
            }
            ClipboardOptionsButton(store: store)
            if store.items.contains(where: { !$0.isPinned }) {
                IconActionButton(
                    symbol: "trash",
                    help: "Clear unpinned",
                    size: 22,
                    iconSize: 10.5
                ) {
                    store.clearUnpinned()
                }
            }
        }
        .frame(height: Metrics.headerH)
    }

    // MARK: Menu-Style List

    @ViewBuilder
    private func content(_ visible: [ClipboardItem]) -> some View {
        if visible.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: store.settings.enabled ? "doc.on.clipboard" : "pause.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(store.settings.enabled ? "Nothing copied yet · ⌥⇧V" : "Clipboard capture paused")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visible) { item in
                        ClipboardMenuRow(
                            item: item,
                            blobsDir: store.blobsDir,
                            thumbnail: store.thumbnail(for: item),
                            isSelected: store.selectedID == item.id,
                            justCopied: store.copiedToastID == item.id,
                            onSelectAndCopy: {
                                store.selectedID = item.id
                                _ = store.copyItem(item, autoPaste: true)
                            },
                            onCopyPlain: {
                                _ = store.copyItem(item, plainTextOnly: true, autoPaste: true)
                            },
                            onTogglePin: { store.togglePin(item.id) },
                            onQuickLook: { store.quickLook(item) },
                            onOpenLink: { store.openLink(item) },
                            onSendToShelf: { store.sendToShelf(item, shelf: shelf) },
                            onDelete: { store.delete(item.id) }
                        )
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

// MARK: - Single Clean Menu Row

private struct ClipboardMenuRow: View {
    let item: ClipboardItem
    let blobsDir: URL
    let thumbnail: NSImage?
    let isSelected: Bool
    let justCopied: Bool
    let onSelectAndCopy: () -> Void
    let onCopyPlain: () -> Void
    let onTogglePin: () -> Void
    let onQuickLook: () -> Void
    let onOpenLink: () -> Void
    let onSendToShelf: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hover = false

    private var highlighted: Bool { hover }
    private var rowHeight: CGFloat { item.kind == .image ? 40 : 32 }

    var body: some View {
        HStack(spacing: 0) {
            // Main clickable & draggable body
            HStack(spacing: 9) {
                leadingVisual
                Text(item.previewText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(highlighted ? Color.white : Ink.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if item.isPinned && !highlighted {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                if justCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(highlighted ? Color.white : PanelMetricColor.green(for: colorScheme))
                } else {
                    Text(ClipboardClassifier.relativeAgeString(from: item.copiedAt))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(highlighted ? Color.white.opacity(0.82) : Ink.tertiary)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, hover ? 4 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                ClipboardRowInteraction(
                    item: item,
                    blobsDir: blobsDir,
                    previewImage: thumbnail,
                    onHover: { hover = $0 },
                    onClick: onSelectAndCopy,
                    onCopyPlain: onCopyPlain,
                    onOpenLink: onOpenLink,
                    onQuickLook: onQuickLook,
                    onSendToShelf: onSendToShelf,
                    onTogglePin: onTogglePin,
                    onDelete: onDelete
                )
            }

            if hover {
                HStack(spacing: 2) {
                    buttonGlyph(item.isPinned ? "pin.fill" : "pin", help: item.isPinned ? "Unpin" : "Pin", action: onTogglePin)
                    buttonGlyph("trash", help: "Delete", action: onDelete)
                }
                .padding(.trailing, 6)
            }
        }
        .frame(height: rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(highlighted
                    ? Color.accentColor
                    : (isSelected ? Color.primary.opacity(0.08) : Color.clear))
        )
        .onHover { on in
            if !on { hover = false }
        }
    }

    private func buttonGlyph(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch item.kind {
        case .image:
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(highlighted ? Color.white.opacity(0.35) : PanelSurface.border(for: colorScheme), lineWidth: 0.6)
                    )
            } else {
                symbolIcon(item.kind.symbol)
            }
        case .files:
            if let first = item.filePaths.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
            } else {
                symbolIcon(item.kind.symbol)
            }
        case .color:
            let col = colorFromHex(item.colorHex ?? "") ?? .accentColor
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(col)
                .frame(width: 16, height: 16)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(highlighted ? Color.white.opacity(0.6) : Color.primary.opacity(0.22), lineWidth: 0.7)
                )
        default:
            symbolIcon(item.kind.symbol)
        }
    }

    private func symbolIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(highlighted ? Color.white.opacity(0.95) : Color.secondary)
            .frame(width: 20)
    }

    private func colorFromHex(_ hex: String) -> Color? {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var val: UInt64 = 0
        guard Scanner(string: clean).scanHexInt64(&val) else { return nil }
        switch clean.count {
        case 6:
            return Color(
                red: Double((val >> 16) & 0xFF) / 255,
                green: Double((val >> 8) & 0xFF) / 255,
                blue: Double(val & 0xFF) / 255
            )
        case 8:
            return Color(
                red: Double((val >> 24) & 0xFF) / 255,
                green: Double((val >> 16) & 0xFF) / 255,
                blue: Double((val >> 8) & 0xFF) / 255,
                opacity: Double(val & 0xFF) / 255
            )
        default:
            return nil
        }
    }
}

// MARK: - Native Retention / Options Menu Button

private final class ClipAnchorBox {
    weak var view: NSView?
}

private struct ClipAnchorReader: NSViewRepresentable {
    let box: ClipAnchorBox
    func makeNSView(context: Context) -> NSView { let v = NSView(); box.view = v; return v }
    func updateNSView(_ nsView: NSView, context: Context) { box.view = nsView }
}

private final class ClipMenuTarget: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke() { handler() }
}

private struct ClipboardOptionsButton: View {
    @ObservedObject var store: ClipboardStore
    @State private var anchor = ClipAnchorBox()

    var body: some View {
        IconActionButton(symbol: "slider.horizontal.3", help: "Clipboard retention & options", size: 22, iconSize: 10.5) {
            guard let view = anchor.view else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            var targets: [ClipMenuTarget] = []

            let header = NSMenuItem(title: "Keep History For", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for r in ClipboardRetention.allCases {
                let t = ClipMenuTarget { store.updateSettings { $0.retention = r } }
                targets.append(t)
                let item = NSMenuItem(title: r.title, action: #selector(ClipMenuTarget.invoke), keyEquivalent: "")
                item.target = t
                item.state = store.settings.retention == r ? .on : .off
                menu.addItem(item)
            }

            menu.addItem(.separator())

            let autoPasteTarget = ClipMenuTarget { store.updateSettings { $0.autoPasteOnSelect.toggle() } }
            targets.append(autoPasteTarget)
            let autoPasteItem = NSMenuItem(title: "Auto-paste on click", action: #selector(ClipMenuTarget.invoke), keyEquivalent: "")
            autoPasteItem.target = autoPasteTarget
            autoPasteItem.state = store.settings.autoPasteOnSelect ? .on : .off
            menu.addItem(autoPasteItem)

            let hkTarget = ClipMenuTarget { store.updateSettings { $0.globalHotkeyEnabled.toggle() } }
            targets.append(hkTarget)
            let hkItem = NSMenuItem(title: "Global shortcut (⌥⇧V)", action: #selector(ClipMenuTarget.invoke), keyEquivalent: "")
            hkItem.target = hkTarget
            hkItem.state = store.settings.globalHotkeyEnabled ? .on : .off
            menu.addItem(hkItem)

            withExtendedLifetime(targets) {
                let origin = NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4)
                menu.popUp(positioning: nil, at: origin, in: view)
            }
        }
        .background(ClipAnchorReader(box: anchor).allowsHitTesting(false))
    }
}
