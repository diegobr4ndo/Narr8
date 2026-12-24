import AVFoundation
import XCTest
@testable import Narr8

final class NarrationRendererTests: XCTestCase {
    func testSoundUsesOneTakeForShortTextAndRefreshesTheSameVoiceForLongerReadings() throws {
        let line = "The morning sun warmed the kitchen as I poured my first coffee. "
        let body = String(repeating: line, count: 3)
        let parts = SoundScript.sections(for: body)
        XCTAssertEqual(parts.count, 1)
        let longer = String(repeating: body, count: 7)
        let sections = SoundScript.sections(for: longer)
        XCTAssertGreaterThan(sections.count, 1)
        XCTAssertEqual(sections.map(\.text).joined(), longer)
        for part in sections {
            let request = try ChatGPTSound.request(.init(text: part.text), voice: "voice_vc_reader")
            XCTAssertEqual(request["voice_id"] as? String, "voice_vc_reader")
            XCTAssertEqual(request["seed"] as? Int, 842613)
            XCTAssertEqual((longer as NSString).substring(with: part.range), part.text)
        }
    }

    @MainActor
    func testAssemblesAllSectionsWithOneVoiceAndARealTimebase() async throws {
        var options = ReaderSettings()
        options.provider = .chatGPT
        var lookups = 0
        var requests = [VoiceSettings]()
        var progress = [Int]()
        let article = String(repeating: "The birds settle quietly on the lawn. ", count: 60)
        let parts = SoundScript.sections(for: article)
        let reading = try await NarrationRenderer.render(text: article, settings: options, catalog: {
            lookups += 1
            return [VoiceOption(id: "voice_vc_\(lookups)", name: "Test")]
        }, fetch: { _, provider, voice, correction in
            XCTAssertEqual(correction, .none)
            XCTAssertEqual(provider, .chatGPT)
            requests.append(voice)
            // Empty PCM fixtures with deliberately unequal durations.
            return SpeechService.wav(Data(count: requests.count * 48_000))
        }, transcribe: { _ in nil }, progress: { completed, total in
            progress.append(completed)
            XCTAssertEqual(total, parts.count)
        })
        XCTAssertEqual(lookups, 1)
        XCTAssertEqual(requests.count, parts.count)
        XCTAssertGreaterThan(requests.count, 1)
        XCTAssertTrue(requests.allSatisfy { $0.id == "voice_vc_1" && $0.model == "Sound" })
        XCTAssertEqual(progress, Array(0...parts.count))
        let expected = Double(parts.count * (parts.count + 1)) / 2
        XCTAssertEqual(reading.duration, expected, accuracy: 0.001)
        let output = try AVAudioPlayer(contentsOf: reading.files.output)
        XCTAssertEqual(output.duration, expected, accuracy: 0.001)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: reading.files.directory.path), ["reading.caf"])
        XCTAssertLessThan(reading.word(at: 0.95).location, parts[1].range.location)
        XCTAssertGreaterThanOrEqual(reading.word(at: 1.05).location, parts[1].range.location)
        XCTAssertTrue(reading.cues.allSatisfy { Range($0.range, in: article) != nil })
    }

    func testFailureNeverDeliversPartialAudioOrUsesAnotherVoice() async {
        var options = ReaderSettings()
        options.provider = .chatGPT
        options.voice = VoiceSettings(id: "voice_vc_pinned", model: "Sound")
        var count = 0
        do {
            _ = try await NarrationRenderer.render(text: String(repeating: "Read every sentence. ", count: 230),
                                                   settings: options, catalog: {
                XCTFail("Do not switch a selected voice")
                return []
            }, fetch: { _, _, voice, _ in
                count += 1
                XCTAssertEqual(voice.id, "voice_vc_pinned")
                if count == 2 { throw RenderIssue.interrupted }
                return SpeechService.wav(Data(count: 24_000))
            }, transcribe: { _ in nil }, progress: { _, _ in })
            XCTFail("Partial audio escaped")
        } catch RenderIssue.interrupted { XCTAssertEqual(count, 2) }
        catch { XCTFail("Unexpected error: \(error)") }
    }

    func testCancellationBetweenSectionsDoesNotSubmitMoreText() async {
        var options = ReaderSettings()
        options.provider = .custom
        var calls = 0
        do {
            _ = try await NarrationRenderer.render(text: String(repeating: "Read this. ", count: 360),
                                                   settings: options, fetch: { _, _, _, _ in
                calls += 1
                return SpeechService.wav(Data(count: 24_000))
            }, transcribe: { _ in nil }, progress: { done, _ in
                if done == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            })
            XCTFail("A cancelled render should never be played")
        } catch is CancellationError { XCTAssertEqual(calls, 1) }
        catch { XCTFail("Unexpected error: \(error)") }
    }

    func testTotalTimeTracksSpeedAndLongRecordings() {
        XCTAssertEqual(PreparedReading.timeLabel(duration: 61.3, speed: 1), "1:02")
        XCTAssertEqual(PreparedReading.timeLabel(duration: 180, speed: 1.5), "2:00")
        XCTAssertEqual(PreparedReading.timeLabel(duration: 1800.5, speed: 0.5), "1:00:01")
        XCTAssertEqual(PreparedReading.timeLabel(duration: .nan, speed: 1), "")
    }
}
