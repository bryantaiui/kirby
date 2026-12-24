import AppKit
import AudioToolbox
import SwiftUI

/// Vorssaint-inspired Volume Mixer view: compact output/input card with collapsible options
/// and per-app sliders with green active dots and orange boost (>100%).
struct SoundView: View {
    @ObservedObject var store: SoundStore
    @ObservedObject var devices: AudioDeviceManager
    @ObservedObject var mixer: AppVolumeMixer
    @ObservedObject var music: MusicBlocker
    @State private var optionsExpanded = false

    init(store: SoundStore) {
        self.store = store
        self.devices = store.devices
        self.mixer = store.mixer
        self.music = store.musicBlocker
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let banner = devices.statusBanner { infoBanner(banner, tint: .accentColor) }
            if let warn = devices.micMuteWarning { infoBanner(warn, tint: .orange) }
            if let err = mixer.tapError { infoBanner(err, tint: Ink.red) }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    devicesCard
                    mixerCard
                }
                .padding(.bottom, 2)
            }
        }
        .onAppear { mixer.refreshProcesses(); devices.refresh() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            sectionTitle("Volume Mixer")
            if mixer.activeTapCount > 0 {
                Chip(text: "\(mixer.activeTapCount)", fg: .accentColor, bg: Color.accentColor.opacity(0.14))
            }
            if devices.micMuted {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).frame(height: 16)
                    .background(Ink.red, in: Capsule())
                    .help("Microphone muted")
            }
            Spacer()
            if mixer.activeTapCount > 0 {
                IconActionButton(symbol: "arrow.counterclockwise", help: "Reset all app volumes", size: 22) {
                    mixer.resetAll()
                }
            }
            IconActionButton(symbol: "arrow.clockwise", help: "Refresh audio devices & apps", size: 22) {
                devices.refresh(); mixer.refreshProcesses()
            }
        }
        .frame(height: Metrics.headerH)
    }

    private var devicesCard: some View {
        SectionCard {
            // Output row
            HStack(spacing: 6) {
                Image(systemName: currentOutput?.symbol ?? "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Picker("", selection: Binding(get: { devices.defaultOutputID }, set: { devices.selectOutput($0) })) {
                    ForEach(devices.outputs) { d in Text(d.name).tag(d.id) }
                }
                .labelsHidden().controlSize(.small)
                IconActionButton(symbol: "arrow.triangle.2.circlepath", help: "Switch output (⌃⌥O)", size: 22) {
                    devices.cycleOutput()
                }
            }
            HStack(spacing: 8) {
                IconActionButton(symbol: devices.outputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                 help: devices.outputMuted ? "Unmute output" : "Mute output",
                                 active: devices.outputMuted, tint: devices.outputMuted ? Ink.red : nil, size: 20) {
                    devices.toggleOutputMute()
                }
                Slider(value: Binding(get: { Double(devices.outputVolume) }, set: { devices.setOutputVolume(Float($0)) }), in: 0...1)
                    .controlSize(.small)
                Text("\(Int((devices.outputVolume * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
            }

            Divider()

            // Input row
            HStack(spacing: 6) {
                Image(systemName: devices.micMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(devices.micMuted ? Ink.red : .secondary)
                    .frame(width: 16)
                Picker("", selection: Binding(get: { devices.defaultInputID }, set: { devices.selectInput($0) })) {
                    ForEach(devices.inputs) { d in Text(d.name).tag(d.id) }
                }
                .labelsHidden().controlSize(.small)
                let isPref = devices.inputs.first(where: { $0.id == devices.defaultInputID })?.uid == devices.preferredInputUID
                    && !devices.preferredInputUID.isEmpty
                IconActionButton(symbol: isPref ? "star.fill" : "star",
                                 help: "Set preferred microphone",
                                 active: isPref, tint: isPref ? .yellow : nil, size: 22) {
                    if let cur = devices.inputs.first(where: { $0.id == devices.defaultInputID }) {
                        devices.preferredInputUID = (devices.preferredInputUID == cur.uid) ? "" : cur.uid
                    }
                }
                IconActionButton(symbol: devices.micMuted ? "mic.slash.fill" : "mic.fill",
                                 help: devices.micMuted ? "Unmute mic (⌃⌥M)" : "Mute mic (⌃⌥M)",
                                 active: devices.micMuted, tint: devices.micMuted ? Ink.red : nil, size: 22) {
                    devices.toggleMicMute()
                }
            }

            Divider()

            // Collapsible options (Vorssaint disclosure pattern)
            Button {
                withAnimation(.easeOut(duration: 0.14)) { optionsExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                        .rotationEffect(.degrees(optionsExpanded ? 90 : 0))
                    Image(systemName: "slider.horizontal.3").font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Sound options")

            if optionsExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Toggle(isOn: $devices.headphoneSafeguard) {
                            Label("Disconnect cap", systemImage: "headphones").font(.system(size: 11))
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        if devices.headphoneSafeguard {
                            Picker("", selection: $devices.headphoneSafeCap) {
                                Text("15%").tag(Float(0.15))
                                Text("25%").tag(Float(0.25))
                                Text("35%").tag(Float(0.35))
                                Text("50%").tag(Float(0.50))
                            }
                            .labelsHidden().frame(width: 64).controlSize(.mini)
                        }
                    }
                    HStack(spacing: 6) {
                        Toggle(isOn: $music.enabled) {
                            Label("Block Music.app", systemImage: "music.note").font(.system(size: 11))
                        }
                        .toggleStyle(.checkbox)
                        if music.blockedCount > 0 { Chip(text: "\(music.blockedCount)") }
                        Spacer()
                        if music.enabled {
                            IconActionButton(symbol: "play.circle", help: "Allow next launch (15s)", size: 20) {
                                music.allowNextLaunch()
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        Toggle("⌃⌥O", isOn: $store.outputShortcutEnabled).toggleStyle(.checkbox).font(.system(size: 10.5))
                        Toggle("⌃⌥M", isOn: $store.micShortcutEnabled).toggleStyle(.checkbox).font(.system(size: 10.5))
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.leading, 14)
            }
        }
    }

    private var mixerCard: some View {
        SectionCard {
            if mixer.apps.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "speaker.slash").font(.system(size: 16)).foregroundStyle(.tertiary)
                    Text("No audio apps").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            } else {
                VStack(spacing: 8) {
                    ForEach(mixer.apps) { app in
                        AppMixerRow(app: app, outputs: devices.outputs, mixer: mixer)
                    }
                }
            }
        }
    }

    private var currentOutput: AudioDeviceInfo? {
        devices.outputs.first(where: { $0.id == devices.defaultOutputID })
    }

    private func infoBanner(_ text: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill").foregroundStyle(tint)
            Text(text).font(.system(size: 10.5)).lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct AppMixerRow: View {
    let app: AudioAppEntry
    let outputs: [AudioDeviceInfo]
    @ObservedObject var mixer: AppVolumeMixer

    var body: some View {
        let pct = Int((app.volume * 100).rounded())
        let boosted = !app.muted && pct > 100
        HStack(alignment: .center, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: "app.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                if app.isRunningAudio {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 0.8))
                }
            }

            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { app.outputUID ?? "" },
                        set: { mixer.setOutputUID($0.isEmpty ? nil : $0, for: app.id) }
                    )) {
                        Text("Default").tag("")
                        ForEach(outputs) { d in Text(d.name).tag(d.uid) }
                    }
                    .labelsHidden().frame(maxWidth: 130).controlSize(.mini)
                }
                HStack(spacing: 6) {
                    Slider(value: Binding(
                        get: { app.volume },
                        set: { v in mixer.setVolume(abs(v - 1.0) < 0.03 ? 1.0 : v, for: app.id) }
                    ), in: 0...2.0)
                    .controlSize(.small)
                    .tint(app.muted ? .secondary : (boosted ? .orange : .accentColor))

                    HStack(spacing: 2) {
                        if boosted { Image(systemName: "bolt.fill").font(.system(size: 8.5)).foregroundStyle(.orange) }
                        Text(app.muted ? "—" : "\(pct)%")
                            .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(app.muted ? Ink.red : (boosted ? .orange : .secondary))
                    }
                    .frame(width: 40, alignment: .trailing)

                    if app.tapActive {
                        IconActionButton(symbol: "arrow.uturn.backward", help: "Reset to 100%", size: 18, iconSize: 9.5) {
                            mixer.resetApp(app.id)
                        }
                    }
                    IconActionButton(symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                     help: app.muted ? "Unmute" : "Mute",
                                     active: app.muted, tint: app.muted ? Ink.red : nil, size: 18, iconSize: 10) {
                        mixer.toggleMute(for: app.id)
                    }
                }
            }
        }
    }
}

struct SectionCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }
}
