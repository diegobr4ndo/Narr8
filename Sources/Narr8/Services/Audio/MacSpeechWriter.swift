import AVFoundation

/// Ask the selected system voice for buffers at its native pace. Playback
/// speed is applied to the completed recording, just like a cloud voice.
@MainActor
final class MacSpeechWriter: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let sink: BufferSink

    private init(url: URL, length: Int) {
        sink = BufferSink(url, length: length)
        super.init()
        synth.delegate = self
    }

    static func render(_ text: String, voiceID: String, to url: URL) async throws -> [WordCue] {
        guard let voice = AVSpeechSynthesisVoice(identifier: voiceID) else { throw RenderIssue.missingVoice }
        let writer = MacSpeechWriter(url: url, length: text.utf16.count)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        return try await writer.write(utterance)
    }

    private func write(_ utterance: AVSpeechUtterance) async throws -> [WordCue] {
        try Task.checkCancellation()
        let sink = self.sink
        let timeout = Task {
            try await Task.sleep(for: .seconds(180))
            sink.end(RenderIssue.interrupted)
        }
        defer {
            timeout.cancel()
            synth.delegate = nil
            if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                sink.start(continuation)
                guard !Task.isCancelled else { return sink.end(CancellationError()) }
                synth.write(utterance, toBufferCallback: { buffer in
                    sink.append(buffer)
                }, toMarkerCallback: { markers in
                    sink.collect(markers)
                })
            }
        } onCancel: { sink.end(CancellationError()) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Some voices signal completion without a final empty PCM buffer.
        sink.end()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        sink.end(RenderIssue.interrupted)
    }

    // The synthesizer owns and may reuse the buffers. Write synchronously
    // under the same lock as marker collection and one-shot completion.
    private final class BufferSink: @unchecked Sendable {
        private let lock = NSLock()
        private let url: URL
        private let length: Int
        private var file: AVAudioFile?
        private var offsets: [(Int, NSRange)] = []
        private var continuation: CheckedContinuation<[WordCue], Error>?

        init(_ url: URL, length: Int) {
            self.url = url
            self.length = length
        }

        func start(_ callback: CheckedContinuation<[WordCue], Error>) {
            lock.withLock { continuation = callback }
        }

        func collect(_ markers: [AVSpeechSynthesisMarker]) {
            lock.withLock {
                guard continuation != nil else { return }
                for marker in markers where marker.mark == .word {
                    let range = marker.textRange
                    guard marker.byteSampleOffset >= 0, range.location >= 0, range.location < length,
                          range.length > 0, range.length <= length - range.location else { continue }
                    offsets.append((marker.byteSampleOffset, range))
                }
            }
        }

        func append(_ buffer: AVAudioBuffer) {
            guard let pcm = buffer as? AVAudioPCMBuffer else { return end(RenderIssue.invalidAudio) }
            guard pcm.frameLength > 0 else { return end() }
            do {
                try lock.withLock {
                    guard continuation != nil else { return }
                    if file == nil {
                        file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                               commonFormat: pcm.format.commonFormat,
                                               interleaved: pcm.format.isInterleaved)
                    }
                    try file?.write(from: pcm)
                }
            } catch { end(error) }
        }

        func end(_ error: Error? = nil) {
            lock.withLock {
                guard let callback = continuation else { return }
                continuation = nil
                let format = file?.processingFormat
                file = nil
                if let error { return callback.resume(throwing: error) }
                guard let format else { return callback.resume(throwing: RenderIssue.invalidAudio) }
                let bytesPerSecond = format.sampleRate * Double(format.streamDescription.pointee.mBytesPerFrame)
                var cues = [WordCue]()
                for (offset, range) in offsets {
                    let seconds = Double(offset) / bytesPerSecond
                    if let last = cues.last, last.seconds >= seconds || range.location <= last.range.location {
                        // Voices with per-buffer offsets need the estimated transcript instead.
                        return callback.resume(returning: [])
                    }
                    cues.append(WordCue(seconds: seconds, range: range))
                }
                callback.resume(returning: cues)
            }
        }
    }
}
