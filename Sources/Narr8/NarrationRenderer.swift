import Accelerate
import AVFoundation
import Foundation

struct WordCue: Sendable, Equatable {
    let seconds: Double
    let range: NSRange
}

/// One short-lived directory per request. The only files are audio. The
/// transcript, credentials and download URLs never go into the directory.
final class ReadingFiles: Sendable {
    private static let session = FileManager.default.temporaryDirectory
        .appendingPathComponent("Narr8-audio-" + UUID().uuidString, isDirectory: true)
    let directory: URL
    var output: URL { directory.appendingPathComponent("reading.caf") }

    init() throws {
        directory = Self.session.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    // macOS can exit before an in-flight render finishes unwinding. Only
    // remove this process's private directory, leaving other copies alone.
    static func cleanUpOnQuit() { try? FileManager.default.removeItem(at: session) }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct PreparedReading: Sendable {
    let files: ReadingFiles
    let duration: Double
    let cues: [WordCue]
    let voiceName: String

    func word(at seconds: Double) -> NSRange {
        guard seconds.isFinite, !cues.isEmpty else { return NSRange(location: 0, length: 0) }
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if cues[mid].seconds <= seconds { lo = mid + 1 } else { hi = mid }
        }
        return cues[max(0, lo - 1)].range
    }

    static func timeLabel(duration: Double, speed: Double) -> String {
        guard duration.isFinite, duration > 0, speed.isFinite, speed > 0 else { return "" }
        let seconds = Int(min(1_000_000_000, ceil(duration / speed)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

enum RenderIssue: LocalizedError {
    case invalidAudio, formatChange, missingVoice, interrupted
    case mismatched(Int), uncheckedCorrection
    var errorDescription: String? {
        switch self {
        case .invalidAudio: "Couldn’t decode the speech recording. Check your voice settings."
        case .formatChange: "The provider changed audio format during the reading. Choose another voice."
        case .missingVoice: "This voice isn’t available. Choose another voice in Voices."
        case .interrupted: "The Mac voice stopped before the reading was ready."
        case .mismatched(let index): "ChatGPT Sound changed the words or voice in section \(index). Narr8 stopped before playing it."
        case .uncheckedCorrection: "Narr8 couldn’t verify the corrected recording on this Mac. Playback stopped."
        }
    }
}

enum NarrationRenderer {
    typealias Fetch = (String, SpeechProvider, VoiceSettings, ChatGPTSound.Correction) async throws -> Data
    typealias Progress = @MainActor (Int, Int) -> Void

    static func render(text: String, settings: ReaderSettings,
                       catalog: () async throws -> [VoiceOption] = { try await SoundCatalog.load().voices },
                       fetch: Fetch = { text, provider, voice, correction in
                           try await SpeechService.synthesize(text: text, provider: provider,
                                                             model: voice.model, voice: voice.id,
                                                             baseURL: voice.baseURL, correction: correction)
                       }, transcribe: (URL) async -> [HeardWord]? = LocalSpeechCheck.words,
                       status: @MainActor (String) -> Void = { _ in },
                       progress: Progress) async throws -> PreparedReading {
        try Task.checkCancellation()
        let provider = settings.provider
        var voice = settings.voice
        var name = settings.voiceName
        let parts: [ReadingPlan.Part]
        switch provider {
        case .chatGPT: parts = SoundScript.sections(for: text)
        case .system: parts = ReadingPlan(text, limit: 3_000).parts
        default: parts = ReadingPlan(text).parts
        }
        guard !parts.isEmpty else { throw ScreenReaderError.noText }
        await progress(0, parts.count)
        // Freeze the default once as well. Never re-read UI settings or resolve
        // another catalog voice for later sections, seeks or replay.
        if provider == .chatGPT && voice.id.isEmpty {
            guard let option = try await catalog().first else { throw RenderIssue.missingVoice }
            voice.id = option.id
            name = option.name
        } else if provider == .system && voice.id.isEmpty {
            guard let option = AVSpeechSynthesisVoice(language: nil) else { throw RenderIssue.missingVoice }
            voice.id = option.identifier
            name = option.name
        }
        let files = try ReadingFiles()
        let assembler = AudioAssembler(files: files)
        var reference: NarrationProfile?
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let url = files.directory.appendingPathComponent(provider == .system ? "part.caf" : "part.audio")
            defer { try? FileManager.default.removeItem(at: url) }
            var markers = [WordCue]()
            var gain: Float = 1
            if provider == .system {
                markers = try await MacSpeechWriter.render(part.text, voiceID: voice.id, to: url)
            } else {
                var correction = ChatGPTSound.Correction.none
                while true {
                    try Task.checkCancellation()
                    // Only a completed, downloaded recording can be corrected.
                    // Never resubmit on denial, service failure or uncertain status.
                    let bytes = try await fetch(part.text, provider, voice, correction)
                    try Task.checkCancellation()
                    try bytes.write(to: url)
                    guard provider == .chatGPT else { break }
                    await status(parts.count == 1 ? "Checking audio…" : "Checking \(index + 1) of \(parts.count)")
                    let profile = NarrationProfile.read(url)
                    let script = SoundScript(text: part.text)
                    let changed = profile.map { sample in
                        sample.changesMidReading || (reference.map { sample.shifts(from: $0) } ?? false)
                    } ?? false
                    var alignment: SpeechAlignment?
                    if script.english, let heard = await transcribe(url) {
                        alignment = SpeechAlignment(text: part.text, script: script, heard: heard)
                    }
                    try Task.checkCancellation()
                    if (correction == .missedWords || correction == .extraWords) && alignment == nil ||
                        correction == .voice && profile == nil {
                        throw RenderIssue.uncheckedCorrection
                    }
                    if changed || alignment?.unreliable == true {
                        guard settings.repairSpeech, correction == .none else { throw RenderIssue.mismatched(index + 1) }
                        correction = alignment?.unreliable == true
                            ? (alignment?.hasExtraWords == true ? .extraWords : .missedWords) : .voice
                        await status(parts.count == 1 ? "Correcting audio…" : "Correcting \(index + 1) of \(parts.count)")
                        continue
                    }
                    markers = alignment?.markers ?? []
                    if let profile {
                        if let reference { gain = profile.gain(matching: reference) }
                        else { reference = profile }
                    }
                    break
                }
            }
            try Task.checkCancellation()
            try assembler.append(url, part: part, markers: markers, gain: gain)
            await progress(index + 1, parts.count)
        }
        try Task.checkCancellation()
        return try assembler.finish(voiceName: name)
    }
}

/// Decode one chunk at a time into the same PCM stream. There is one player,
/// one timebase and no provider access after playback starts.
private final class AudioAssembler {
    private let files: ReadingFiles
    private var output: AVAudioFile?
    private var cues = [WordCue]()
    private var frames: AVAudioFramePosition = 0

    init(files: ReadingFiles) { self.files = files }

    func append(_ url: URL, part: ReadingPlan.Part, markers: [WordCue], gain: Float) throws {
        guard let input = try? AVAudioFile(forReading: url) else { throw RenderIssue.invalidAudio }
        let format = input.processingFormat
        let rate = format.sampleRate
        if output == nil {
            guard let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate,
                                          channels: format.channelCount, interleaved: true) else {
                throw RenderIssue.invalidAudio
            }
            output = try AVAudioFile(forWriting: files.output, settings: pcm.settings)
        }
        guard let output, output.processingFormat.sampleRate == rate,
              output.processingFormat.channelCount == format.channelCount else { throw RenderIssue.formatChange }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384) else {
            throw RenderIssue.invalidAudio
        }
        let start = frames
        while input.framePosition < input.length {
            try Task.checkCancellation()
            let remaining = input.length - input.framePosition
            let count = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), remaining))
            try input.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { break }
            if gain != 1, let channels = buffer.floatChannelData {
                var factor = gain
                for channel in 0..<Int(format.channelCount) {
                    vDSP_vsmul(channels[channel], 1, &factor, channels[channel], 1, vDSP_Length(buffer.frameLength))
                }
            }
            try output.write(from: buffer)
            frames += AVAudioFramePosition(buffer.frameLength)
        }
        guard frames > start else { throw RenderIssue.invalidAudio }
        let offset = Double(start) / rate
        let duration = Double(frames - start) / rate
        let script = SoundScript(text: part.text)
        let local: [WordCue]
        if !markers.isEmpty, markers.count >= script.words.count * 3 / 4,
           markers.last!.seconds < duration, markers.last!.seconds >= duration * 0.45 || markers.count <= 2 {
            local = markers
        } else {
            local = script.words.map { WordCue(seconds: $0.start / script.seconds * duration, range: $0.range) }
        }
        for cue in local {
            let absolute = NSRange(location: part.range.location + cue.range.location, length: cue.range.length)
            cues.append(WordCue(seconds: offset + cue.seconds, range: absolute))
        }
    }

    func finish(voiceName: String) throws -> PreparedReading {
        guard let rate = output?.processingFormat.sampleRate, rate > 0, frames > 0 else {
            throw RenderIssue.invalidAudio
        }
        output = nil // Close and finalize the CAF header before AVAudioPlayer reads it.
        return PreparedReading(files: files, duration: Double(frames) / rate, cues: cues, voiceName: voiceName)
    }
}
