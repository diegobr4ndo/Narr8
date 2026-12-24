import AppKit
import SwiftUI

struct ReaderView: View {
    @Bindable var model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Overline(model.document?.source ?? (model.state.busy ? model.settings.readingMode.rawValue : "Read your own text"))
                Spacer()
                Button {
                    model.section = .voices
                } label: {
                    Label(model.document == nil ? model.settings.voiceName : model.currentVoice,
                          systemImage: SectionID.voices.symbol).lineLimit(1)
                }.buttonStyle(.plain)
            }
            if let document = model.document {
                SheetCard {
                    VStack(alignment: .leading, spacing: 16) {
                        ReadingPassage(text: document.text, word: model.settings.highlight ? model.word : nil)
                            .frame(height: 300)
                        PlaybackTrack(model: model).foregroundStyle(Color.lagoon)
                        HStack(spacing: 15) {
                            playbackButton
                            if !model.state.busy {
                                Button("Stop and clear", action: model.stop).buttonStyle(.plain)
                                    .help("Discard this recording and return to your draft.")
                            }
                            Spacer()
                            if model.state != .loading {
                                Text(model.playbackStatus).foregroundStyle(Color.muted)
                            }
                            Toggle("Highlight", isOn: $model.settings.highlight).toggleStyle(.switch)
                        }
                    }
                }
            } else if model.state.busy {
                SheetCard {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(model.playbackStatus)
                        Spacer()
                        playbackButton
                    }
                }
            } else {
                SheetCard {
                    VStack(alignment: .leading, spacing: 16) {
                        TextEditor(text: $model.editor)
                            .accessibilityLabel("Text to read aloud")
                            .font(.system(size: 17)).scrollContentBackground(.hidden)
                            .frame(height: 300)
                            .overlay(alignment: .topLeading) {
                                if model.editor.isEmpty {
                                    Text("Paste or type something to read aloud…")
                                        .font(.system(size: 17)).foregroundStyle(Color.muted)
                                        .padding(.leading, 5).allowsHitTesting(false)
                                }
                            }
                        Divider()
                        HStack(spacing: 16) {
                            Button { model.readText(model.editor) } label: { Label("Read aloud", systemImage: "play.fill") }
                                .buttonStyle(SolidStyle())
                                .disabled(model.editor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("Clear") { model.editor = "" }.buttonStyle(.plain).disabled(model.editor.isEmpty)
                            Spacer()
                            let count = model.editor.split(whereSeparator: \.isWhitespace).count
                            Text(count == 1 ? "1 word" : "\(count.formatted()) words")
                                .foregroundStyle(Color.muted)
                        }
                    }
                }
            }
            if case let .failed(message) = model.state {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            SpeedControl(model: model)
            if let note {
                Text(note).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var playbackButton: some View {
        Button(action: model.state.busy ? model.stop : model.togglePlayback) {
            switch model.state {
            case .playing: Label("Pause", systemImage: "pause.fill")
            case .paused: Label("Resume", systemImage: "play.fill")
            case .finished: Label("Replay", systemImage: "arrow.counterclockwise")
            default: Label("Cancel", systemImage: "xmark")
            }
        }.buttonStyle(SolidStyle())
    }

    private var note: String? {
        if model.state == .loading {
            return "Playback starts when the entire recording is ready. Longer passages take more time."
        }
        if model.document != nil {
            return "Seeking and replaying use the same recording until you clear it."
        }
        if model.state.busy { return nil }
        if model.settings.provider == .system {
            return "Narr8 prepares the entire recording on your Mac before playback."
        }
        return "Read aloud sends the full text to \(model.settings.provider.title) before playback. Usage limits or charges may apply."
    }
}

/// Keep one selectable text layout in the same UTF-16 coordinate space as
/// playback. Repeated lines and wrapped paragraphs have distinct word ranges.
private struct ReadingPassage: NSViewRepresentable {
    let text: String
    let word: NSRange?

    final class Coordinator {
        var text = ""
        var marked: NSRange?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.drawsBackground = false
            view.textContainer?.lineFragmentPadding = 0
            view.textContainerInset = NSSize(width: 1, height: 3)
            view.setAccessibilityLabel("Reading passage")
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView,
              let layout = view.layoutManager, let storage = view.textStorage else { return }
        let state = context.coordinator
        let replaced = state.text != text
        if replaced {
            state.text = text
            state.marked = nil
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 5
            storage.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor(Color.ink),
                .paragraphStyle: paragraph
            ]))
            view.scrollToBeginningOfDocument(nil)
        }
        let range = word.flatMap { value -> NSRange? in
            guard value.length > 0, value.location >= 0, value.location < storage.length,
                  value.length <= storage.length - value.location else { return nil }
            return (text as NSString).rangeOfComposedCharacterSequences(for: value)
        }
        guard range != state.marked else { return }
        if let old = state.marked {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old)
        }
        state.marked = range
        guard let range else { return }
        layout.addTemporaryAttributes([
            .backgroundColor: NSColor(srgbRed: 1, green: 0.83, blue: 0.27, alpha: 1),
            .foregroundColor: NSColor.black
        ], forCharacterRange: range)
        if replaced {
            // Opening Reader mid-sentence can precede SwiftUI's first layout.
            // Wait until the text has wrapped to its actual viewport width.
            DispatchQueue.main.async { [weak view, weak state] in
                guard state?.marked == range else { return }
                view?.scrollRangeToVisible(range)
            }
        } else {
            view.scrollRangeToVisible(range)
        }
    }
}

struct SpeedControl: View {
    @Bindable var model: ReaderModel
    var body: some View {
        OptionLine("Reading speed", "Adjust playback from 0.5× to 2×.") {
            HStack(spacing: 12) {
                Slider(value: $model.settings.speed, in: 0.5...2, step: 0.05).frame(width: 166)
                    .accessibilityLabel("Reading speed")
                Text(model.settings.speed.speedLabel).monospacedDigit().frame(width: 48, alignment: .trailing)
            }
        }
    }
}

struct PreferencesView: View {
    @Bindable var model: ReaderModel
    @State private var reset = false
    @State private var permissions: MacPermissions?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            TabLine(labels: ["General", "Permissions & privacy"], active: $model.settingsTab)
            if model.settingsTab == 0 {
                SheetCard {
                    VStack(alignment: .leading, spacing: 18) {
                        OptionLine("Appearance") {
                            Picker("Appearance", selection: $model.settings.theme) {
                                ForEach(Theme.allCases, id: \.self) { Text($0.rawValue) }
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 246)
                        }
                        Divider()
                        SpeedControl(model: model)
                        Divider()
                        OptionLine("Highlight text", "Follow the current word in the text or in a floating caption when its position is unavailable.") {
                            Toggle("Highlight text", isOn: $model.settings.highlight).labelsHidden()
                        }
                        Divider()
                        OptionLine("Compact player", "Hover over the Narr8 logo to reveal the controls.") {
                            Toggle("Compact player", isOn: $model.settings.compact).labelsHidden()
                        }
                    }
                    .toggleStyle(.switch)
                }
                Overline("Global shortcuts")
                SheetCard { ShortcutPicker(shortcut: model.shortcut) }
            } else {
                SheetCard {
                    VStack(spacing: 18) {
                        OptionLine("Reading mode", model.settings.readingMode.detail) {
                            ReadingModePicker(mode: $model.settings.readingMode).frame(width: 165)
                        }
                        Divider()
                        OptionLine("Accessibility", "Read selected text and find word positions in supported apps.") {
                            permissionControl(.accessibility)
                        }
                        Divider()
                        OptionLine("Screen recording", "Automatic mode recognizes text in a single snapshot of the active window.") {
                            permissionControl(.screenRecording)
                        }
                        if let permissions, !permissions.accessibility || !permissions.screenRecording {
                            Divider()
                            OptionLine("Already enabled in macOS?", "An older copy may still be listed. Remove its entry for the missing permission, add this copy of Narr8, then quit and reopen the app.") {
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                }
                            }
                        }
                    }
                }
                .onAppear(perform: refreshPermissions)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    refreshPermissions()
                }
                .task {
                    // Keep the indicators current when both windows are visible side by side.
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        if NSApp.windows.contains(where: { $0.canBecomeMain && $0.occlusionState.contains(.visible) }) {
                            refreshPermissions()
                        }
                    }
                }
                SheetCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Where your text goes").font(.headline)
                        Text(privacyText).foregroundStyle(Color.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        Divider()
                        OptionLine("Listening statistics", "Remove daily totals and streaks from this Mac.") {
                            Button("Reset statistics…") { reset = true }
                        }
                    }
                }
                .alert("Reset listening statistics?", isPresented: $reset) {
                    Button("Reset", role: .destructive) { model.usage.reset() }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("Your daily totals and streaks will be deleted permanently.") }
            }
        }
    }

    private func refreshPermissions() {
        let current = MacPermissions.current()
        if current != permissions { permissions = current }
    }

    private var privacyText: String {
        var detail = "Selected Text reads only your selection. "
        if model.settings.readingMode == .automatic {
            detail = "The active window image stays on this Mac. "
            detail += model.settings.focus == .off ? "Narr8 finds the main text locally. " :
                "Focus sends recognized lines to \(model.settings.focus.title) to find the main text. "
        }
        detail += model.settings.provider == .system ? "Speech runs on this Mac. " :
            "Text for speech goes to \(model.settings.provider.title). "
        if model.settings.provider == .chatGPT {
            detail += "Sound may save text and audio in your ChatGPT history. "
        }
        return detail + "Narr8 stores rendered audio in temporary files until you clear or replace the reading, or quit."
    }

    private func permissionControl(_ kind: MacPermissions.Kind) -> some View {
        HStack(spacing: 12) {
            if let permissions {
                if permissions.allows(kind) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color(nsColor: .systemGreen))
                        Text("Allowed").fontWeight(.medium)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(kind.name) allowed")
                } else {
                    Text("No access")
                        .foregroundStyle(Color.muted)
                        .accessibilityLabel("\(kind.name) not granted")
                }
            }
            Button("Open Settings") {
                kind.openSettings()
                refreshPermissions()
            }
            .accessibilityLabel("Open \(kind.name) settings")
        }
        .fixedSize()
    }
}
