import SwiftUI

struct VoicesView: View {
    @Bindable var model: ReaderModel
    @State private var voices: [VoiceOption] = []
    @State private var search = ""
    @State private var message = ""
    @State private var fetching = false

    private var provider: SpeechProvider { model.settings.provider }
    private var missingVoice: Bool {
        let id = model.settings.voice.id
        return provider == .chatGPT && model.chatGPTVoice.connected && !id.isEmpty &&
            !model.chatGPTVoice.voices.contains { $0.id == id }
    }

    private var filtered: [VoiceOption] {
        let catalog = provider == .chatGPT ? model.chatGPTVoice.voices : voices
        guard !search.isEmpty else { return catalog }
        return catalog.filter { voice in
            voice.name.localizedCaseInsensitiveContains(search) ||
            (provider == .chatGPT && model.chatGPTVoice.description(for: voice.id).localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            OptionLine("Voice provider", "Choose a Mac voice, your ChatGPT subscription or a speech API.") {
                Picker("Provider", selection: $model.settings.provider) {
                    ForEach(SpeechProvider.allCases) { option in
                        Text(option == .chatGPT ? "ChatGPT · Subscription" : option == .openAI ? "OpenAI · API key" : option.title)
                            .tag(option)
                    }
                }.labelsHidden().frame(width: 222)
            }
            if provider != .chatGPT { ChatGPTVoiceEntry(model: model) }
            SheetCard {
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 15) {
                        PlaybackMark(level: model.meter, playing: model.preview && model.state == .playing,
                                     loading: model.preview && model.state.busy)
                            .frame(width: 76, height: 40).background(.black, in: Capsule())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.preview ? model.currentVoice : model.settings.voiceName)
                                .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(provider == .system ? "On this Mac" : "AI-generated voice · \(provider.title)")
                                .foregroundStyle(Color.muted).font(.system(size: 12))
                        }
                        Spacer()
                        previewControl
                    }
                    if model.preview && model.document != nil {
                        PlaybackTrack(model: model).foregroundStyle(Color.lagoon)
                    }
                    if case let .failed(reason) = model.state, model.speechError, model.currentProvider == provider {
                        Text(reason).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    if provider == .chatGPT {
                        Divider()
                        ChatGPTVoiceControls(model: model)
                        if missingVoice {
                            Text("Your saved voice is missing from this catalog. Refresh voices or select a different voice.")
                                .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if provider != .system {
                        Divider()
                        OptionLine("Speech model") {
                            TextField(provider.defaultModel, text: $model.settings.voice.model)
                                .textFieldStyle(.roundedBorder).frame(width: 270)
                            Button("Reset") { model.settings.voice.model = provider.defaultModel }
                        }
                        if provider == .custom {
                            OptionLine("Voice ID") {
                                TextField("Voice ID", text: $model.settings.voice.id)
                                    .textFieldStyle(.roundedBorder).frame(width: 270)
                                Button("Server…") { connect() }
                            }
                        }
                        Text("Reading sends the passage to \(provider.title) and may incur API charges.").foregroundStyle(Color.muted)
                    }
                    if provider != .system {
                        OptionLine("Reading mode", model.settings.readingMode.detail) {
                            ReadingModePicker(mode: $model.settings.readingMode).frame(width: 165)
                        }
                    }
                }
            }
            if provider != .custom && (provider != .chatGPT || !model.chatGPTVoice.voices.isEmpty) {
                HStack(spacing: 12) {
                    Overline("Available voices")
                    Spacer()
                    if provider == .elevenLabs {
                        Button(fetching ? "Loading…" : "Load my voices") { loadElevenLabs() }.disabled(fetching)
                    }
                    TextField(provider == .chatGPT ? "Search name or style" : "Search voices", text: $search)
                        .textFieldStyle(.roundedBorder).frame(width: 185)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
                let results = filtered
                if results.isEmpty && !search.isEmpty {
                    Text("No voices match this search.").foregroundStyle(Color.muted)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 218), spacing: 12)], spacing: 12) {
                    ForEach(results) { voice in voiceButton(voice) }
                }
            }
        }
        .task(id: provider) {
            search = ""
            message = ""
            voices = provider.voices
        }
        .onChange(of: provider == .chatGPT && model.state == .idle ? model.chatGPTVoice.voices.first : nil,
                  initial: true) { _, first in
            guard let first, provider == .chatGPT, model.settings.voice.id.isEmpty else { return }
            model.settings.voice = VoiceSettings(id: first.id, model: provider.defaultModel, name: first.name)
        }
    }

    @ViewBuilder private var previewControl: some View {
        if model.preview && model.document != nil {
            if !model.state.busy {
                Button(action: model.togglePlayback) {
                    switch model.state {
                    case .playing: Label("Pause", systemImage: "pause.fill")
                    case .finished: Label("Replay", systemImage: "arrow.counterclockwise")
                    default: Label("Resume", systemImage: "play.fill")
                    }
                }.buttonStyle(SolidStyle())
            }
            Button { model.stop() } label: {
                Label(model.state.busy ? "Cancel" : "Clear", systemImage: model.state.busy ? "xmark" : "stop.fill")
            }.buttonStyle(SolidStyle(secondary: true))
        } else if provider != .system && provider != .chatGPT && !SpeechService.hasKey(provider) &&
                    (provider != .custom || model.settings.voice.baseURL.isEmpty) {
            Button("Connect provider") { connect() }.buttonStyle(SolidStyle())
        } else {
            let unavailable = missingVoice || provider == .chatGPT && (model.chatGPTVoice.busy || !model.chatGPTVoice.connected)
            Button {
                let sample = provider == .chatGPT
                    ? "The morning sun warmed the kitchen as I poured my first coffee."
                    : "Here’s how I sound in Narr8. You can change the reading speed anytime."
                model.readText(sample, preview: true)
            } label: {
                Label("Preview", systemImage: "play.fill")
            }.buttonStyle(SolidStyle()).disabled(unavailable).opacity(unavailable ? 0.5 : 1)
        }
    }

    private func voiceButton(_ voice: VoiceOption) -> some View {
        let selected = voice.id == model.settings.voice.id
        let detail = provider == .chatGPT ? model.chatGPTVoice.description(for: voice.id) : ""
        return Button {
            var choice = model.settings.voice
            choice.id = voice.id
            choice.name = voice.name
            model.settings.voice = choice
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.lagoon : Color.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.name).lineLimit(detail.isEmpty ? 2 : 1)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(2)
                    }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13).frame(height: provider == .chatGPT ? 66 : 52)
            .background(selected ? Color.seaGlass : Color.warm, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .help(detail.isEmpty ? voice.name : "\(voice.name) · \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func connect() {
        model.connectionTab = 1
        model.section = .accounts
    }

    private func loadElevenLabs() {
        fetching = true
        message = ""
        Task {
            defer { fetching = false }
            do {
                let list = try await SpeechService.elevenLabsVoices()
                guard provider == .elevenLabs else { return }
                voices = list + voices.filter { option in !list.contains(where: { $0.id == option.id }) }
            } catch {
                if provider == .elevenLabs { message = error.localizedDescription }
            }
        }
    }
}
