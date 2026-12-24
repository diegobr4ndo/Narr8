import SwiftUI

struct ChatGPTVoiceEntry: View {
    let model: ReaderModel

    var body: some View {
        SheetCard {
            HStack(spacing: 13) {
                Image(systemName: SectionID.voices.symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.lagoon)
                    .frame(width: 40, height: 40)
                    .background(Color.seaGlass, in: Circle())
                OptionLine("ChatGPT speech", "Read aloud with Sound on your paid ChatGPT plan. No API key required.") {
                    if model.settings.provider == .chatGPT && model.chatGPTVoice.connected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green).accessibilityLabel("Connected")
                    }
                    Button(model.settings.provider == .chatGPT ? "Manage voices" : "Use ChatGPT") {
                        model.settings.provider = .chatGPT
                        model.section = .voices
                    }.buttonStyle(SolidStyle())
                }
            }
        }
    }
}

struct ChatGPTVoiceControls: View {
    @Bindable var model: ReaderModel
    private var account: ChatGPTVoiceAccount { model.chatGPTVoice }
    private var status: String {
        if !account.status.isEmpty { return account.status }
        if account.busy { return "Checking ChatGPT…" }
        return account.connected ? "Connected to Sound" : "Sign in to use Sound."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if account.busy {
                    ProgressView().controlSize(.small)
                } else if account.connected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Text(status)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if account.busy {
                    Button("Cancel") { account.cancel() }
                } else {
                    Button(account.connected ? "Refresh voices" : "Retry") {
                        Task { await account.refresh() }
                    }
                    if !account.connected {
                        Button("Sign in with ChatGPT") {
                            Task {
                                await account.signIn()
                                if account.connected && model.section == .voices { model.showMain() }
                            }
                        }.buttonStyle(SolidStyle())
                    }
                }
            }
            Toggle("Correct misread sections", isOn: $model.settings.repairSpeech)
                .toggleStyle(.switch)
                .disabled(model.state.busy)
            Text("Narr8 checks for large pitch changes and compares English recordings with your text when an on-device speech model is installed. Corrections request one new take per flagged section. All takes count toward your ChatGPT plan.")
            Text("ChatGPT receives the passage you read. Sound may save text and audio in your history.")
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.muted)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            if !account.connected && !account.busy { await account.refresh() }
        }
    }
}
