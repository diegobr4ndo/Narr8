import Foundation
import Observation

/// Sound runs under the ChatGPT account in Codex. Narr8 owns neither the
/// session nor the user's private voice library.
@MainActor @Observable
final class ChatGPTVoiceAccount {
    private(set) var connected = false
    private(set) var busy = false
    private(set) var status = ""
    private(set) var voices: [VoiceOption] = []
    private var profiles: [String: String] = [:]
    @ObservationIgnored private var operation: Task<Void, Never>?

    func description(for id: String) -> String { profiles[id] ?? "" }

    func refresh() async { await load(signIn: false) }
    func signIn() async { await load(signIn: true) }
    func cancel() { operation?.cancel() }

    private func load(signIn: Bool) async {
        guard !busy else { return }
        busy = true
        connected = false
        status = signIn ? "Finish signing in through Codex…" : "Checking ChatGPT…"
        let job = Task {
            do {
                if signIn {
                    try await CodexLogin.signIn()
                    status = "Loading ChatGPT voices…"
                }
                let catalog = try await SoundCatalog.load()
                try Task.checkCancellation()
                voices = catalog.voices
                profiles = catalog.profiles
                connected = true
                status = "Connected through Codex · \(voices.count) \(voices.count == 1 ? "voice" : "voices")"
            } catch {
                // A sign-in change or failed refresh invalidates the available
                // catalog, never the user's saved choice.
                voices = []
                profiles = [:]
                status = Task.isCancelled ? "Connection check cancelled." : error.localizedDescription
            }
        }
        operation = job
        await job.value
        operation = nil
        busy = false
    }
}

struct SoundCatalog {
    let voices: [VoiceOption]
    let profiles: [String: String]

    static func load() async throws -> Self {
        let result = try await CodexTransport.call("sound.list_voices", arguments: ["source": "voicecaster"])
        return try Self(result)
    }

    init(_ result: ChatGPTSound.Object) throws {
        let issue = ChatGPTSound.Issue("Couldn’t load voices. Check that Sound is enabled for your ChatGPT account in Codex.")
        let catalog = ChatGPTSound.metadata(result)
        guard result["isError"] as? Bool != true,
              catalog["source"] as? String == "voicecaster",
              let entries = catalog["voices"] as? [ChatGPTSound.Object],
              !entries.isEmpty, entries.count == catalog["total"] as? Int,
              catalog["next_after"] == nil || catalog["next_after"] is NSNull else { throw issue }

        // The catalog gives descriptions, not display names. Short labels for
        // narrators help distinguish similar profiles without bundling IDs.
        let narrators = [
            ("Native English, General American. Man, mid-50s. Former wire walker", "Warm narrator"),
            ("A woman in her late 40s with a low, warm alto", "Soft alto"),
            ("A veteran field naturalist", "Field guide"),
            ("Atlanta midnight radio host", "Midnight radio"),
            ("Eva is a", "Eva · Podcast host"),
            ("Miles is a", "Miles · Teacher"),
            ("Kaleo is a", "Kaleo · Low and warm"),
            ("A bright, brisk middle-aged voice", "South London"),
            ("A Memphis church musician", "Memphis bass")
        ]
        var profiles = [String: String]()
        var options = [(Int, VoiceOption)]()
        var seen = Set<Int>()
        for (position, entry) in entries.enumerated() {
            guard let id = entry["voice_id"] as? String, ChatGPTSound.isVoiceID(id), profiles[id] == nil,
                  let profile = entry["description"] as? String else { throw issue }
            profiles[id] = String(profile.prefix(1_024))
            if let rank = narrators.firstIndex(where: { profile.hasPrefix($0.0) }), seen.insert(rank).inserted {
                options.append((rank, VoiceOption(id: id, name: narrators[rank].1)))
            } else {
                let number = String(format: "%03d", position + 1)
                options.append((narrators.count + position, VoiceOption(id: id, name: "Voice " + number)))
            }
        }
        self.profiles = profiles
        voices = options.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
