import AVFoundation

/// Plays one pre-rendered file. Seeking, rate changes, pause and replay
/// never resubmit text or recreate a speech synthesizer.
@MainActor
final class PlaybackEngine: NSObject, AVAudioPlayerDelegate {
    var onProgress: ((Double, NSRange, Double) -> Void)?
    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?

    private var reading: PreparedReading?
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    func play(_ reading: PreparedReading, speed: Double, position: Double = 0) throws {
        stop()
        let clip = try AVAudioPlayer(contentsOf: reading.files.output)
        clip.enableRate = true
        clip.isMeteringEnabled = true
        clip.delegate = self
        guard clip.duration.isFinite, clip.duration > 0, clip.prepareToPlay() else { throw PlaybackError.unplayable }
        self.reading = reading
        player = clip
        setSpeed(speed)
        clip.currentTime = max(0, min(1, position)) * clip.duration
        guard clip.play() else {
            stop()
            throw PlaybackError.unplayable
        }
        startTicker()
    }

    func pause() {
        ticker?.cancel()
        player?.pause()
        tick()
    }

    func resume() {
        guard let player, player.play() else { return fail() }
        startTicker()
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        reading = nil
    }

    func seek(to fraction: Double) {
        guard fraction.isFinite, let player else { return }
        player.currentTime = max(0, min(1, fraction)) * player.duration
        tick()
    }

    func setSpeed(_ speed: Double) {
        player?.rate = Float(speed.isFinite ? min(2, max(0.5, speed)) : 1)
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func tick() {
        guard let player, let reading else { return }
        let time = player.currentTime
        let fraction = min(1, max(0, time / player.duration))
        player.updateMeters()
        let level = pow(10.0, Double(player.averagePower(forChannel: 0)) / 40.0)
        onProgress?(fraction, reading.word(at: time), player.isPlaying ? min(1, level) : 0)
    }

    private func fail() {
        stop()
        onError?(PlaybackError.unplayable.localizedDescription)
    }

    private enum PlaybackError: LocalizedError {
        case unplayable
        var errorDescription: String? { "Narr8 couldn’t play this audio. Check the audio output and try again." }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, player === self.player else { return }
            if flag { self.onFinish?() } else { self.fail() }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, player === self.player else { return }
            self.fail()
        }
    }
}
