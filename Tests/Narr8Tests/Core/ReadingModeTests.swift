import XCTest
@testable import Narr8

final class ReadingModeTests: XCTestCase {
    func testReadingModeKeepsExistingPreferenceAndSurvivesRelaunch() throws {
        var settings = ReaderSettings()
        XCTAssertEqual(settings.readingMode, .automatic)
        settings.selectionOnly = true
        XCTAssertEqual(settings.readingMode, .selectedText)
        for mode in ReadingMode.allCases {
            settings.readingMode = mode
            let saved = try JSONEncoder().encode(settings)
            let restored = try JSONDecoder().decode(ReaderSettings.self, from: saved)
            XCTAssertEqual(restored.readingMode, mode)
            XCTAssertEqual(restored.selectionOnly, mode == .selectedText)
        }
    }

    func testSelectedTextBypassesLocalAndCloudFilters() async throws {
        let exact = "Home\n   🦋\nSubscribe"
        let original = ReadingDocument(text: exact, regions: [], source: "Selection")
        for mode in FocusMode.allCases {
            var settings = ReaderSettings()
            settings.readingMode = .selectedText
            settings.focus = mode
            let output = try await FocusService.passage(in: original, settings: settings) {
                XCTFail("Selected Text should never need a Focus token")
                throw CancellationError()
            }
            XCTAssertEqual(output.text, exact)
        }
    }

    func testSelectedTextRefusesWindowInput() async {
        var settings = ReaderSettings()
        settings.readingMode = .selectedText
        settings.focus = .chatGPT
        let window = ReadingDocument(text: "Other text", regions: [], source: "Browser", fromDisplay: true)
        do {
            _ = try await FocusService.passage(in: window, settings: settings) {
                XCTFail("No window content should be sent to Focus")
                throw CancellationError()
            }
            XCTFail("Window input should not reach the voice")
        } catch ScreenReaderError.noSelection {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testAutomaticWithSoundFindsThePassageWithoutASeparateLogin() async throws {
        var settings = ReaderSettings()
        settings.provider = .chatGPT
        let article = "The first light of day fell across the valley."
        let text = "Home\n" + article + "\nSubscribe"
        let box = TextRegion(range: (text as NSString).range(of: article),
                             frame: CGRect(x: 100, y: 100, width: 340, height: 15))
        let window = ReadingDocument(text: text, regions: [box], source: "Browser", fromDisplay: true)
        let output = try await FocusService.passage(in: window, settings: settings) {
            XCTFail("Sound alone should use on-device article detection")
            throw CancellationError()
        }
        XCTAssertEqual(output.text, article)
        XCTAssertEqual(output.regions.first?.range.location, 0)
        XCTAssertEqual(output.regions.first?.frame, box.frame)
    }

    func testAutomaticNeverFallsBackToRawWindowText() async {
        let window = ReadingDocument(text: "Menu\nSign in", regions: [], source: "Browser", fromDisplay: true)
        do {
            _ = try await FocusService.passage(in: window, settings: ReaderSettings()) {
                throw CancellationError()
            }
            XCTFail("No passage was found")
        } catch ScreenReaderError.noText {} catch { XCTFail("Unexpected error: \(error)") }
    }
}
