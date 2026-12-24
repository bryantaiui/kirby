import AppKit
import SwiftUI

/// The popover's content styled after Vorssaint's MenuPanelView:
/// single-row icon-only pill dock + compact Pin/Settings pill + active page.
struct RootView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                tabBar
                utilityPill
            }
            .padding(.horizontal, Metrics.pad)
            .padding(.top, 10)
            .frame(height: Metrics.tabBarH, alignment: .top)

            Group {
                switch state.selectedTab {
                case .shelf:
                    ShelfView(s: state.shelf, pdf: state.pdf)
                case .grades:
                    GradesView(store: state.grades, compact: true)
                case .sound:
                    SoundView(store: state.sound)
                case .monitor:
                    MonitorView(store: state.monitor)
                case .math:
                    MathView(store: state.math, editing: $state.editing, compact: true)
                case .ports:
                    PortsView(store: state.ports)
                case .display:
                    DisplayView(store: state.display)
                case .pdf:
                    PDFTabView(store: state.pdf)
                case .keyboard:
                    KeyboardView(store: state.keyboard)
                case .dictation:
                    DictationView(store: state.dictation)
                case .clipboard:
                    ClipboardView(store: state.clipboard, shelf: state.shelf, editing: $state.editing)
                }
            }
            .padding(.horizontal, Metrics.pad)
            .padding(.bottom, Metrics.pad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let drag = state.panelDrag {
                PanelDropDock(drag: drag)
                    .padding(.horizontal, Metrics.pad)
                    .padding(.bottom, Metrics.pad)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.14), value: state.panelDrag)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.primary) { tab in
                let badged = (tab == .shelf && !state.shelf.shelf.isEmpty)
                let drag = state.panelDrag
                let dropAvailable = drag != nil && tab == .shelf
                let dropActive = tab == .shelf && drag?.target == .shelf
                TabIconButton(tab: tab, selected: state.selectedTab == tab, badge: badged,
                              dropAvailable: dropAvailable, dropActive: dropActive) {
                    state.selectedTab = tab
                }
            }
            MoreTabButton(state: state)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .frame(height: 35)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(PanelSurface.cardFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
        )
    }

    private var utilityPill: some View {
        let pinned = state.panelPinned
        let activeFill = Color.accentColor.opacity(colorScheme == .light ? 0.13 : 0.22)
        return HStack(spacing: 2) {
            Button {
                state.panelPinned.toggle()
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(pinned ? Color.accentColor : Color.secondary.opacity(0.88))
                    .frame(width: 29, height: 29)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(pinned ? activeFill : .clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(pinned ? "Unpin panel" : "Pin panel on every Desktop")
            .accessibilityLabel(pinned ? "Unpin panel" : "Pin panel on every Desktop")
            .accessibilityAddTraits(pinned ? .isSelected : [])

            SettingsMenuButton(state: state)
        }
        .padding(3)
        .frame(height: 35)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(PanelSurface.cardFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
        )
    }
}

private final class AnchorBox {
    weak var view: NSView?
}

private struct AnchorViewReader: NSViewRepresentable {
    let box: AnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

private final class MenuActionTarget: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke() { handler() }
}

private func presentNativeMenu(_ items: [NSMenuItem], targets: [MenuActionTarget], from view: NSView) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for item in items { menu.addItem(item) }
    withExtendedLifetime(targets) {
        let origin = NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4)
        menu.popUp(positioning: nil, at: origin, in: view)
    }
}

private struct PanelDropDock: View {
    let drag: PanelDragState

    var body: some View {
        HStack(spacing: 8) {
            dockButton(
                title: "Add to Shelf",
                subtitle: drag.fileCount == 1 ? "Park 1 file" : "Park \(drag.fileCount) files",
                symbol: "tray.and.arrow.down.fill",
                active: drag.target == .shelf,
                enabled: true
            )
            dockButton(
                title: "Add to PDF",
                subtitle: drag.pdfCompatible ? "Merge, compress, OCR…" : "PDF, image, HTML, Office",
                symbol: "doc.richtext.fill",
                active: drag.target == .pdf,
                enabled: drag.pdfCompatible
            )
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.hairline, lineWidth: 0.6))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 3)
    }

    private func dockButton(title: String, subtitle: String, symbol: String,
                            active: Bool, enabled: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Color.white : (enabled ? Color.accentColor : Ink.tertiary))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(rounded(12))
                    .foregroundStyle(active ? Color.white : (enabled ? Ink.primary : Ink.secondary))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(active ? Color.white.opacity(0.88) : Ink.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? (enabled ? Color.accentColor : Ink.red.opacity(0.85)) : Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(active ? Color.white.opacity(0.35) : Ink.hairline, lineWidth: active ? 1 : 0.5)
        )
        .opacity(enabled ? 1 : 0.72)
    }
}

private struct TabIconButton: View {
    let tab: AppTab
    let selected: Bool
    var badge = false
    var dropAvailable = false
    var dropActive = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let activeFill = Color.accentColor.opacity(colorScheme == .light ? 0.13 : 0.22)
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 14, weight: .semibold))
                if badge {
                    Circle().fill(Color.accentColor).frame(width: 5.5, height: 5.5).offset(x: 6, y: -3)
                }
            }
            .foregroundStyle(dropActive || selected ? Color.accentColor : Color.secondary.opacity(0.88))
            .frame(maxWidth: .infinity)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(dropActive ? Color.accentColor.opacity(0.24) : (selected ? activeFill : .clear))
            )
            .overlay {
                if dropActive {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                } else if dropAvailable {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MoreTabButton: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var anchor = AnchorBox()

    var body: some View {
        let overflowActive = !state.selectedTab.isPrimary
        let showBadge = overflowActive || state.sound.devices.micMuted || state.dictation.isRecording
        let drag = state.panelDrag
        let pdfDrop = drag != nil && drag?.target == .pdf
        let activeFill = Color.accentColor.opacity(colorScheme == .light ? 0.13 : 0.22)

        Button {
            guard let view = anchor.view else { return }
            var items: [NSMenuItem] = []
            var targets: [MenuActionTarget] = []
            for tab in AppTab.overflow {
                let target = MenuActionTarget { state.selectedTab = tab }
                targets.append(target)
                let item = NSMenuItem(title: tab.title, action: #selector(MenuActionTarget.invoke), keyEquivalent: "")
                item.target = target
                item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
                item.state = state.selectedTab == tab ? .on : .off
                items.append(item)
            }
            presentNativeMenu(items, targets: targets, from: view)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: overflowActive ? state.selectedTab.symbol : "square.grid.2x2")
                    .font(.system(size: 14, weight: .semibold))
                if showBadge {
                    let dotColor: Color = state.dictation.isRecording
                        ? Ink.red
                        : ((state.sound.devices.micMuted && !overflowActive) ? Ink.red : Color.accentColor)
                    Circle().fill(dotColor)
                        .frame(width: 5.5, height: 5.5).offset(x: 6, y: -3)
                }
            }
            .foregroundStyle(pdfDrop || overflowActive ? Color.accentColor : Color.secondary.opacity(0.88))
            .frame(maxWidth: .infinity)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(pdfDrop ? Color.accentColor.opacity(0.24) : (overflowActive ? activeFill : .clear))
            )
            .overlay {
                if pdfDrop {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(AnchorViewReader(box: anchor).allowsHitTesting(false))
        .help("Math, Sound, Ports, Display, PDF Tools")
        .accessibilityLabel(overflowActive ? state.selectedTab.title : "More tools")
        .accessibilityAddTraits(overflowActive ? .isSelected : [])
    }
}

private struct SettingsMenuButton: View {
    @ObservedObject var state: AppState
    @State private var anchor = AnchorBox()

    var body: some View {
        Button {
            guard let view = anchor.view else { return }
            var items: [NSMenuItem] = []
            var targets: [MenuActionTarget] = []

            func addToggle(_ title: String, isOn: Bool, enabled: Bool = true, _ action: @escaping () -> Void) {
                let target = MenuActionTarget(action)
                targets.append(target)
                let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.invoke), keyEquivalent: "")
                item.target = target
                item.state = isOn ? .on : .off
                item.isEnabled = enabled
                items.append(item)
            }

            addToggle("Screenshots go to Shelf", isOn: state.captureShots) {
                state.captureShots.toggle()
            }
            addToggle("Downloads go to Shelf", isOn: state.captureDownloads) {
                state.captureDownloads.toggle()
            }
            addToggle("Peek at Shelf on new screenshot", isOn: state.peekShots, enabled: state.captureShots) {
                state.peekShots.toggle()
            }
            addToggle("Remove after dragging out", isOn: state.autoRemoveOnDrag) {
                state.autoRemoveOnDrag.toggle()
            }
            items.append(.separator())
            addToggle("Pin panel (stays open on every Desktop)", isOn: state.panelPinned) {
                state.panelPinned.toggle()
            }
            items.append(.separator())
            addToggle("Launch at login", isOn: state.launchAtLogin) {
                state.setLaunchAtLogin(!state.launchAtLogin)
            }
            if let m = state.statusMessage {
                let note = NSMenuItem(title: m, action: nil, keyEquivalent: "")
                note.isEnabled = false
                items.append(note)
            }

            presentNativeMenu(items, targets: targets, from: view)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.88))
                .frame(width: 29, height: 29)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(AnchorViewReader(box: anchor).allowsHitTesting(false))
        .help("Settings")
        .accessibilityLabel("Settings")
    }
}
