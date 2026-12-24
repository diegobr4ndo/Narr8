import Foundation

enum ChatGPTSound {
    typealias Object = [String: Any]
    enum Correction: Sendable {
        case none, extraWords, missedWords, voice

        var pace: Double {
            switch self {
            case .extraWords: 0.90
            case .missedWords: 1.08
            case .none, .voice: 1.0
            }
        }
    }
    struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func isVoiceID(_ voice: String) -> Bool {
        voice.hasPrefix("voice_vc_") && (10...128).contains(voice.utf8.count)
            && voice.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    static func request(_ script: SoundScript, voice: String, correction: Correction = .none) throws -> Object {
        guard !script.rows.isEmpty, script.seconds > 0, script.seconds <= SoundScript.maximumSeconds else {
            throw Issue("Choose a shorter passage with words for ChatGPT to read.")
        }
        guard isVoiceID(voice) else {
            throw Issue("Select an available ChatGPT voice in Voices.")
        }
        let pace = correction.pace
        let transcript: [Object] = script.rows.map {
            ["start": $0.start * pace, "end": $0.end * pace, "text": $0.text]
        }
        var direction = "One continuous solo reading of the exact transcript, from the first word to the last. Clear articulation and a steady, natural speaking pace. One consistent speaking voice, close and dry."
        switch correction {
        case .none: break
        case .extraWords: direction += " Start directly with the first printed word, read each line once, and leave the pauses silent."
        case .missedWords: direction += " Take extra care with each word at the slightly slower pace."
        case .voice: direction += " Maintain the original vocal register, accent, volume and microphone distance even through quotations."
        }
        var caption = ["description": direction]
        if script.english { caption["language"] = "English" }
        return [
            "voice_id": voice,
            // Hold the sampling seed and direction constant across the reading.
            "seed": 842613,
            "caption": caption,
            "seconds": pace == 1 ? script.seconds : ceil(script.seconds * pace * 10) / 10,
            "transcript": transcript
        ]
    }

    // Depending on the CLI version, MCP returns either structured data or a
    // JSON text block. Never use the raw result as an error or a log message.
    static func metadata(_ result: Object) -> Object {
        if let object = result["structuredContent"] as? Object { return object }
        for text in texts(result) {
            if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object {
                return object
            }
        }
        return [:]
    }

    private static func texts(_ result: Object) -> [String] {
        (result["content"] as? [Object] ?? []).compactMap {
            $0["type"] as? String == "text" ? $0["text"] as? String : nil
        }
    }

    static func render(text: String, voice: String, correction: Correction = .none) async throws -> Data {
        let arguments = try request(SoundScript(text: text), voice: voice, correction: correction)
        let result = try await complete(arguments, call: CodexTransport.call)
        return try await audio(from: result)
    }

    // A pending response is a receipt for the same recording. Never submit a
    // second recording to recover a failed or uncertain request.
    static func complete(_ arguments: Object, call: (String, Object) async throws -> Object,
                         sleep: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Object {
        try Task.checkCancellation()
        let start = ContinuousClock.now
        var result = try await call("sound.extend_audio", arguments)
        var checkedUnknown = false
        var retried = false
        let uncertain = Issue("Couldn’t confirm this recording. Check your Sound history in ChatGPT.")
        while true {
            try Task.checkCancellation()
            let info = metadata(result)
            let message = texts(result).joined(separator: " ").lowercased()
            let status = (info["status"] as? String)?.lowercased() ?? ""
            let reason = [info["code"], info["error_code"], info["error"]].compactMap { $0 as? String }
                .joined(separator: " ").lowercased() + " " + message
            if reason.contains("moderation_blocked") || status == "blocked" {
                throw Issue("Sound blocked this clip.")
            }
            if reason.contains("resource_exhausted") || reason.contains("rate limit") {
                throw Issue("ChatGPT Sound is busy or your account has reached its usage limit.")
            }
            if reason.contains("duration_exceeded") {
                throw Issue("This passage is too long for Sound. Select a shorter section.")
            }
            if reason.contains("invalid_voice") || reason.contains("voice_not_found") {
                throw Issue("ChatGPT couldn’t use this voice. Refresh the catalog in Voices.")
            }
            guard result["isError"] as? Bool != true, !["error", "failed", "cancelled"].contains(status) else {
                throw Issue("ChatGPT Sound couldn’t generate this section. Check your account and Sound access in Voices.")
            }
            if (result["content"] as? [Object])?.contains(where: { $0["mimeType"] as? String == "audio/wav" }) == true {
                return result
            }
            guard let id = info["task_id"] as? String, !id.isEmpty, id.utf8.count <= 200 else { throw uncertain }
            let elapsed = start.duration(to: .now)
            switch status {
            case "pending" where elapsed < .seconds(960):
                let delay = (info["poll_after_seconds"] ?? info["retry_after_seconds"]) as? Double ?? 10
                guard delay.isFinite, delay <= 960, elapsed + .seconds(max(1, delay)) < .seconds(960) else { throw uncertain }
                try await sleep(max(1, delay))
            case "unknown" where !checkedUnknown:
                checkedUnknown = true
            case "unconfirmed" where !retried && elapsed < .seconds(600):
                retried = true
                var original = arguments
                original["retry_task_id"] = id
                result = try await call("sound.extend_audio", original)
                continue
            default: throw uncertain
            }
            try Task.checkCancellation()
            result = try await call("sound.get_audio_result", ["task_id": id])
        }
    }

    static func recording(in result: Object) throws -> (url: URL, size: Int) {
        guard result["isError"] as? Bool != true,
              let link = (result["content"] as? [Object])?.first(where: { $0["mimeType"] as? String == "audio/wav" }),
              link["type"] as? String == "resource_link", (link["uri"] as? String)?.hasPrefix("sediment://") == true,
              let size = link["size"] as? Int, (44...32_000_000).contains(size),
              let raw = (link["_meta"] as? Object)?["openai/downloadUrl"] as? String,
              let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme == "https", url.port == nil, url.user == nil, url.password == nil, url.fragment == nil,
              let host = url.host, host.range(of: #"^sdmnt[a-z0-9]+\.oaiusercontent\.com$"#, options: .regularExpression) != nil else {
            throw Issue("Sound didn’t return a valid recording.")
        }
        return (url, size)
    }

    static func audio(from result: Object) async throws -> Data {
        let clip = try recording(in: result)
        // Only the WAV is needed for local alignment and playback.
        do {
            let (bytes, response) = try await SpeechService.session.data(from: clip.url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.count == clip.size,
                  bytes.starts(with: "RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
                throw Issue("Invalid recording.")
            }
            return bytes
        } catch {
            try Task.checkCancellation()
            // URLSession errors may contain the private download URL.
            throw Issue("Sound generated this section but Narr8 couldn’t download the audio. Check Sound history in ChatGPT.")
        }
    }
}
