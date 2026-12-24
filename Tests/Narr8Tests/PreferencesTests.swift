import XCTest
@testable import Narr8

final class PreferencesTests: XCTestCase {
    func testReadingModeAndAppearancePersistTogether() throws {
        let suite = "Narr8.preferences.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = ReaderSettings()
        for theme in Theme.allCases {
            for mode in ReadingMode.allCases {
                settings.theme = theme
                settings.readingMode = mode
                settings.highlight = false
                settings.speed = 1.25
                settings.save(to: defaults)
                let restored = ReaderSettings.load(from: defaults)
                XCTAssertEqual(restored.theme, theme)
                XCTAssertEqual(restored.readingMode, mode)
                XCTAssertFalse(restored.highlight)
                XCTAssertEqual(restored.speed, 1.25)
            }
        }
    }

    func testPartialLegacySettingsKeepScopeAndVoice() throws {
        let legacy = """
        {"selectionOnly":true, "theme":"Dark", "providerID":"chatGPT",
         "speed":"broken", "options":{"chatGPT":{"id":"voice_vc_old","model":"Sound"},"custom":false}}
        """
        let settings = try JSONDecoder().decode(ReaderSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(settings.readingMode, .selectedText)
        XCTAssertEqual(settings.theme, .dark)
        XCTAssertEqual(settings.provider, .chatGPT)
        XCTAssertEqual(settings.voice.id, "voice_vc_old")
        XCTAssertEqual(settings.voice.model, "Sound")
        XCTAssertNil(settings.options["custom"])
        XCTAssertEqual(settings.speed, 1)
        XCTAssertEqual(settings.focus, .off)
    }

    func testRatesMatchThePlaybackEngine() throws {
        for (rate, expected) in [(-1.0, 0.5), (0.75, 0.75), (3.0, 2.0)] {
            let data = Data("{\"speed\":\(rate)}".utf8)
            var settings = try JSONDecoder().decode(ReaderSettings.self, from: data)
            XCTAssertEqual(settings.speed, expected)
            settings.speed = .nan
            XCTAssertEqual(settings.speed, 1)
            settings.speed = .infinity
            XCTAssertEqual(settings.speed, 1)
            settings.speed = rate
            XCTAssertEqual(settings.speed, expected)
            XCTAssertNoThrow(try JSONEncoder().encode(settings))
        }
    }
}
