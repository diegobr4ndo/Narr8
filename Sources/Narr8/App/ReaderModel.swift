import AppKit
import Observation

enum PlayerState: Equatable {
    case idle, capture, focus, loading, playing, paused, finished, failed(String)
    var busy: Bool { self == .capture || self == .focus || self == .loading }
    var active: Bool { busy || self == .playing || self == .paused }
    var description: String {
        switch self {
        case .idle: "Read screen"
        case .capture: "Finding text…"
        case .focus: "Finding the main text…"
        case .loading: "Preparing voice…"
        case .playing: "Reading"
        case .paused: "Paused"
        case .finished: "Finished"
        case .failed(let message): message
        }
    }
}

@MainActor @Observable
final class ReaderModel {
    var section: SectionID = .insights
    var connectionTab = 0
    var settingsTab = 0
    var settings: ReaderSettings = .load() {
        didSet {
            if oldValue.provider != settings.provider || oldValue.voice != settings.voice ||
                oldValue.focus != settings.focus || oldValue.selectionOnly != settings.selectionOnly {
                stop()
            }
            settings.save()
            if oldValue.theme != settings.theme { NSApp.appearance = settings.theme.appearance }
            if oldValue.speed != settings.speed { engine.setSpeed(settings.speed) }
            if oldValue.highlight != settings.highlight { updateHighlight() }
        }
    }
    let account = ChatGPTAccount()
    let chatGPTVoice = ChatGPTVoiceAccount()
    let usage = UsageStore()
    let shortcut = GlobalShortcut()
    var overlayVisible = false
    var showMain: () -> Void = {}
    var setOverlay: (Bool) -> Void = { _ in }
    var state = PlayerState.idle
    var document: ReadingDocument?
    var word = NSRange(location: 0, length: 0)
    var progress = 0.0
    var meter = 0.0
    var preview = false
    var editor = ""
    var currentVoice = ""
    var currentProvider: SpeechProvider = .system
    private(set) var speechError = false

    private(set) var renderProgress = 0.0
    private(set) var renderStatus = "Rendering…"
    private var prepared: PreparedReading?

    var durationLabel: String {
        PreparedReading.timeLabel(duration: prepared?.duration ?? 0, speed: settings.speed)
    }

    var playbackStatus: String {
        if state == .loading { return renderStatus }
        if state == .idle { return settings.readingMode.buttonTitle }
        return state.description
    }

    private let capture = ScreenReader()
    private let engine = PlaybackEngine()
    private let marker = Highlight()
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var lookup: Task<Void, Never>?
    private var readingOptions = ReaderSettings()
    private var sessionStarted = false
    private var lastClock: TimeInterval?
    private var lastCounted: Int?
    private var readingApp: pid_t?
    private var markerAllowed = true

    init() {
        engine.onProgress = { [weak self] fraction, range, level in
            self?.tick(fraction, range, level)
        }
        engine.onFinish = { [weak self] in self?.finish() }
        engine.onError = { [weak self] message in self?.fail(message) }
    }

    func open(_ section: SectionID) {
        self.section = section
        showMain()
    }

    func readScreen() {
        stop()
        setOverlay(true)
        readingOptions = settings
        state = .capture
        if NSApp.isActive { NSApp.hide(nil) }
        pending = Task {
            do {
                try await Task.sleep(for: .milliseconds(240))
                readingApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let doc = try await capture.read(mode: readingOptions.readingMode)
                try Task.checkCancellation()
                if doc.fromDisplay { state = .focus }
                let passage = try await FocusService.passage(in: doc, settings: readingOptions) {
                    try await self.account.accessToken()
                }
                try Task.checkCancellation()
                begin(passage)
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
    }

    func readText(_ text: String, preview: Bool = false) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        stop()
        readingOptions = settings
        self.preview = preview
        setOverlay(true)
        begin(ReadingDocument(text: clean, regions: [], source: preview ? "Voice preview" : "Reader"))
    }

    private func begin(_ doc: ReadingDocument) {
        document = doc
        currentVoice = readingOptions.voiceName
        currentProvider = readingOptions.provider
        state = .loading
        renderStatus = "Rendering…"
        renderProgress = 0
        let options = readingOptions
        pending = Task {
            do {
                let recording = try await NarrationRenderer.render(text: doc.text, settings: options, status: { [weak self] message in
                    guard !Task.isCancelled else { return }
                    self?.renderStatus = message
                }) { [weak self] done, total in
                    guard let self, !Task.isCancelled else { return }
                    self.renderProgress = Double(done) / Double(total)
                    self.renderStatus = done == total ? "Finishing…" :
                        total == 1 ? "Rendering…" : "Rendering \(done + 1) of \(total)"
                }
                try Task.checkCancellation()
                self.prepared = recording
                self.currentVoice = recording.voiceName
                self.pending = nil
                self.playRecording()
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription)
                speechError = true
            }
        }
    }

    private func playRecording(at fraction: Double = 0) {
        guard let prepared else { return }
        do {
            try engine.play(prepared, speed: settings.speed, position: fraction)
            progress = fraction
            state = .playing
        } catch {
            fail("Couldn’t start playback. Check your Mac’s audio output.")
            speechError = true
        }
    }

    private func tick(_ fraction: Double, _ range: NSRange, _ level: Double) {
        guard state == .playing || state == .paused else { return }
        progress = fraction
        meter = level
        if word != range {
            word = range
            updateHighlight()
        }
        guard state == .playing, !preview else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = min(0.5, max(0, now - (lastClock ?? now)))
        let count = range.length > 0 && lastCounted != range.location ? 1 : 0
        usage.record(seconds: seconds, words: count, newSession: !sessionStarted, provider: currentProvider.title)
        lastCounted = range.location
        lastClock = now
        sessionStarted = true
    }

    private func updateHighlight() {
        lookup?.cancel()
        lookup = nil
        guard settings.highlight, markerAllowed, !preview, let document, word.length > 0,
              word.location != NSNotFound, NSMaxRange(word) <= document.text.utf16.count,
              state == .playing || state == .paused else {
            marker.show(nil)
            return
        }
        let current = word
        let text = (document.text as NSString).substring(with: current)
        if let geometry = document.selectionGeometry {
            lookup = Task { [weak self] in
                // A slow app may take longer to answer than it takes to speak
                // the word. Keep showing the current word even in that case.
                let caption = Task { [weak self] in
                    try await Task.sleep(for: .milliseconds(70))
                    guard let self, !Task.isCancelled, word == current else { return }
                    marker.showCaption(text)
                }
                defer { caption.cancel() }
                let frame = await withTaskCancellationHandler {
                    await geometry.frame(for: current)
                } onCancel: { caption.cancel() }
                guard let self, !Task.isCancelled, word == current else { return }
                if let frame, marker.show(frame) { return }
                marker.showCaption(text)
            }
        } else {
            if let box = document.regions.first(where: { NSIntersectionRange($0.range, current).length > 0 }),
               marker.show(box.frame) { return }
            if readingApp != nil || !NSApp.isActive || section != .reader {
                marker.showCaption(text)
            } else {
                // The visible Reader has an inline highlight of its own.
                marker.show(nil)
            }
        }
    }

    func applicationChanged(_ pid: pid_t?) {
        if let readingApp { markerAllowed = pid == readingApp }
        updateHighlight()
    }

    private func finish() {
        halt()
        state = .finished
        progress = 1
    }

    func togglePlayback() {
        switch state {
        case .playing:
            state = .paused
            engine.pause()
            meter = 0
            lastClock = nil
            usage.flush()
        case .paused:
            state = .playing
            engine.resume()
        case .finished:
            sessionStarted = false
            lastCounted = nil
            playRecording()
        case .idle, .failed: readScreen()
        default: stop()
        }
    }

    func seek(_ fraction: Double) {
        guard fraction.isFinite, state == .playing || state == .paused || state == .finished else { return }
        if fraction >= 1 { finish(); return }
        lookup?.cancel()
        lookup = nil
        word = NSRange(location: 0, length: 0)
        marker.show(nil)
        lastClock = nil
        if state == .finished {
            sessionStarted = false
            lastCounted = nil
            playRecording(at: max(0, fraction))
        } else {
            engine.seek(to: max(0, fraction))
        }
    }

    private func halt() {
        pending?.cancel()
        pending = nil
        lookup?.cancel()
        lookup = nil
        engine.stop()
        word = NSRange(location: 0, length: 0)
        meter = 0
        marker.show(nil)
        lastClock = nil
        usage.flush()
    }

    func stop() {
        halt()
        speechError = false
        preview = false
        sessionStarted = false
        lastCounted = nil
        prepared = nil
        renderProgress = 0
        readingApp = nil
        markerAllowed = true
        document = nil
        state = .idle
        progress = 0
    }

    private func fail(_ message: String) {
        stop()
        state = .failed(message)
    }
}
