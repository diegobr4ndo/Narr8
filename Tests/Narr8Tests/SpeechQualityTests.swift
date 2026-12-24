import Foundation
import XCTest
@testable import Narr8

final class SpeechQualityTests: XCTestCase {
    let text = "The morning sun warmed the kitchen as I poured my first coffee."

    func testShortWordsGetAdequateTime() throws {
        let script = SoundScript(text: "If I am in or at a job, it is not so bad to do it.")
        let row = try XCTUnwrap(script.rows.first)
        XCTAssertGreaterThan(row.end - row.start, 6)
        XCTAssertGreaterThanOrEqual(SoundScript(text: "Hi.").seconds, 1)
    }

    func testVisualWrapsAndTitlesKeepTheirSourceLocations() throws {
        let article = "Dr. Lewis left early in the mor-\nning to catch the train\ninto the city."
        let script = SoundScript(text: article)
        XCTAssertEqual(script.rows.map(\.text).joined(separator: " "), "Doctor Lewis left early in the morning to catch the train into the city.")
        let original = article as NSString
        XCTAssertTrue(script.words.contains { original.substring(with: $0.range) == "mor-\nning" })
        XCTAssertEqual(original.substring(with: try XCTUnwrap(script.words.last).range), "city")
        let clean = SoundScript(text: "The library is open today. We will be there soon.")
        let spaced = SoundScript(text: "The library is open today.\n\nWe will be there soon.")
        XCTAssertEqual(clean.seconds, spaced.seconds)
    }

    func testNeverSplitsHyphenatedWordsOrPricesBetweenRows() throws {
        let input = "We decided to drive all the way to a little village on the other side of town to visit a well-known family-run garden."
        let regular = SoundScript(text: input)
        XCTAssertEqual(regular.rows.map(\.text).joined(separator: " "), input)
        let amounts = "A total of $1,234,560,990.90 and $3,546,568,012.59 went to $3,476,789,234.50."
        let parts = SoundScript.sections(for: amounts)
        XCTAssertEqual(parts.map(\.text).joined(), amounts)
        for part in parts {
            XCTAssertLessThanOrEqual(SoundScript(text: part.text).seconds, SoundScript.maximumSeconds)
        }
    }

    private func heard(_ string: String) -> [HeardWord] {
        string.split(separator: " ").enumerated().map { HeardWord(text: String($1), seconds: Double($0) * 0.35) }
    }

    func testFlagsInventedSpeechAndOmissionsButKeepsCleanCues() {
        let script = SoundScript(text: text)
        let extra = SpeechAlignment(text: text, script: script, heard: heard("Some unrelated words somebody said first " + text))
        XCTAssertTrue(extra.unreliable)
        XCTAssertTrue(extra.markers.isEmpty)
        XCTAssertTrue(SpeechAlignment(text: text, script: script, heard: heard("The morning sun and coffee.")).unreliable)
        let clean = SpeechAlignment(text: text, script: script, heard: heard(text.replacingOccurrences(of: "first", with: "1st")))
        XCTAssertFalse(clean.unreliable)
        XCTAssertEqual(clean.markers.map(\.range), script.words.map(\.range))
        XCTAssertEqual(clean.markers[4].seconds, 1.4, accuracy: 0.001)
    }

    func testCorrectionIsLocalToTheFlaggedSectionAndDoesNotChangeVoice() async throws {
        var settings = ReaderSettings()
        settings.provider = .chatGPT
        settings.voice = VoiceSettings(id: "voice_vc_test", model: "Sound")
        let article = String(repeating: text + " ", count: 8)
        let parts = SoundScript.sections(for: article)
        var calls = [(String, ChatGPTSound.Correction)]()
        let recording = try await NarrationRenderer.render(text: article, settings: settings, fetch: { part, provider, voice, correction in
            XCTAssertEqual(provider, .chatGPT)
            XCTAssertEqual(voice.id, "voice_vc_test")
            calls.append((part, correction))
            return SpeechService.wav(Data(count: 5 * 48_000))
        }, transcribe: { _ in
            self.heard(calls.count == 2 ? "This recording contains a whole different sentence." : calls.last!.0)
        }, progress: { _, _ in })
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(calls.count, parts.count + 1)
        XCTAssertEqual(calls[1].0, calls[2].0)
        XCTAssertEqual(calls.filter { $0.1 != .none }.count, 1)
        XCTAssertEqual(calls[2].1, .missedWords)
        XCTAssertEqual(recording.duration, 5 * Double(parts.count), accuracy: 0.01)
    }

    func testFailedCheckStopsBeforePlaybackAndRespectsCorrectionLimit() async {
        for repair in [true, false] {
            var settings = ReaderSettings()
            settings.provider = .chatGPT
            settings.repairSpeech = repair
            settings.voice = VoiceSettings(id: "voice_vc_test", model: "Sound")
            var calls = 0
            do {
                _ = try await NarrationRenderer.render(text: text, settings: settings, fetch: { _, _, _, _ in
                    calls += 1
                    return SpeechService.wav(Data(count: 24_000))
                }, transcribe: { _ in [] }, progress: { _, _ in })
                XCTFail("An unfaithful recording escaped")
            } catch RenderIssue.mismatched(let section) {
                XCTAssertEqual(section, 1)
                XCTAssertEqual(calls, repair ? 2 : 1)
            } catch { XCTFail("Unexpected error") }
        }
    }

    func testNoAlternateRequestForAServiceError() async {
        var settings = ReaderSettings()
        settings.provider = .chatGPT
        settings.voice = VoiceSettings(id: "voice_vc_test", model: "Sound")
        var calls = 0
        do {
            _ = try await NarrationRenderer.render(text: text, settings: settings, fetch: { _, _, _, _ in
                calls += 1
                throw RenderIssue.interrupted
            }, transcribe: { _ in XCTFail("No clip to check"); return nil }, progress: { _, _ in })
            XCTFail("A service failure escaped")
        } catch { XCTAssertEqual(calls, 1) }
    }

    func testCorrectionRetimesTheSameVoiceAndScript() throws {
        let script = SoundScript(text: text)
        let id = "voice_vc_test"
        for kind in [ChatGPTSound.Correction.extraWords, .missedWords, .voice] {
            let payload = try ChatGPTSound.request(script, voice: id, correction: kind)
            let rows = try XCTUnwrap(payload["transcript"] as? [ChatGPTSound.Object])
            let seconds = try XCTUnwrap(payload["seconds"] as? Double)
            XCTAssertEqual(rows.compactMap { $0["text"] as? String }, script.rows.map(\.text))
            XCTAssertEqual(payload["voice_id"] as? String, id)
            XCTAssertEqual(payload["seed"] as? Int, 842613)
            XCTAssertGreaterThanOrEqual(seconds, try XCTUnwrap(rows.last?["end"] as? Double))
            switch kind {
            case .extraWords: XCTAssertLessThan(seconds, script.seconds)
            case .missedWords: XCTAssertGreaterThan(seconds, script.seconds)
            default: XCTAssertEqual(seconds, script.seconds)
            }
        }
    }

    func testMissingRecheckCannotBypassAConfirmedMismatch() async {
        var settings = ReaderSettings()
        settings.provider = .chatGPT
        settings.voice = VoiceSettings(id: "voice_vc_test", model: "Sound")
        var calls = [ChatGPTSound.Correction]()
        do {
            _ = try await NarrationRenderer.render(text: text, settings: settings, fetch: { _, _, _, correction in
                calls.append(correction)
                return SpeechService.wav(Data(count: 24_000))
            }, transcribe: { _ in
                calls.count == 1 ? self.heard("These extra words were never requested " + self.text) : nil
            }, progress: { _, _ in })
            XCTFail("Unchecked replacement escaped")
        } catch RenderIssue.uncheckedCorrection { XCTAssertEqual(calls, [.none, .extraWords]) }
        catch { XCTFail("Unexpected error") }
    }
}
