import Foundation

/// Compare a completed recording with the source. Only align words in order,
/// so repeated phrases get different times. Never substitute recognized text
/// into the document or send the recognition result back to the service.
struct SpeechAlignment {
    let unreliable: Bool
    let hasExtraWords: Bool
    let markers: [WordCue]

    init(text: String, script: SoundScript, heard: [HeardWord]) {
        let source = text as NSString
        let original = script.words.map { source.substring(with: $0.range) }
        let expected = original.map(Self.key)
        let actual = heard.map { Self.key($0.text) }
        let n = expected.count, m = actual.count
        guard n > 0, n <= 256, m <= 512 else {
            unreliable = m > 512
            hasExtraWords = m > 512
            markers = []
            return
        }

        // Find the longest common subsequence. Unknown timings between
        // matched words are interpolated, not used to move later cues.
        var counts = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in (0..<n).reversed() {
            for j in (0..<m).reversed() {
                counts[i][j] = expected[i] == actual[j] ? counts[i + 1][j + 1] + 1
                    : max(counts[i + 1][j], counts[i][j + 1])
            }
        }
        var pairs = [(Int, Int)]()
        var i = 0, j = 0
        while i < n, j < m {
            if expected[i] == actual[j] {
                pairs.append((i, j))
                i += 1
                j += 1
            } else if counts[i + 1][j] > counts[i][j + 1] { i += 1 }
            else { j += 1 }
        }

        // Ignore isolated spelling, proper-name and formatting differences.
        // Speech recognition frequently writes "1st", "$12" and "NASA"
        // where the narrator said several words.
        let matched = Set(pairs.map { $0.0 })
        var missed = 0, run = 0, longest = 0, ordinary = 0
        for index in original.indices {
            let word = original[index]
            guard word.allSatisfy(\.isLetter), word == word.lowercased() else { run = 0; continue }
            ordinary += 1
            if matched.contains(index) { run = 0 }
            else { missed += 1; run += 1; longest = max(longest, run) }
        }
        let extra = max(0, m - max(n, script.rows.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }))
        hasExtraWords = extra >= 4 && extra * 8 >= n
        unreliable = m == 0 || (n >= 4 && pairs.count * 2 < n && ordinary >= n / 2) ||
            longest >= 4 || (missed >= 3 && missed * 6 >= ordinary) ||
            hasExtraWords

        guard !unreliable, pairs.count * 2 >= n else { markers = []; return }
        var cues = [WordCue]()
        var previous = -1, previousTime = 0.0
        for (index, h) in pairs {
            let time = heard[h].seconds
            guard time.isFinite, time >= 0, index == 0 || time > previousTime else { continue }
            if index > previous + 1 {
                for k in (previous + 1)..<index {
                    let t = Double(k - previous) / Double(index - previous)
                    cues.append(WordCue(seconds: previousTime + t * (time - previousTime), range: script.words[k].range))
                }
            }
            cues.append(WordCue(seconds: time, range: script.words[index].range))
            previous = index
            previousTime = time
        }
        // The last unrecognized word(s) still need a highlight.
        if previous >= 0 {
            for k in (previous + 1)..<n {
                let delta = script.words[k].start - script.words[previous].start
                cues.append(WordCue(seconds: previousTime + delta, range: script.words[k].range))
            }
        }
        markers = cues
    }

    private static let aliases = [
        "dr": "doctor", "mr": "mister", "mrs": "missus", "prof": "professor",
        "1st": "first", "2nd": "second", "3rd": "third", "4th": "fourth",
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five",
        "6": "six", "7": "seven", "8": "eight", "9": "nine", "10": "ten",
        "11": "eleven", "12": "twelve"
    ]

    private static func key(_ word: String) -> String {
        let bare = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return aliases[bare] ?? bare
    }
}
