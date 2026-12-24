import SwiftUI

struct KeyboardView: View {
    @ObservedObject var store: KeyboardStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if store.karabinerActive {
                        karabinerWarning
                    }

                    modifierSyncCard

                    if let msg = store.statusMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(PanelMetricColor.green(for: colorScheme))
                            Text(msg)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .panelCard(padded: false)
                    }

                    if store.externalDevices.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.externalDevices) { dev in
                            DeviceRemapCard(store: store, device: dev)
                        }
                    }

                    let saved = store.savedOnlyProfiles()
                    if !saved.isEmpty {
                        sectionTitle("Saved (Offline)")
                            .padding(.top, 2)
                        ForEach(saved) { prof in
                            SavedProfileCard(store: store, profile: prof)
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            sectionTitle("Keyboard")
            Spacer()
            IconActionButton(
                symbol: "square.and.arrow.down",
                help: "Import simple modifications from Karabiner",
                size: 24,
                iconSize: 11
            ) {
                store.importFromKarabiner()
            }
            IconActionButton(
                symbol: "arrow.clockwise",
                help: "Refresh connected keyboards",
                size: 24,
                iconSize: 11
            ) {
                store.refresh()
            }
        }
        .frame(height: Metrics.headerH)
    }

    private var modifierSyncCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "shift")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.shareModifiersAcrossKeyboards ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
                    .background(PanelSurface.controlFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text("Share modifiers across keyboards")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Combine Shift, Option, Cmd & Ctrl across external + MacBook")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { store.shareModifiersAcrossKeyboards },
                    set: { store.setShareModifiersAcrossKeyboards($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            if store.shareModifiersAcrossKeyboards && !store.hasAccessibility {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PanelMetricColor.orange(for: colorScheme))
                    Text("Accessibility access needed for dual-keyboard shortcuts")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Grant") { store.requestAccessibility() }
                        .controlSize(.mini)
                }
            }
        }
        .panelCard()
    }

    private var karabinerWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PanelMetricColor.orange(for: colorScheme))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Karabiner-Elements is running")
                    .font(.system(size: 11, weight: .semibold))
                Text("Quit Karabiner so Kirby owns your external keyboard mapping without double-swapping keys.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .panelCard()
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "keyboard")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("No external keyboard detected")
                .font(.system(size: 12, weight: .semibold))
            Text("Plug in a USB or Bluetooth keyboard to remap Control, Win, and Alt keys. Your built-in MacBook keyboard stays untouched.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .panelCard()
    }
}

private struct DeviceRemapCard: View {
    @ObservedObject var store: KeyboardStore
    let device: ConnectedKeyboard
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let profile = store.profile(for: device)
        let isEnabled = profile?.enabled ?? false
        let rules = profile?.rules ?? []

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isEnabled ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
                    .background(PanelSurface.controlFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(device.productName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Chip(text: device.vidPidLabel)
                        Chip(text: device.transport)
                    }
                }

                Spacer()

                Button {
                    store.applyWindowsToMacPreset(for: device)
                } label: {
                    Text("Win → Mac")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(PanelSurface.controlFill(for: colorScheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Map Ctrl→Ctrl, Win→Option, Alt→Command")

                Toggle("", isOn: Binding(
                    get: { profile?.enabled ?? false },
                    set: { _ in
                        if profile == nil {
                            _ = store.ensureProfile(for: device)
                        } else {
                            store.toggleProfile(device.id)
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            if !rules.isEmpty, let profile {
                Divider().opacity(0.45)
                VStack(spacing: 5) {
                    ForEach(rules) { rule in
                        KeyRuleRow(
                            rule: rule,
                            onChange: { updated in store.updateRule(profileID: profile.id, rule: updated) },
                            onDelete: { store.removeRule(profileID: profile.id, ruleID: rule.id) }
                        )
                    }
                }
            }

            HStack {
                Text("Control stays Control · zero daemon")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.addRule(for: device)
                } label: {
                    Label("Add Mapping", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .panelCard()
    }
}

private struct SavedProfileCard: View {
    @ObservedObject var store: KeyboardStore
    let profile: KeyboardProfile

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Text("\(profile.vidPidLabel) · \(profile.rules.count) rule\(profile.rules.count == 1 ? "" : "s")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { profile.enabled },
                set: { _ in store.toggleProfile(profile.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            IconActionButton(symbol: "trash", help: "Remove saved profile", size: 22, iconSize: 10) {
                store.removeProfile(profile.id)
            }
        }
        .panelCard()
    }
}

private struct KeyRuleRow: View {
    let rule: KeyMappingRule
    let onChange: (KeyMappingRule) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Picker("From", selection: Binding(
                get: { rule.fromUsage },
                set: { var r = rule; r.fromUsage = $0; onChange(r) }
            )) {
                ForEach(HIDKeyUsage.catalog) { k in
                    Text(k.label).tag(k.usage)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity)

            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)

            Picker("To", selection: Binding(
                get: { rule.toUsage },
                set: { var r = rule; r.toUsage = $0; onChange(r) }
            )) {
                ForEach(HIDKeyUsage.catalog) { k in
                    Text(k.label).tag(k.usage)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity)

            IconActionButton(symbol: "trash", help: "Delete rule", size: 22, iconSize: 10) {
                onDelete()
            }
        }
    }
}
