import AppKit
import Observation
import SwiftUI

enum Theme: String, Codable, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum FocusMode: String, Codable, CaseIterable {
    case off = "Off", chatGPT = "ChatGPT", claude = "Claude"

    var title: String { self == .off ? "On Mac" : rawValue }
}

enum ReadingMode: String, CaseIterable {
    case automatic = "Automatic"
    case selectedText = "Selected Text"

    var compactTitle: String { self == .automatic ? "Auto" : "Selected" }
    var symbol: String { self == .automatic ? "text.viewfinder" : "character.cursor.ibeam" }
    var buttonTitle: String { self == .automatic ? "Read screen" : "Read selection" }
    var action: String { self == .automatic ? "Read main text in active window" : "Read selected text" }
    var detail: String {
        switch self {
        case .automatic: "Find the main passage in the active window and skip menus and sidebars."
        case .selectedText: "Read only the text you highlight. No screenshot is taken."
        }
    }
}

struct ReadingModePicker: View {
    @Binding var mode: ReadingMode

    var body: some View {
        Picker("Reading mode", selection: $mode) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                Label(choice.rawValue, systemImage: choice.symbol).tag(choice)
            }
        }
        .labelsHidden()
    }
}

struct VoiceSettings: Codable, Equatable {
    var id: String
    var model: String
    var baseURL = ""
    var name: String = ""
}

struct ReaderSettings: Codable {
    var theme = Theme.system
    var providerID = "system"
    var speed = 1.0 {
        didSet { speed = Self.playbackRate(speed) }
    }
    var highlight = true
    var repairSpeech = true
    var selectionOnly = false
    var compact = true
    var focus = FocusMode.off
    var gptModel = ""
    var claudeModel = FocusService.defaultClaudeModel
    var options: [String: VoiceSettings] = [:]

    // Retain the existing preference so upgrades keep the user's capture scope.
    var readingMode: ReadingMode {
        get { selectionOnly ? .selectedText : .automatic }
        set { selectionOnly = newValue == .selectedText }
    }

    var provider: SpeechProvider {
        get { SpeechProvider(rawValue: providerID) ?? .system }
        set { providerID = newValue.rawValue }
    }

    var voice: VoiceSettings {
        get { options[providerID] ?? VoiceSettings(id: provider.defaultVoice, model: provider.defaultModel) }
        set { options[providerID] = newValue }
    }

    var voiceName: String {
        if !voice.name.isEmpty { return voice.name }
        if voice.id.isEmpty { return "Default voice" }
        if provider == .elevenLabs, let option = provider.voices.first(where: { $0.id == voice.id }) {
            return option.name
        }
        return voice.id.capitalized
    }

    private static func playbackRate(_ value: Double) -> Double {
        value.isFinite ? min(2, max(0.5, value)) : 1
    }

    static func load(from defaults: UserDefaults = .standard) -> ReaderSettings {
        guard let data = defaults.data(forKey: "readerSettings"),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: "readerSettings")
    }
}

// Decode fields independently. A new preference or missing voice label in an
// older build must never reset the chosen voice or selection-only setting.
extension ReaderSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        theme = (try? values.decode(Theme.self, forKey: .theme)) ?? theme
        providerID = (try? values.decode(String.self, forKey: .providerID)) ?? providerID
        speed = Self.playbackRate((try? values.decode(Double.self, forKey: .speed)) ?? speed)
        highlight = (try? values.decode(Bool.self, forKey: .highlight)) ?? highlight
        repairSpeech = (try? values.decode(Bool.self, forKey: .repairSpeech)) ?? repairSpeech
        selectionOnly = (try? values.decode(Bool.self, forKey: .selectionOnly)) ?? selectionOnly
        compact = (try? values.decode(Bool.self, forKey: .compact)) ?? compact
        focus = (try? values.decode(FocusMode.self, forKey: .focus)) ?? focus
        gptModel = (try? values.decode(String.self, forKey: .gptModel)) ?? gptModel
        claudeModel = (try? values.decode(String.self, forKey: .claudeModel)) ?? claudeModel
        if let voices = try? values.nestedContainer(keyedBy: VoiceKey.self, forKey: .options) {
            for key in voices.allKeys {
                options[key.stringValue] = try? voices.decode(VoiceSettings.self, forKey: key)
            }
        }
    }

    private struct VoiceKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

extension VoiceSettings {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        model = (try? values.decode(String.self, forKey: .model)) ?? ""
        baseURL = (try? values.decode(String.self, forKey: .baseURL)) ?? ""
        name = (try? values.decode(String.self, forKey: .name)) ?? ""
    }
}

enum SectionID: String, CaseIterable {
    case insights = "Insights", reader = "Reader", voices = "Voices", accounts = "Connections", settings = "Settings"

    var symbol: String {
        switch self {
        case .insights: "chart.bar.xaxis"
        case .reader: "text.viewfinder"
        case .voices: "speaker.wave.2"
        case .accounts: "square.stack.3d.up"
        case .settings: "gearshape"
        }
    }
}
