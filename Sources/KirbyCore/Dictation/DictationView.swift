import SwiftUI

struct DictationView: View {
    @ObservedObject var store: DictationStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var newWord = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !store.hasAccessibility || !store.hasMicrophone {
                        permissionsCard
                    }

                    controlsCard
                    vocabularyCard
                    historyCard
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            sectionTitle("Dictation")
            statusChip
            Spacer()
            IconActionButton(
                symbol: store.isRecording ? "stop.circle.fill" : "mic.circle.fill",
                help: store.isRecording ? "Stop and transcribe" : "Start dictation",
                active: store.isRecording,
                tint: store.isRecording ? Ink.red : Color.accentColor,
                size: 24,
                iconSize: 13
            ) {
                store.toggleRecording()
            }
        }
        .frame(height: Metrics.headerH)
    }

    @ViewBuilder
    private var statusChip: some View {
        switch store.phase {
        case .recording:
            Chip(text: "REC", fg: .white, bg: Ink.red)
        case .transcribing:
            Chip(text: "Working…", fg: .white, bg: Color.accentColor)
        case .error:
            Chip(text: "Error", fg: .white, bg: .orange)
        case .idle:
            if store.workerLoaded {
                Chip(text: "Loaded", fg: PanelMetricColor.green(for: colorScheme))
            } else {
                Chip(text: "Ready")
            }
        }
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.hasAccessibility {
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(PanelMetricColor.orange(for: colorScheme))
                    Text("Accessibility needed for global hotkey & paste")
                        .font(.system(size: 10.5, weight: .medium))
                    Spacer()
                    Button("Grant") { store.requestAccessibility() }
                        .controlSize(.mini)
                }
            }
            if !store.hasMicrophone {
                HStack(spacing: 8) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(PanelMetricColor.orange(for: colorScheme))
                    Text("Microphone access needed for voice input")
                        .font(.system(size: 10.5, weight: .medium))
                    Spacer()
                    Button("Grant") { store.requestMicrophone() }
                        .controlSize(.mini)
                }
            }
        }
        .panelCard()
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Hotkey + Activation mode
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Button {
                    if store.isCapturingHotkey {
                        store.cancelShortcutCapture()
                    } else {
                        store.startShortcutCapture()
                    }
                } label: {
                    Text(store.isCapturingHotkey ? "Press shortcut…" : store.settings.hotkeyDisplayString)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(store.isCapturingHotkey ? Color.accentColor : .primary)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(PanelSurface.controlFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Click to change dictation shortcut")

                Spacer()

                Picker("", selection: Binding(
                    get: { store.settings.activationMode },
                    set: { mode in store.updateSettings { $0.activationMode = mode } }
                )) {
                    ForEach(ActivationMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 120)
                .controlSize(.small)
            }

            Divider().opacity(0.45)

            // Model picker + download status
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Picker("Model", selection: Binding(
                    get: { store.settings.selectedModelID },
                    set: { id in store.updateSettings { $0.selectedModelID = id } }
                )) {
                    ForEach(ASRModelSpec.catalog) { spec in
                        let ready = store.availableModelIDs.contains(spec.id)
                        Text(ready ? "\(spec.name) ✓" : "\(spec.name) (~\(spec.approxMB) MB)").tag(spec.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                let selectedSpec = ASRModelSpec.spec(for: store.settings.selectedModelID)
                if !store.availableModelIDs.contains(selectedSpec.id) {
                    if store.downloadingModelID == selectedSpec.id {
                        ProgressView(value: store.downloadProgress)
                            .frame(width: 52)
                        IconActionButton(symbol: "xmark.circle.fill", help: "Cancel download", size: 20, iconSize: 11) {
                            store.cancelDownload()
                        }
                    } else {
                        Button("Get") { store.downloadModel(selectedSpec) }
                            .controlSize(.mini)
                    }
                }
            }

            if let err = store.downloadError {
                Text(err)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Ink.red)
            }

            // Language + Input Mic
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Picker("Language", selection: Binding(
                    get: { store.settings.selectedLanguage },
                    set: { lang in store.updateSettings { $0.selectedLanguage = lang } }
                )) {
                    Text("Auto (EN / ID)").tag("auto")
                    Text("English").tag("en")
                    Text("Indonesian").tag("id")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 130)

                Spacer()

                Image(systemName: "mic")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("Mic", selection: Binding(
                    get: { store.settings.selectedInputDeviceUID ?? "" },
                    set: { uid in store.updateSettings { $0.selectedInputDeviceUID = uid.isEmpty ? nil : uid } }
                )) {
                    Text("System Default").tag("")
                    ForEach(store.inputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 155)
            }

            Divider().opacity(0.45)

            // Compact toggles grid
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                miniToggle("Silero VAD", symbol: "waveform.path.ecg", isOn: Binding(
                    get: { store.settings.useVad },
                    set: { v in store.updateSettings { $0.useVad = v } }
                ))
                miniToggle("Remove fillers", symbol: "text.badge.minus", isOn: Binding(
                    get: { store.settings.removeFillerWords },
                    set: { v in store.updateSettings { $0.removeFillerWords = v } }
                ))
                miniToggle("Keep clipboard", symbol: "doc.on.clipboard", isOn: Binding(
                    get: { store.settings.preserveClipboard },
                    set: { v in store.updateSettings { $0.preserveClipboard = v } }
                ))
                miniToggle("Mute output", symbol: "speaker.slash", isOn: Binding(
                    get: { store.settings.muteWhileRecording },
                    set: { v in store.updateSettings { $0.muteWhileRecording = v } }
                ))
            }

            // Auto-unload row
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Unload model when idle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Unload", selection: Binding(
                    get: { store.settings.modelUnloadMinutes },
                    set: { m in store.updateSettings { $0.modelUnloadMinutes = m } }
                )) {
                    Text("1 min").tag(1)
                    Text("5 min").tag(5)
                    Text("15 min").tag(15)
                    Text("Never").tag(0)
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 80)
            }
        }
        .panelCard()
    }

    private func miniToggle(_ title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 13)
            Text(title)
                .font(.system(size: 10.5))
                .lineLimit(1)
            Spacer(minLength: 0)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private var vocabularyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                sectionTitle("Custom Words")
                if !store.settings.customVocabulary.isEmpty {
                    Chip(text: "\(store.settings.customVocabulary.count)")
                }
                Spacer()
                TextField("Add name or term…", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 155)
                    .onSubmit(submitNewWord)
                IconActionButton(
                    symbol: "plus",
                    help: "Add custom vocabulary word",
                    size: 22,
                    iconSize: 10.5
                ) {
                    submitNewWord()
                }
            }

            if !store.settings.customVocabulary.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(store.settings.customVocabulary, id: \.self) { word in
                            HStack(spacing: 4) {
                                Text(word)
                                    .font(.system(size: 10, weight: .semibold))
                                Button {
                                    store.removeVocabularyWord(word)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove \(word)")
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(PanelSurface.controlFill(for: colorScheme), in: Capsule())
                        }
                    }
                }
            }
        }
        .panelCard()
    }

    private func submitNewWord() {
        let trimmed = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addVocabularyWord(trimmed)
        newWord = ""
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle("Recent History")
                if !store.history.isEmpty {
                    Chip(text: "\(store.history.count)")
                }
                Spacer()
            }

            if store.history.isEmpty {
                Text("Press \(store.settings.hotkeyDisplayString) to start dictating.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            } else {
                ForEach(store.history) { item in
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.system(size: 11))
                                .lineLimit(2)
                                .textSelection(.enabled)
                            Text(historyMeta(item))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if item.audioFile != nil {
                            IconActionButton(
                                symbol: store.playingID == item.id ? "stop.fill" : "play.fill",
                                help: store.playingID == item.id ? "Stop playback" : "Play recording",
                                active: store.playingID == item.id,
                                size: 22,
                                iconSize: 9.5
                            ) {
                                store.togglePlayback(item)
                            }
                        }
                        IconActionButton(
                            symbol: "doc.on.doc",
                            help: "Copy transcript",
                            size: 22,
                            iconSize: 9.5
                        ) {
                            store.copyHistoryText(item)
                        }
                        IconActionButton(
                            symbol: "trash",
                            help: "Delete entry",
                            size: 22,
                            iconSize: 9.5
                        ) {
                            store.deleteHistoryItem(item.id)
                        }
                    }
                    .padding(.vertical, 3)
                    if item.id != store.history.last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
        .panelCard()
    }

    private func historyMeta(_ item: DictationHistoryItem) -> String {
        let df = DateFormatter()
        df.dateStyle = .none
        df.timeStyle = .short
        let time = df.string(from: item.timestamp)
        let dur = String(format: "%.1fs", item.durationSeconds)
        if let lang = item.language, !lang.isEmpty {
            return "\(time) · \(dur) · \(lang.uppercased())"
        }
        return "\(time) · \(dur)"
    }
}
