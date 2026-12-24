import AppKit
import SwiftUI

/// Vorssaint-inspired System Monitor view: unified panelCard, 3-up temperature tiles,
/// capsule progress bars with Sparklines, glowing memory pressure pill, and collapsible energy apps.
struct MonitorView: View {
    @ObservedObject var store: SystemMonitorStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var energyExpanded = false

    var body: some View {
        let s = store.snapshot
        VStack(alignment: .leading, spacing: 8) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    temperatureGrid(s)
                    Divider()
                    hardwareUsage(s)
                    Divider()
                    energyAppsSection(s)
                    Divider()
                    memorySection(s)
                }
                .panelCard()
                .padding(.bottom, 2)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            sectionTitle("System")
            Circle()
                .fill(store.isSampling ? PanelMetricColor.green(for: colorScheme) : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
                .help(store.isSampling ? "Sampling every 2s" : "Paused")
            Spacer()
            IconActionButton(symbol: "arrow.clockwise", help: "Refresh now", size: 22) {
                store.refreshNow()
            }
        }
        .frame(height: Metrics.headerH)
    }

    // MARK: Temperatures

    private func temperatureGrid(_ s: MonitorSnapshot) -> some View {
        HStack(spacing: 8) {
            tempTile(icon: "cpu", label: "CPU", value: s.tempCPU)
            tempTile(icon: "memorychip", label: "GPU", value: s.tempGPU)
            tempTile(icon: "battery.100", label: "Battery", value: s.tempBattery)
        }
    }

    private func tempTile(icon: String, label: String, value: Double?) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value.map { String(format: "%.0f°C", $0) } ?? "—")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(value.map(tempColor) ?? .primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    // MARK: Hardware Usage

    private func hardwareUsage(_ s: MonitorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            usageBarRow(icon: "cpu", label: "CPU", fraction: s.cpuTotal / 100.0,
                        valueText: String(format: "%.0f%%", s.cpuTotal),
                        color: .accentColor,
                        detail: s.pCores > 0 || s.eCores > 0 ? "\(s.pCores)P+\(s.eCores)E" : nil)
            Sparkline(values: s.cpuHistory, color: .accentColor, maxValue: 1, showsZeroBaseline: true)
                .frame(height: 26)
                .graphCeilingLabel("100%")

            usageBarRow(icon: "memorychip", label: "GPU", fraction: (s.gpuUtil ?? 0) / 100.0,
                        valueText: s.gpuUtil.map { String(format: "%.0f%%", $0) } ?? "—",
                        color: PanelMetricColor.cyan(for: colorScheme),
                        detail: s.gpuMemMB.map { String(format: "%.0fM", $0) })
            Sparkline(values: s.gpuHistory, color: PanelMetricColor.cyan(for: colorScheme), maxValue: 1, showsZeroBaseline: true)
                .frame(height: 26)
                .graphCeilingLabel("100%")

            let batFrac = Double(s.batteryPercent ?? 0) / 100.0
            let batColor = (s.batteryPercent ?? 100) <= 20 ? PanelMetricColor.red(for: colorScheme) : PanelMetricColor.green(for: colorScheme)
            usageBarRow(icon: s.batteryCharging ? "battery.100.bolt" : "battery.75",
                        label: "Battery", fraction: batFrac,
                        valueText: s.batteryPercent.map { "\($0)%" } ?? "—",
                        color: batColor)
            HStack(spacing: 12) {
                if let w = s.batteryWatts {
                    Label(abs(w) < 0.2 ? (s.batteryPluggedIn ? "AC" : "Idle") : String(format: "%+.1fW", w),
                          systemImage: "bolt.fill")
                }
                if let h = s.batteryHealthPercent {
                    Label(String(format: "%.0f%%", h), systemImage: "heart.fill")
                }
                if let c = s.batteryCycles {
                    Label("\(c)", systemImage: "arrow.2.circlepath")
                }
                Spacer()
                if let aw = s.adapterWatts {
                    Text("\(aw)W AC")
                }
            }
            .font(.system(size: 9.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
    }

    private func usageBarRow(icon: String, label: String, fraction: Double, valueText: String,
                             color: Color, detail: String? = nil) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 44, alignment: .leading)
            }
            GeometryReader { g in
                let clamped = min(1, max(0, fraction))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule().fill(color).frame(width: g.size.width * clamped)
                }
            }
            .frame(height: 6)

            if let detail {
                Text(detail)
                    .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.tertiary)
                    .frame(width: 40, alignment: .trailing)
            }
            Text(valueText)
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: Energy Apps (collapsible, matching Vorssaint)

    private func energyAppsSection(_ s: MonitorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { energyExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                        .rotationEffect(.degrees(energyExpanded ? 90 : 0))
                    Image(systemName: "flame")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("Apps")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    if let palm = s.tempEnclosure {
                        Label(String(format: "%.1f°C", palm), systemImage: "thermometer.medium")
                            .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.tertiary)
                    }
                    Chip(text: "\(s.topApps.count)")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if energyExpanded {
                if s.topApps.isEmpty {
                    Text("Collecting deltas…")
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary).padding(.leading, 18)
                } else {
                    VStack(spacing: 5) {
                        ForEach(s.topApps) { row in
                            HStack(spacing: 8) {
                                if let icon = row.icon {
                                    Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                                } else {
                                    Image(systemName: "app").frame(width: 15, height: 15)
                                }
                                Text(row.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(formatMem(row.memoryMB))
                                    .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                                Text(String(format: "%.1f%%", row.cpuPercent))
                                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(row.cpuPercent > 25 ? PanelMetricColor.orange(for: colorScheme) : .primary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                            .padding(.leading, 18)
                        }
                    }
                }
            }
        }
    }

    // MARK: Memory

    private func memorySection(_ s: MonitorSnapshot) -> some View {
        let pColor: Color = s.memPressureLevel == 4 ? PanelMetricColor.red(for: colorScheme)
            : (s.memPressureLevel == 2 ? PanelMetricColor.orange(for: colorScheme) : PanelMetricColor.green(for: colorScheme))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "memorychip")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Circle().fill(pColor).frame(width: 5.5, height: 5.5)
                    Text(s.memPressure).font(.system(size: 10, weight: .semibold)).foregroundStyle(pColor)
                }
                .padding(.horizontal, 6.5).padding(.vertical, 2)
                .background(pColor.opacity(0.14), in: Capsule())
                Spacer()
                Text(String(format: "%.2f / %.0f GB", s.memUsedGB, s.memTotalGB))
                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
            }
            Sparkline(values: s.memHistory, color: PanelMetricColor.mint(for: colorScheme), maxValue: 1, showsZeroBaseline: true)
                .frame(height: 24)
            HStack(spacing: 12) {
                Text(String(format: "Act %.1fG", s.memActiveGB))
                Text(String(format: "Wire %.1fG", s.memWiredGB))
                Text(String(format: "Cmp %.1fG", s.memCompressedGB))
                Spacer()
            }
            .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func formatMem(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    private func tempColor(_ c: Double) -> Color {
        c >= 88 ? PanelMetricColor.red(for: colorScheme) : (c >= 72 ? PanelMetricColor.orange(for: colorScheme) : .primary)
    }
}
