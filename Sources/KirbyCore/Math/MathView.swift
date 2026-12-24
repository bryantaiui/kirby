import AppKit
import SwiftUI

struct MathView: View {
    @ObservedObject var store: MathStore
    @Binding var editing: Bool
    var compact: Bool

    @State private var focusToken = 1
    @State private var copiedLabel: String? = nil
    @State private var showHistory = false
    @State private var showRawLaTeX = false
    @FocusState private var rawLatexFocused: Bool

    var body: some View {
        VStack(spacing: 8) {
            header
            subjectAndModeBar
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    canvasCard
                    if store.evalText != nil || store.evalError != nil {
                        answerCard
                    }
                    MathKeypadView(store: store, focusToken: $focusToken, compact: compact)
                    copyBar
                    if showRawLaTeX { rawLaTeXStrip }
                    if showHistory { historySection }
                }
                .padding(.bottom, 2)
            }
        }
        .onAppear { focusToken += 1 }
        .onDisappear { editing = false }
    }

    // MARK: Header & Mode Pills

    private var header: some View {
        HStack(spacing: 6) {
            sectionTitle("Math")
            if let badge = copiedLabel {
                Chip(text: badge, fg: .white, bg: Color.accentColor)
            }
            Spacer()
            IconActionButton(symbol: "clock.arrow.circlepath",
                             help: store.history.isEmpty ? "History" : "History (\(store.history.count))",
                             active: showHistory, size: 22) {
                withAnimation(.easeOut(duration: 0.15)) { showHistory.toggle() }
            }
            IconActionButton(symbol: "bookmark", help: "Save to history", size: 22) {
                store.saveToHistory()
                flash("Saved")
            }
            if compact {
                IconActionButton(symbol: "arrow.up.left.and.arrow.down.right",
                                 help: "Pop out into a resizable window", size: 22) {
                    store.onPopOut?()
                }
            }
        }
        .frame(height: Metrics.headerH)
    }

    private func subjectSymbol(_ subj: MathSubject) -> String {
        switch subj {
        case .basic: return "plus.forwardslash.minus"
        case .calculus: return "sum"
        case .linear: return "square.grid.3x3"
        }
    }

    private var subjectAndModeBar: some View {
        HStack(spacing: 5) {
            ForEach(MathSubject.allCases) { subj in
                IconActionButton(symbol: subjectSymbol(subj),
                                 help: subj.rawValue,
                                 active: store.subject == subj,
                                 size: 26, iconSize: 11.5) {
                    store.subject = subj
                    focusToken += 1
                }
            }
            Spacer()
            Button {
                store.angleMode = (store.angleMode == .radians) ? .degrees : .radians
            } label: {
                Text(store.angleMode == .radians ? "RAD" : "DEG")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .foregroundStyle(Ink.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Radians / Degrees")

            Button {
                store.preferFractions.toggle()
            } label: {
                Text(store.preferFractions ? "½" : ".0")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 2.5)
                    .background(Capsule().fill(store.preferFractions ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.07)))
                    .foregroundStyle(store.preferFractions ? Color.accentColor : Ink.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Exact Fractions / Decimals")
        }
    }

    // MARK: Visual Slot Canvas

    private var canvasCard: some View {
        SectionCard {
            HStack {
                Text("Click any [?] box or type directly (/, ^, _)")
                    .font(.system(size: 10)).foregroundStyle(Ink.tertiary)
                Spacer()
                if store.document.activeMatrixID() != nil {
                    HStack(spacing: 3) {
                        matrixPill("+R") { store.mutateActiveMatrix(addRow: true) }
                        matrixPill("−R") { store.mutateActiveMatrix(removeRow: true) }
                        matrixPill("+C") { store.mutateActiveMatrix(addCol: true) }
                        matrixPill("−C") { store.mutateActiveMatrix(removeCol: true) }
                    }
                }
            }
            MathCanvasView(
                store: store,
                baseSize: compact ? 18 : 22,
                focusToken: $focusToken,
                onFocusChange: { editing = $0 },
                onCopyFeedback: { flash($0) }
            )
        }
    }

    private func matrixPill(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            action(); focusToken += 1
        } label: {
            Text(label).font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
    }

    // MARK: Live Answer Card

    private var answerCard: some View {
        SectionCard {
            if let tex = store.evalLaTeX {
                HStack(alignment: .center, spacing: 8) {
                    Text("=").font(rounded(14, .bold)).foregroundStyle(Color.accentColor)
                    ScrollView(.horizontal, showsIndicators: false) {
                        MathPreviewView(latex: tex, baseSize: compact ? 15 : 18)
                            .padding(.vertical, 2)
                    }
                    if let hint = store.evalHint {
                        Chip(text: hint, fg: Color.accentColor, bg: Color.accentColor.opacity(0.14))
                    }
                    Button {
                        copyText("$$\n\(tex)\n$$", label: "Copied Answer")
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc").font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered).controlSize(.mini)
                    .help("Copy evaluated answer as $$…$$")
                }
            } else if let err = store.evalError {
                Text(err).font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
    }

    // MARK: Copy Bar & Selectable LaTeX Strip

    private var copyBar: some View {
        HStack(spacing: 6) {
            Button {
                let text = store.textToCopy(format: .wrappedBlock)
                copyText(text, label: store.selection != nil ? "Copied sel" : "Copied $$")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                    Text("$$").font(.system(size: 10.5, weight: .bold, design: .monospaced))
                }
            }
            .buttonStyle(.borderedProminent).controlSize(.small)
            .disabled(store.latexOutput.isEmpty)
            .help(store.selection != nil ? "Copy selection wrapped in $$…$$" : "Copy wrapped in $$…$$")

            copySmall("$") {
                copyText(store.textToCopy(format: .wrappedInline), label: "Copied $…$")
            }
            .help("Copy wrapped in $…$")

            IconActionButton(symbol: "textformat", help: "Copy Unicode", size: 24, disabled: store.latexOutput.isEmpty) {
                copyText(store.textToCopy(format: .unicode), label: "Copied Unicode")
            }
            IconActionButton(symbol: "photo", help: "Copy PNG", size: 24, disabled: store.latexOutput.isEmpty) {
                let tex = store.textToCopy(format: .rawLaTeX)
                if let png = MathPreviewView.renderPNG(latex: tex) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setData(png, forType: .png)
                    flash("Copied PNG")
                }
            }
            Spacer()
            IconActionButton(symbol: "chevron.left.forwardslash.chevron.right",
                             help: "Toggle raw LaTeX",
                             active: showRawLaTeX, size: 24) {
                withAnimation(.easeOut(duration: 0.14)) { showRawLaTeX.toggle() }
            }
        }
    }

    private func copySmall(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(store.latexOutput.isEmpty)
    }

    private var rawLaTeXStrip: some View {
        SectionCard {
            HStack {
                Text("Raw LaTeX (highlight any part to copy)")
                    .font(.system(size: 10)).foregroundStyle(Ink.secondary)
                Spacer()
                if !store.autoSyncLaTeX {
                    Button("Sync from canvas") { store.autoSyncLaTeX = true }
                        .buttonStyle(.borderless).font(.system(size: 10)).foregroundStyle(Color.accentColor)
                }
                Button("Copy Raw") {
                    copyText(store.textToCopy(format: .rawLaTeX), label: "Copied Raw")
                }
                .buttonStyle(.borderless).font(.system(size: 10)).foregroundStyle(Color.accentColor)
            }
            TextEditor(text: Binding(
                get: { store.latexOutput },
                set: { newVal in
                    if newVal != store.latexOutput {
                        store.autoSyncLaTeX = false
                        store.latexOutput = newVal
                        store.evaluate(newVal)
                    }
                }
            ))
            .font(.system(size: 11, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(height: compact ? 38 : 54)
            .focused($rawLatexFocused)
            .onChange(of: rawLatexFocused) { _, on in if on { editing = true } else { editing = false } }
        }
    }

    // MARK: History

    private var historySection: some View {
        SectionCard {
            HStack {
                Text("Saved Equations").font(rounded(11.5))
                Spacer()
                if !store.history.isEmpty {
                    Button("Clear") { store.clearHistory() }
                        .buttonStyle(.borderless).font(.system(size: 10.5)).foregroundStyle(Ink.secondary)
                }
            }
            if store.history.isEmpty {
                Text("No saved equations yet. Click the bookmark icon to save one.")
                    .font(.system(size: 11)).foregroundStyle(Ink.tertiary)
            } else {
                VStack(spacing: 5) {
                    ForEach(store.history) { item in
                        Button {
                            store.loadFromHistory(item)
                            focusToken += 1
                        } label: {
                            HStack {
                                MathPreviewView(latex: item.latex, baseSize: 13)
                                    .lineLimit(1)
                                Spacer()
                                if let r = item.resultText {
                                    Text("= \(r)").font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Color.accentColor).lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func copyText(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash(label)
    }

    private func flash(_ label: String) {
        copiedLabel = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if copiedLabel == label { copiedLabel = nil }
        }
    }
}
