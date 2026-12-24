import AppKit
import SwiftUI

/// Vorssaint-inspired Port Manager view: icon-first header, row cards with TCP pill, and icon-only Stop.
struct PortsView: View {
    @ObservedObject var store: PortStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                sectionTitle("Ports")
                if store.scanning { ProgressView().controlSize(.mini) }
                else { Chip(text: "\(store.ports.count)") }
                Spacer()
                if let msg = store.message {
                    Text(msg).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                IconActionButton(symbol: "arrow.clockwise", help: "Scan ports", size: 22, disabled: store.scanning) {
                    store.refresh()
                }
            }
            .frame(height: Metrics.headerH)

            if store.ports.isEmpty && !store.scanning {
                VStack(spacing: 6) {
                    Image(systemName: "network.slash").font(.system(size: 20)).foregroundStyle(.tertiary)
                    Text("No TCP listeners").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .panelCard()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(store.ports) { p in
                            row(p)
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
        }
        .onAppear { store.refresh() }
    }

    private func row(_ p: ListeningPort) -> some View {
        let why = store.refusal(for: p)
        return HStack(spacing: 8) {
            Image(systemName: "network")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(String(p.port))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                    Text("TCP")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                Text(p.command).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                Text("PID \(p.pid) · \(p.scopeLabel)").font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            IconActionButton(symbol: "stop.circle.fill",
                             help: why ?? "Stop \(p.command) (SIGTERM)",
                             tint: Ink.red, size: 24, iconSize: 14,
                             disabled: why != nil) {
                store.stop(p, force: false)
            }
        }
        .panelCard(padded: true)
        .contextMenu {
            Button("Stop") { store.stop(p, force: false) }.disabled(why != nil)
            Button("Force Quit") { store.stop(p, force: true) }.disabled(why != nil)
            Divider()
            Button("Copy port") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(p.port), forType: .string)
            }
        }
    }
}
