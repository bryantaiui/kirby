import AppKit
import SwiftUI

// MARK: - Bottom Floating Liquid Glass Dictation Overlay

final class DictationOverlayController {
    private var panel: NSPanel?
    private let model = OverlayModel()
    private var hideWork: DispatchWorkItem?

    final class OverlayModel: ObservableObject {
        @Published var phase: DictationPhase = .idle
        @Published var levels: [Float] = Array(repeating: 0.08, count: 12)
        @Published var elapsedSeconds: Int = 0
    }

    func update(phase: DictationPhase, levels: [Float], elapsedSeconds: Int) {
        hideWork?.cancel()
        hideWork = nil
        model.phase = phase
        model.levels = levels
        model.elapsedSeconds = elapsedSeconds

        switch phase {
        case .idle:
            panel?.orderOut(nil)
        case .recording, .transcribing:
            showPanel()
        case .error:
            showPanel()
            let w = DispatchWorkItem { [weak self] in
                self?.panel?.orderOut(nil)
            }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: w)
        }
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }

    private func showPanel() {
        let size = CGSize(width: 224, height: 42)
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false

            let host = NSHostingView(rootView: DictationOverlayView(model: model))
            host.frame = NSRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            let bg = PanelBackgroundView(frame: NSRect(origin: .zero, size: size), content: host)
            p.contentView = bg
            panel = p
        }

        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let x = (visible.midX - size.width / 2).rounded()
        let y = (visible.minY + 42).rounded()
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }
}

private struct DictationOverlayView: View {
    @ObservedObject var model: DictationOverlayController.OverlayModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .recording:
                Circle()
                    .fill(Ink.red)
                    .frame(width: 8, height: 8)
                HStack(spacing: 2.5) {
                    ForEach(Array(model.levels.enumerated()), id: \.offset) { _, lvl in
                        Capsule()
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: 2.5, height: max(4, CGFloat(lvl) * 20))
                            .animation(.linear(duration: 0.06), value: lvl)
                    }
                }
                .frame(height: 22)
                Text(formatElapsed(model.elapsedSeconds))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text("esc")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())

            case .transcribing:
                ProgressView()
                    .controlSize(.small)
                Text("Transcribing…")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)

            case .error(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                Text(msg)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)

            case .idle:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatElapsed(_ secs: Int) -> String {
        String(format: "%d:%02d", secs / 60, secs % 60)
    }
}
