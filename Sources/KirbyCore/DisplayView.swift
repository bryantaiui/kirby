import AppKit
import SwiftUI

/// Everything behind the Display tab.
final class DisplayStore: ObservableObject {
    let keepAwake = KeepAwakeManager()
    let brightness = BrightnessManager()
    let xdr = XDRBoostController()
    lazy var keys = BrightnessKeyController(brightness: brightness)

    func start() { keepAwake.start(); brightness.start(); xdr.start(); keys.start() }

    /// App quit: release sleep assertions, drop software dimming, remove the XDR overlay and brightness tap.
    func stop() { keys.stop(); keepAwake.stop(); brightness.shutdown(); xdr.stop() }

    func refreshWhenVisible() { brightness.refresh(reprobe: false); keepAwake.refreshLidState(); xdr.apply(); keys.reconcile() }
}

/// Vorssaint-inspired Display & Keep Awake view: icon-first headers, slim brightness sliders, collapsible options.
struct DisplayView: View {
    @ObservedObject var store: DisplayStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                sectionTitle("Display")
                Spacer()
                IconActionButton(symbol: "arrow.clockwise", help: "Re-detect displays", size: 22) {
                    store.brightness.refresh(); store.keys.reconcile()
                }
            }
            .frame(height: Metrics.headerH)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    KeepAwakeCard(awake: store.keepAwake)
                    DisplaysCard(brightness: store.brightness, xdr: store.xdr, keys: store.keys)
                }
                .padding(.bottom, 2)
            }
        }
    }
}

// MARK: - Keep Awake

private struct KeepAwakeCard: View {
    @ObservedObject var awake: KeepAwakeManager
    @State private var apps: [NSRunningApplication] = []

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Image(systemName: awake.isHolding ? "moon.zzz.fill" : "cup.and.saucer")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(awake.isHolding ? GC.secured : .secondary)
                    .frame(width: 18)
                if awake.isHolding {
                    TimelineView(.everyMinute) { ctx in
                        Chip(text: status(ctx.date), fg: GC.secured, bg: GC.secured.opacity(0.16))
                    }
                } else {
                    Text("Keep Awake").font(.system(size: 11.5, weight: .semibold))
                }
                Spacer()
                if awake.manualActive {
                    IconActionButton(symbol: "stop.circle.fill", help: "Stop Keep Awake", tint: Ink.red, size: 22, iconSize: 13) {
                        awake.stopManual()
                    }
                }
                Menu {
                    ForEach(KeepAwakeDuration.all) { d in
                        Button(d.label) { awake.startManual(seconds: d.seconds) }
                    }
                } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(awake.manualActive ? Color.accentColor : Ink.secondary)
                        .frame(width: 24, height: 22)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Keep awake duration")
            }

            Divider()

            VStack(spacing: 6) {
                compactToggle("sun.max", "Display on", $awake.keepDisplayOn)
                compactToggle("bolt.fill", "While charging", $awake.whileCharging)
                HStack(spacing: 6) {
                    Image(systemName: "app.badge").font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 16)
                    Toggle("App", isOn: $awake.whileAppRunning).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11))
                    Menu(awake.watchedAppName ?? "Choose…") {
                        ForEach(apps, id: \.processIdentifier) { app in
                            Button(app.localizedName ?? "App") {
                                awake.watchedApp = app.bundleIdentifier
                                awake.watchedAppName = app.localizedName
                            }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 11))
                    .onTapGesture { reloadApps() }
                    Spacer()
                }
            }

            Divider()
            lidMode
        }
        .onAppear { reloadApps() }
    }

    private func compactToggle(_ symbol: String, _ title: String, _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 16)
            Text(title).font(.system(size: 11))
            Spacer()
            Toggle("", isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }

    private func status(_ now: Date) -> String {
        if awake.manualIndefinite { return "Until stopped" }
        if let end = awake.manualEndsAt { return KeepAwakePlanner.remainingText(end.timeIntervalSince(now)) }
        if awake.reasons.contains(.appRunning) { return awake.watchedAppName ?? "App" }
        if awake.reasons.contains(.charging) { return "Charging" }
        return "Awake"
    }

    private func reloadApps() {
        apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    private var lidMode: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.slash").font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 16)
                Text("Lid-closed").font(.system(size: 11, weight: .medium))
                if awake.lidModeOn == true { Chip(text: "ON", fg: GC.hypo, bg: GC.hypo.opacity(0.16)) }
                Spacer()
                if awake.lidBusy { ProgressView().controlSize(.mini) }
                IconActionButton(symbol: awake.lidModeOn == true ? "power.circle.fill" : "power.circle",
                                 help: awake.lidModeOn == true ? "Turn off lid-closed mode (admin)" : "Turn on lid-closed mode (admin)",
                                 active: awake.lidModeOn == true,
                                 tint: awake.lidModeOn == true ? GC.hypo : nil,
                                 size: 22, iconSize: 13,
                                 disabled: awake.lidBusy || awake.lidModeOn == nil) {
                    awake.setLidMode(awake.lidModeOn != true)
                }
            }
            if awake.lidModeOn == true {
                Label("Mac won't sleep when shut.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5)).foregroundStyle(GC.hypo)
            }
            if let e = awake.lidError { Text(e).font(.system(size: 10)).foregroundStyle(.red) }
        }
    }
}

// MARK: - Displays

private struct DisplaysCard: View {
    @ObservedObject var brightness: BrightnessManager
    @ObservedObject var xdr: XDRBoostController
    @ObservedObject var keys: BrightnessKeyController
    @State private var optionsExpanded = false

    var body: some View {
        let activeID = (brightness.displays.count > 1 && keys.enabled && keys.accessibilityGranted)
            ? keys.currentTargetDisplayID : nil
        SectionCard {
            ForEach(brightness.displays) { d in
                DisplayRow(entry: d, brightness: brightness, isKeyTarget: d.id == activeID)
                if d.isBuiltIn && d.supportsXDR { XDRSection(xdr: xdr) }
            }
            if brightness.displays.isEmpty {
                Text("No displays").font(.system(size: 11)).foregroundStyle(Ink.tertiary)
            }

            if brightness.displays.count > 1 {
                Divider()
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { optionsExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                            .rotationEffect(.degrees(optionsExpanded ? 90 : 0))
                        Image(systemName: "keyboard").font(.system(size: 10)).foregroundStyle(.secondary)
                        Text("F1 / F2").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if optionsExpanded {
                    BrightnessKeysSection(keys: keys).padding(.leading, 14)
                }
            }
        }
    }
}

private struct BrightnessKeysSection: View {
    @ObservedObject var keys: BrightnessKeyController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Active display").font(.system(size: 11))
                Spacer()
                Toggle("", isOn: $keys.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            if keys.enabled {
                Picker("", selection: $keys.followMode) {
                    ForEach(BrightnessFollowMode.allCases) { m in Text(m.title).tag(m) }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.mini)
                if !keys.accessibilityGranted {
                    HStack(spacing: 6) {
                        Button("Grant…") { keys.refreshAccessibility(prompt: true) }.controlSize(.mini)
                        Button("Settings") { AccessibilityAccess.openSettings() }.controlSize(.mini)
                        IconActionButton(symbol: "arrow.clockwise", help: "Refresh", size: 20) {
                            keys.refreshAccessibility()
                        }
                    }
                }
            }
        }
    }
}

private struct DisplayRow: View {
    let entry: DisplayEntry
    @ObservedObject var brightness: BrightnessManager
    var isKeyTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: entry.isBuiltIn ? "laptopcomputer" : "display")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 16)
                Text(entry.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                Chip(text: entry.mode.rawValue, fg: entry.mode == .software ? GC.hypo : Ink.secondary,
                     bg: entry.mode == .software ? GC.hypo.opacity(0.14) : Color.primary.opacity(0.09))
                if isKeyTarget {
                    Chip(text: "F1/F2", fg: Color.accentColor, bg: Color.accentColor.opacity(0.16))
                }
                Spacer()
                Text("\(Int((entry.value * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                if entry.mode == .software && entry.value < 0.999 {
                    IconActionButton(symbol: "arrow.uturn.backward", help: "Reset brightness", size: 18, iconSize: 9.5) {
                        brightness.reset(entry.id)
                    }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "sun.min").font(.system(size: 9.5)).foregroundStyle(Ink.tertiary)
                Slider(value: Binding(get: { entry.value }, set: { brightness.set($0, for: entry.id) }), in: 0...1)
                    .controlSize(.small)
                Image(systemName: "sun.max").font(.system(size: 10.5)).foregroundStyle(Ink.tertiary)
            }
            if entry.mode == .software && !entry.isBuiltIn {
                Text("Software dimming (cable doesn't accept DDC).")
                    .font(.system(size: 9.5)).foregroundStyle(Ink.tertiary)
            }
        }
    }
}

private struct XDRSection: View {
    @ObservedObject var xdr: XDRBoostController

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "sun.max.trianglebadge.exclamationmark")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(xdr.active ? GC.secured : .secondary)
                    .frame(width: 16)
                Text("XDR Boost").font(.system(size: 11, weight: .medium))
                if xdr.active { Chip(text: "ON", fg: GC.secured, bg: GC.secured.opacity(0.16)) }
                Spacer()
                Toggle("", isOn: $xdr.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            if xdr.enabled {
                HStack(spacing: 6) {
                    Slider(value: $xdr.amount, in: 0...1).controlSize(.small)
                    Text("+\(Int((xdr.amount * XDRMath.maxBoost * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                    IconActionButton(symbol: xdr.onlyWhenCharging ? "bolt.fill" : "battery.100",
                                     help: xdr.onlyWhenCharging ? "Only when charging (click to allow on battery)" : "Allowed on battery",
                                     active: xdr.onlyWhenCharging, size: 20, iconSize: 10) {
                        xdr.onlyWhenCharging.toggle()
                    }
                }
            }
            if let r = xdr.pausedReason {
                Text(r).font(.system(size: 9.5)).foregroundStyle(GC.hypo)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}
