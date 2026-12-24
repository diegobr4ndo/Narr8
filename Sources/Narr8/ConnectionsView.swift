import SwiftUI

struct ConnectionsView: View {
    @Bindable var model: ReaderModel
    @State private var error = ""
    @State private var choices: [VoiceOption] = []
    @State private var loading = false
    @State private var refreshID = UUID()
    private var account: ChatGPTAccount { model.account }

    private struct ModelRequest: Equatable {
        let accountID: String?
        let refreshID: UUID
    }

    private var modelRequest: ModelRequest {
        ModelRequest(accountID: account.connected ? account.activeID : nil, refreshID: refreshID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            ChatGPTVoiceEntry(model: model)
            TabLine(labels: ["Focus", "Voice APIs"], active: $model.connectionTab)
            if model.connectionTab == 0 {
                OptionLine("Find the main text", "In Automatic mode, choose how Narr8 identifies the article. Cloud models receive recognized text from the active window.") {
                    Picker("Focus", selection: $model.settings.focus) {
                        ForEach(FocusMode.allCases, id: \.self) { Text($0.title) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 246)
                    .disabled(account.busy)
                    .onChange(of: model.settings.focus) { _, mode in
                        if mode == .chatGPT && !account.connected {
                            perform { try await account.signIn() }
                        }
                    }
                }
                chatGPTCard
                SheetCard {
                    VStack(spacing: 15) {
                        OptionLine("Claude", "Use a Claude API key to select text. Claude subscriptions don’t cover third-party narration.") {
                            Link("Get API key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                        }
                        KeyEntry(model: model, provider: nil)
                        OptionLine("Model") {
                            TextField(FocusService.defaultClaudeModel, text: $model.settings.claudeModel)
                                .textFieldStyle(.roundedBorder).frame(width: 245)
                        }
                    }
                }
                Text("Selected Text always reads your exact selection. Pick your speaking voice in Voices.")
                    .font(.system(size: 12)).foregroundStyle(Color.muted)
            } else {
                Text("API keys stay in your Mac’s Keychain. Each provider bills its own speech usage.")
                    .foregroundStyle(Color.muted)
                ForEach([SpeechProvider.openAI, .elevenLabs, .gemini, .custom]) { provider in
                    SheetCard {
                        VStack(alignment: .leading, spacing: 13) {
                            OptionLine(provider.title, provider.info) {
                                if let url = provider.keyURL {
                                    Link("Get API key", destination: url)
                                }
                            }
                            KeyEntry(model: model, provider: provider)
                        }
                    }
                }
            }
        }
    }

    private var chatGPTCard: some View {
        SheetCard {
            VStack(alignment: .leading, spacing: 15) {
                OptionLine("ChatGPT for Focus", account.connected ? account.email ?? "Connected" :
                            "Sign in here only if you want ChatGPT to choose which lines to read.") {
                    if account.busy {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { account.cancelSignIn() }
                    } else if account.connected {
                        Button("Sign out") { perform { try await account.signOut() } }
                    } else {
                        Button("Continue with ChatGPT") { perform { try await account.signIn() } }
                            .buttonStyle(SolidStyle())
                    }
                }
                if !account.profiles.isEmpty {
                    HStack {
                        Picker("Account", selection: Binding(get: { account.activeID ?? "" }, set: { id in
                            do { try account.select(id: id) } catch { self.error = error.localizedDescription }
                        })) {
                            ForEach(account.profiles) { Text($0.label).tag($0.id) }
                        }.frame(maxWidth: 325)
                        Spacer()
                        Button("Add account") { perform { try await account.addAccount() } }
                    }.disabled(account.busy)
                }
                if account.connected {
                    Divider()
                    OptionLine(model.settings.focus == .chatGPT ? "ChatGPT for Automatic mode" : "Connected for Focus") {
                        Link("Manage usage", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                    }
                    HStack {
                        Picker("Model", selection: $model.settings.gptModel) {
                            Text("Automatic").tag("")
                            ForEach(choices) { Text($0.name).tag($0.id) }
                            if !model.settings.gptModel.isEmpty && !choices.contains(where: { $0.id == model.settings.gptModel }) {
                                Text(model.settings.gptModel).tag(model.settings.gptModel)
                            }
                        }.frame(maxWidth: 340)
                        Spacer()
                        Button(loading ? "Loading…" : "Refresh models") { refreshID = UUID() }
                            .disabled(loading || account.busy)
                    }
                }
                if !error.isEmpty {
                    Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: modelRequest) {
            let request = modelRequest
            guard !Task.isCancelled else { return }
            choices = []
            loading = false
            if request.accountID != nil { await loadModels(for: request) }
        }
        .onChange(of: account.activeID) { _, _ in model.settings.gptModel = "" }
        .onChange(of: account.connected) { _, connected in
            if !connected && model.settings.focus == .chatGPT { model.settings.focus = .off }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        error = ""
        Task {
            do { try await action() }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
            if model.settings.focus == .chatGPT && !account.connected {
                model.settings.focus = .off
            }
            model.showMain()
        }
    }

    private func loadModels(for request: ModelRequest) async {
        error = ""
        loading = true
        defer { if request == modelRequest { loading = false } }
        do {
            let token = try await account.accessToken()
            guard !Task.isCancelled, request == modelRequest else { return }
            let models = try await FocusService.models(token: token)
            guard !Task.isCancelled, request == modelRequest else { return }
            choices = models
        } catch {
            if !Task.isCancelled, request == modelRequest { self.error = error.localizedDescription }
        }
    }
}

private struct KeyEntry: View {
    let model: ReaderModel
    let provider: SpeechProvider?
    @State private var draft = ""
    @State private var server = ""
    @State private var saved = false
    @State private var message = ""

    private var savedServer: String {
        model.settings.options[SpeechProvider.custom.id]?.baseURL ?? ""
    }

    private var serverAddress: String {
        server.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canChooseVoice: Bool {
        guard draft.isEmpty else { return false }
        guard provider == .custom else { return saved }
        return !savedServer.isEmpty && savedServer == serverAddress &&
            (try? SpeechService.customEndpoint(savedServer)) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if provider == .custom {
                TextField("Base URL, e.g. http://localhost:8880/v1", text: $server)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                SecureField(saved ? "Key saved · enter a new key to replace" : provider == .custom ? "Optional API key" : "API key", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button("Save") { save(remove: false) }
                    .disabled(provider == .custom ? serverAddress.isEmpty :
                                draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if saved {
                    Button("Remove key") { save(remove: true) }
                } else if provider == .custom && !savedServer.isEmpty {
                    Button("Forget server") {
                        if model.settings.provider == .custom { model.settings.provider = .system }
                        model.settings.options[SpeechProvider.custom.id]?.baseURL = ""
                        draft = ""
                        server = ""
                        message = "Server removed."
                    }
                }
                if let provider, canChooseVoice {
                    Button("Choose voice") {
                        model.settings.provider = provider
                        model.section = .voices
                    }
                }
            }
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(Color.muted) }
        }
        .onAppear {
            saved = provider.map { SpeechService.hasKey($0) } ?? FocusService.hasClaudeKey
            if provider == .custom { server = savedServer }
        }
    }

    private func save(remove: Bool) {
        do {
            let key = remove ? "" : draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if let provider {
                if provider == .custom && !remove {
                    _ = try SpeechService.customEndpoint(server)
                    if saved && key.isEmpty {
                        message = "Enter the key again to bind it to this address, or remove the existing key."
                        return
                    }
                    try SpeechService.saveKey(key, for: provider, baseURL: server)
                    var options = model.settings.options[provider.id] ??
                        VoiceSettings(id: provider.defaultVoice, model: provider.defaultModel)
                    options.baseURL = serverAddress
                    model.settings.options[provider.id] = options
                    server = options.baseURL
                } else {
                    try SpeechService.saveKey(key, for: provider)
                }
                if remove && model.settings.provider == provider { model.settings.provider = .system }
            } else {
                try FocusService.saveClaudeKey(key)
                if remove && model.settings.focus == .claude { model.settings.focus = .off }
            }
            saved = !key.isEmpty
            draft = ""
            message = remove ? "Key removed." : saved ? "Saved in Keychain." : "Server saved."
        } catch { message = error.localizedDescription }
    }
}

private extension SpeechProvider {
    var info: String {
        switch self {
        case .openAI: "Realtime speech requires API access billed separately from ChatGPT."
        case .elevenLabs: "Select a built-in voice or load your own voice library."
        case .gemini: "Generate speech with a Gemini API key."
        case .custom: "Enter the base URL for a compatible /audio/speech server. HTTP works on localhost."
        case .system, .chatGPT: ""
        }
    }

    var keyURL: URL? {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .elevenLabs: URL(string: "https://elevenlabs.io/app/developers/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        default: nil
        }
    }
}
