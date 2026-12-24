import Foundation
#if compiler(>=6.2) && canImport(Speech)
import AVFoundation
import Speech
#endif

struct HeardWord: Sendable {
    let text: String
    let seconds: Double
}

/// Optional offline check of the provider's recording. No microphone, voice
/// permissions, speech service fallback or model downloads are involved.
enum LocalSpeechCheck {
    /// Returns nil when verification is unavailable and [] for detected silence.
    static func words(in url: URL) async -> [HeardWord]? {
        #if compiler(>=6.2) && canImport(Speech)
        guard #available(macOS 26, *), url.isFileURL, !Task.isCancelled else { return nil }
        // A timeout must let the reader proceed even if a system call cannot
        // return immediately when its enclosing task is cancelled.
        let (replies, reply) = AsyncStream<[HeardWord]>.makeStream()
        let worker = Task {
            defer { reply.finish() }
            if let words = try? await transcribe(url), !Task.isCancelled { reply.yield(words) }
        }
        let deadline = Task {
            try await Task.sleep(for: .seconds(18))
            reply.finish()
        }
        defer { worker.cancel(); deadline.cancel() }
        var results = replies.makeAsyncIterator()
        let result = await results.next()
        return Task.isCancelled ? nil : result
        #else
        return nil
        #endif
    }

    #if compiler(>=6.2) && canImport(Speech)
    @available(macOS 26, *)
    private static func transcribe(_ url: URL) async throws -> [HeardWord]? {
        guard SpeechTranscriber.isAvailable else { return nil }
        // Use the transcriber's local inventory. AssetInventory can report
        // .supported even for a model already usable on this Mac.
        let installed = await SpeechTranscriber.installedLocales.filter {
            $0.language.languageCode?.identifier == "en"
        }
        guard let locale = installed.first(where: { $0.region?.identifier == "US" }) ?? installed.first,
              !Task.isCancelled else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            do {
                let file = try AVAudioFile(forReading: url)
                try Task.checkCancellation()
                try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                var words = [HeardWord]()
                for try await segment in transcriber.results where segment.isFinal {
                    try Task.checkCancellation()
                    for (time, range) in segment.text.runs[\.audioTimeRange] {
                        let text = String(segment.text[range].characters)
                        let tokens = text.split(whereSeparator: \.isWhitespace)
                        for token in tokens {
                            let word = token.trimmingCharacters(in: .punctuationCharacters)
                            guard !word.isEmpty else { continue }
                            let start = time?.start.seconds ?? segment.range.start.seconds
                            guard start.isFinite, start >= 0 else { continue }
                            words.append(HeardWord(text: word, seconds: start))
                        }
                    }
                }
                return words
            } catch {
                if !Task.isCancelled { await analyzer.cancelAndFinishNow() }
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
    #endif
}
