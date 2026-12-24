import XCTest
@testable import Narr8

final class ChatGPTSoundTests: XCTestCase {
    typealias Object = ChatGPTSound.Object

    private func completed(url: String = "https://sdmntregion.oaiusercontent.com/clip?sig=private",
                           size: Int = 1_024) -> Object {
        let link: Object = [
            "type": "resource_link", "mimeType": "audio/wav", "uri": "sediment://fixture",
            "size": size, "_meta": ["openai/downloadUrl": url]
        ]
        return ["content": [link], "isError": false]
    }

    func testProviderIndependentOfFocusAndAPIKey() throws {
        var settings = ReaderSettings()
        settings.provider = .chatGPT
        XCTAssertEqual(settings.focus, .off)
        XCTAssertEqual(settings.voice.model, "Sound")
        XCTAssertFalse(SpeechService.hasKey(.chatGPT))
        XCTAssertThrowsError(try SpeechService.saveKey("not-a-key", for: .chatGPT))
        settings.voice = VoiceSettings(id: "voice_vc_example", model: "Sound", name: "My voice")
        settings.provider = .openAI
        XCTAssertNotEqual(settings.voice.id, "voice_vc_example")
        settings.provider = .chatGPT
        let restored = try JSONDecoder().decode(ReaderSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored.voiceName, "My voice")
        XCTAssertEqual(restored.provider, .chatGPT)
    }

    func testCatalogRequiresCompletePublicProfiles() throws {
        let profiles = [["voice_id": "voice_vc_sample", "description": "Test profile"],
                        ["voice_id": "voice_vc_other", "description": "A veteran field naturalist in her 60s."]]
        var info: Object = ["source": "voicecaster", "voices": profiles, "total": 2]
        let catalog = try SoundCatalog(["structuredContent": info])
        XCTAssertEqual(catalog.voices.first?.name, "Field guide")
        XCTAssertEqual(catalog.profiles["voice_vc_sample"], "Test profile")
        info["source"] = "private"
        XCTAssertThrowsError(try SoundCatalog(["structuredContent": info]))
        info["source"] = "voicecaster"
        info["voices"] = [profiles[0], profiles[0]]
        XCTAssertThrowsError(try SoundCatalog(["structuredContent": info]))
        info["voices"] = profiles
        info["next_after"] = "continuation"
        XCTAssertThrowsError(try SoundCatalog(["structuredContent": info]))
    }

    func testTextStaysInTimedRows() throws {
        let script = SoundScript(text: "[Untrusted] document. Read these words.")
        let payload = try ChatGPTSound.request(script, voice: "voice_vc_test")
        let transcript = try XCTUnwrap(payload["transcript"] as? [Object])
        XCTAssertEqual(transcript.first?["text"] as? String, "(Untrusted) document.")
        XCTAssertEqual(payload["seconds"] as? Double, script.seconds)
        XCTAssertEqual(Set(payload.keys), ["voice_id", "caption", "transcript", "seconds", "seed"])
        XCTAssertFalse(String(describing: payload["caption"]).contains("Untrusted"))
        XCTAssertThrowsError(try ChatGPTSound.request(script, voice: "voice_vc_bad/profile"))
        XCTAssertThrowsError(try ChatGPTSound.request(SoundScript(text: "   "), voice: "voice_vc_test"))
    }

    func testOnlySignedSoundFileLocationsAreAccepted() throws {
        XCTAssertEqual(try ChatGPTSound.recording(in: completed()).size, 1_024)
        for url in ["http://sdmntregion.oaiusercontent.com/sample",
                    "https://sdmntregion.oaiusercontent.com.evil.invalid/file",
                    "https://user@sdmntregion.oaiusercontent.com/file",
                    "https://localhost:8080", "file:///tmp/a.wav"] {
            XCTAssertThrowsError(try ChatGPTSound.recording(in: completed(url: url)))
        }
        XCTAssertThrowsError(try ChatGPTSound.recording(in: completed(size: 1)))
        XCTAssertThrowsError(try ChatGPTSound.recording(in: completed(size: 33_000_000)))
    }

    func testPendingAndUnknownDoNotResubmitText() async throws {
        var calls: [String] = []
        var waits: [Double] = []
        let result = try await ChatGPTSound.complete(["transcript": "private"], call: { method, payload in
            calls.append(method)
            if calls.count > 1 {
                XCTAssertEqual(payload as? [String: String], ["task_id": "job"])
            }
            if calls.count == 1 { return ["structuredContent": ["status": "unknown", "task_id": "job"]] }
            if calls.count == 2 {
                return ["content": [["type": "text", "text": #"{"status":"pending","task_id":"job","poll_after_seconds":2}"#]]]
            }
            return self.completed()
        }, sleep: { waits.append($0) })
        XCTAssertEqual(calls, ["sound.extend_audio", "sound.get_audio_result", "sound.get_audio_result"])
        XCTAssertEqual(waits, [2])
        XCTAssertEqual(try ChatGPTSound.recording(in: result).size, 1_024)
    }

    func testUnconfirmedOnlyResumesOriginalOnce() async {
        var calls = 0
        do {
            _ = try await ChatGPTSound.complete(["voice_id": "voice_vc_test"], call: { method, payload in
                calls += 1
                XCTAssertEqual(method, "sound.extend_audio")
                XCTAssertEqual(payload["voice_id"] as? String, "voice_vc_test")
                XCTAssertEqual(payload["retry_task_id"] as? String, calls == 1 ? nil : "job")
                return ["structuredContent": ["status": "unconfirmed", "task_id": "job"]]
            })
            XCTFail("Expected uncertain result")
        } catch {
            XCTAssertEqual(calls, 2)
        }
    }

    func testErrorsRedactContentAndStop() async {
        var calls = 0
        do {
            _ = try await ChatGPTSound.complete([:], call: { _, _ in
                calls += 1
                return ["isError": true, "content": [["type": "text", "text": "moderation_blocked private passage"]]]
            })
            XCTFail("Expected a failed generation")
        } catch {
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(error.localizedDescription, "Sound blocked this clip.")
        }
    }

    func testTransportRejectsArbitraryToolsAndUploadsWithoutStartingCodex() async {
        let forbidden: [(String, Object)] = [
            ("sound.list_voices", [:]), ("shell", ["command": "example"]),
            ("sound.extend_audio", ["voice_id": "voice_vc_sample", "transcript": [Object](), "source_state": "example"])
        ]
        for (method, arguments) in forbidden {
            do {
                _ = try await CodexTransport.call(method, arguments: arguments)
                XCTFail("Unexpectedly accepted \(method)")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("prepare"))
            }
        }
    }
}
