import Accelerate
import AVFoundation

/// Short-lived measurements for matching the volume of adjacent recordings
/// and flagging large, sustained changes in their pitch.
struct NarrationProfile {
    private let level: Float
    private let peak: Float
    private typealias Pitch = (low: Float, median: Float, high: Float)
    private let pitch: Pitch?
    let changesMidReading: Bool

    // One value per 50 ms, nil for silence and unvoiced sounds.
    init(level: Float, peak: Float, pitches: [Float?]) {
        self.level = level
        self.peak = peak
        pitch = Self.measure(pitches[...])
        // Compare sustained extremes over separate three-second intervals.
        // A brief inflection, silence or a few octave errors should not trip it.
        let windows = stride(from: 0, through: pitches.count - 60, by: 30).compactMap { start -> (Int, Pitch)? in
            let slice = pitches[start..<(start + 60)]
            guard let p = Self.measure(slice),
                  slice.prefix(25).compactMap({ $0 }).count >= 5,
                  slice.suffix(25).compactMap({ $0 }).count >= 5 else { return nil }
            return (start, p)
        }
        changesMidReading = windows.contains { start, a in
            windows.contains { end, b in
                guard end - start >= 60 else { return false }
                let (low, high) = a.median < b.median ? (a, b) : (b, a)
                return high.median > low.median * 1.65 && high.low > low.high * 1.1
            }
        }
    }

    private static func measure(_ frames: ArraySlice<Float?>) -> Pitch? {
        let hz = frames.compactMap { $0 }.sorted()
        guard hz.count >= 16, hz.count * 5 >= frames.count else { return nil }
        return (hz[hz.count / 5], hz[hz.count / 2], hz[hz.count * 4 / 5])
    }

    static func read(_ url: URL) -> Self? {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8_000...192_000).contains(rate), (1...2).contains(format.channelCount) else { return nil }
        let size = AVAudioFrameCount(rate / 20) // 50 ms
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { return nil }
        var peak: Float = 0
        var levels = [Float]()
        var pitches = [Float?]()
        while file.framePosition < file.length {
            let n = AVAudioFrameCount(min(Int64(size), file.length - file.framePosition))
            guard !Task.isCancelled, (try? file.read(into: block, frameCount: n)) != nil,
                  let samples = block.floatChannelData, block.frameLength > 0 else { return nil }
            let frames = vDSP_Length(block.frameLength)
            var level: Float = 0
            for channel in 0..<Int(format.channelCount) {
                var high: Float = 0, rms: Float = 0
                vDSP_maxmgv(samples[channel], 1, &high, frames)
                vDSP_rmsqv(samples[channel], 1, &rms, frames)
                guard high.isFinite && rms.isFinite else { return nil }
                peak = max(peak, high)
                level = max(level, rms)
            }
            levels.append(level)
            pitches.append(level > 0.001 && block.frameLength == size
                ? frequency(samples[0], count: Int(size), rate: Int(rate)) : nil)
        }
        guard !levels.isEmpty else { return nil }
        let level = levels.sorted()[levels.count * 3 / 4]
        guard level > 0.001 else { return nil }
        for index in levels.indices where levels[index] < level * 0.25 { pitches[index] = nil }
        return Self(level: level, peak: peak, pitches: pitches)
    }

    func gain(matching reference: Self) -> Float {
        let ratio = reference.level / level
        guard ratio < 0.84 || ratio > 1.19 else { return 1 }
        // Limit the adjustment to ±3 dB and avoid boosting peaks into clipping.
        return min(max(0.71, ratio), 1.41, 0.98 / peak)
    }

    func shifts(from reference: Self) -> Bool {
        guard let a = pitch, let b = reference.pitch else { return false }
        let (low, high) = a.median < b.median ? (a, b) : (b, a)
        return high.median > low.median * 1.5 && high.low > low.high
    }

    // Average down to roughly 6 kHz, then find the first strong peak in
    // normalized autocorrelation. Reject unvoiced or ambiguous windows.
    private static func frequency(_ samples: UnsafePointer<Float>, count: Int, rate: Int) -> Float? {
        let stride = rate / 6_000
        let hz = rate / stride
        var x = [Float](repeating: 0, count: count / stride)
        for i in x.indices {
            for j in 0..<stride { x[i] += samples[i * stride + j] }
        }
        let mean = x.reduce(0, +) / Float(x.count)
        for i in x.indices { x[i] -= mean }
        let lags = hz / 380...hz / 65
        var scores = [Float](repeating: 0, count: lags.upperBound + 2)
        for lag in (lags.lowerBound - 1)...(lags.upperBound + 1) {
            var product: Float = 0, a: Float = 0, b: Float = 0
            for i in lag..<x.count {
                let u = x[i], v = x[i - lag]
                product += u * v
                a += u * u
                b += v * v
            }
            if a * b > 0 { scores[lag] = product / sqrt(a * b) }
        }
        let threshold = max(0.7, (scores.max() ?? 0) * 0.92)
        guard let lag = lags.first(where: {
            scores[$0] >= threshold && scores[$0] > scores[$0 - 1] && scores[$0] >= scores[$0 + 1]
        }) else { return nil }
        return Float(hz) / Float(lag)
    }
}
