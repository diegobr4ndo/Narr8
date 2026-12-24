import Foundation
import NaturalLanguage

/// Sound takes time-limited lines of speech. Ranges always refer to the source
/// UTF-16 text, even when the spoken form spans two lines or spells out a number.
struct SoundScript: Sendable {
    struct Row: Sendable {
        let start: Double
        let end: Double
        let text: String
        let range: NSRange
    }

    let seconds: Double
    let rows: [Row]
    let words: [(start: Double, range: NSRange)]
    let english: Bool

    // Refresh the original voice reference roughly every 20 seconds. Give
    // a complete sentence a little extra room before splitting a thought.
    static let maximumSeconds = 26.0

    static func sections(for text: String) -> [ReadingPlan.Part] {
        let source = text as NSString
        let script = SoundScript(text: text)
        guard !script.rows.isEmpty else { return [] }
        var parts = [ReadingPlan.Part]()
        var start = 0, first = 0
        let rows = script.rows
        while first < rows.count {
            let origin = rows[first].start
            let remaining = script.seconds - origin
            var end = rows.count - 1
            if remaining > maximumSeconds - 0.4 {
                let ideal = remaining / max(2, (remaining / 19.5).rounded())
                var best = Double.infinity
                for i in first..<rows.count - 1 {
                    let length = rows[i].end - origin
                    if length > maximumSeconds - 0.6 && i > first { break }
                    let endsSentence = rows[i].text.last.map { ".!?。！？”.’".contains($0) } ?? false
                    let penalty = abs(length - ideal) + (endsSentence ? 0 : 3.5)
                        + max(0, 11 - min(length, remaining - length)) * 2
                    if penalty < best { best = penalty; end = i }
                }
            }
            var stop = end == rows.count - 1 ? source.length : NSMaxRange(rows[end].range)
            // Re-tokenizing a boundary can change timing. Never submit more
            // than the cap, or bisect a UTF-16 range to fill a time slot.
            while end > first {
                let candidate = source.substring(with: NSRange(location: start, length: stop - start))
                if SoundScript(text: candidate).seconds <= maximumSeconds { break }
                end -= 1
                stop = NSMaxRange(rows[end].range)
            }
            let range = NSRange(location: start, length: stop - start)
            parts.append(.init(text: source.substring(with: range), range: range))
            start = stop
            first = end + 1
        }
        return parts
    }

    init(text: String) {
        let cleaned = SpeechText(text)
        let source = cleaned.string as NSString
        let isEnglish = NLLanguageRecognizer.dominantLanguage(for: String(cleaned.string.prefix(4096))) == .english
        english = isEnglish
        var transcript = [Row]()
        var timeline = [(start: Double, range: NSRange)]()
        var clock = 0.18

        func append(_ range: NSRange, pieces: [NSRange], pause: Double) {
            let raw = source.substring(with: range)
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let actual = source.range(of: trimmed, options: .literal, range: range)
            let line = trimmed.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let spoken = isEnglish ? SpokenEnglish.expand(line) : line
            let duration = Self.rowDuration(spoken)
            if duration > 12, pieces.count >= 2 {
                // Spelling out amounts can turn a few tokens into an entire
                // paragraph. Divide only at whitespace, away from a clock
                // suffix, so separate rows never split a number or compound.
                let candidates = (1..<pieces.count).filter { i in
                    let end = NSMaxRange(pieces[i-1])
                    let gap = source.substring(with: NSRange(location: end, length: pieces[i].location - end))
                    let next = source.substring(with: pieces[i]).lowercased()
                    return gap.contains(where: \.isWhitespace) && !["am", "pm", "a.m", "p.m"].contains(next)
                }
                if let split = candidates.min(by: { abs($0 * 2 - pieces.count) < abs($1 * 2 - pieces.count) }) {
                    let gapStart = NSMaxRange(pieces[split-1])
                    let gapRange = NSRange(location: gapStart, length: pieces[split].location - gapStart)
                    let cut = source.rangeOfCharacter(from: .whitespacesAndNewlines, range: gapRange).location
                    append(NSRange(location: range.location, length: cut - range.location),
                           pieces: Array(pieces[..<split]), pause: 0.04)
                    append(NSRange(location: cut, length: NSMaxRange(range) - cut),
                           pieces: Array(pieces[split...]), pause: pause)
                    return
                }
            }
            let weights = pieces.map { Self.duration(of: source.substring(with: $0)) }
            let scale = duration / max(0.01, weights.reduce(0, +))
            var time = clock
            for (index, token) in pieces.enumerated() {
                timeline.append((time, cleaned.originalRange(token)))
                time += weights[index] * scale
            }
            transcript.append(Row(start: clock, end: clock + duration, text: spoken,
                                  range: cleaned.originalRange(actual)))
            clock += duration + pause
        }

        for sentence in cleaned.sentences {
            var tokens = [NSRange]()
            source.enumerateSubstrings(in: sentence, options: [.byWords, .substringNotRequired]) {
                _, range, _, _ in tokens.append(range)
            }
            var begin = sentence.location, first = 0, elapsed = 0.0
            for index in tokens.indices.dropLast() {
                let token = tokens[index]
                elapsed += Self.duration(of: source.substring(with: token))
                let next = tokens[index + 1]
                let gap = source.substring(with: NSRange(location: NSMaxRange(token),
                                                         length: next.location - NSMaxRange(token)))
                let clause = gap.contains { ",;:،、，；：—".contains($0) }
                let space = gap.firstIndex(where: \.isWhitespace)
                let dense = Self.isDenseCharacter(source.substring(with: token).last!)
                guard space != nil || dense || clause && !gap.contains(where: { ":,".contains($0) }),
                      (clause && elapsed >= 3.0 || elapsed >= 7.5),
                      tokens.count - index > 3 else { continue }
                let cut = NSMaxRange(token) + gap[..<(space ?? gap.endIndex)].utf16.count
                append(NSRange(location: begin, length: cut - begin), pieces: Array(tokens[first...index]),
                       pause: clause ? 0.16 : 0.04)
                begin = cut
                first = index + 1
                elapsed = 0
            }
            append(NSRange(location: begin, length: NSMaxRange(sentence) - begin),
                   pieces: Array(tokens[first...]), pause: 0.32)
        }
        rows = transcript
        words = timeline
        seconds = transcript.isEmpty ? 0 : (clock * 10).rounded(.up) / 10
    }

    func word(at fraction: Double) -> NSRange? {
        guard fraction.isFinite, !words.isEmpty else { return nil }
        let position = min(1, max(0, fraction))
        var lo = 0, hi = words.count
        while lo < hi {
            let middle = (lo + hi) / 2
            if words[middle].start / seconds <= position { lo = middle + 1 }
            else { hi = middle }
        }
        return words[max(0, lo - 1)].range
    }

    private static func rowDuration(_ text: String) -> Double {
        var duration = 0.0
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            guard let word else { return }
            duration += Self.duration(of: word)
            if !word.contains(where: isDenseCharacter) { count += 1 }
        }
        let punctuation = text.filter { ",;:،、，；：—".contains($0) }.count
        return max(0.78, duration, 0.39 * Double(count)) + 0.10 * Double(punctuation)
    }

    private static func isDenseCharacter(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7A3, 0x20000...0x323AF: return true
        default: return false
        }
    }

    private static func duration(of word: String) -> Double {
        let count = Double(word.count)
        if word.contains(where: isDenseCharacter) { return 0.205 * count }
        if word.allSatisfy(\.isNumber) { return min(6, 0.24 + 0.18 * count) }
        return min(2.4, 0.22 + 0.041 * count)
    }
}

/// Flatten single line wraps before sentence detection. Preserve offsets
/// instead of trying to search the screen again for a repeated word.
private struct SpeechText {
    let string: String
    private let offsets: [Int]

    init(_ text: String) {
        let original = text as NSString
        let full = NSRange(location: 0, length: original.length)
        var result = "", map = [Int](), cursor = 0
        func copy(to end: Int) {
            let range = NSRange(location: cursor, length: end - cursor)
            result += original.substring(with: range)
            map.append(contentsOf: cursor..<end)
        }
        let joins = Self.wraps.matches(in: text, range: full)
        for match in joins {
            let r = match.range
            copy(to: r.location)
            let wrap = original.substring(with: r)
            if wrap.first != "\u{00AD}" && wrap.first != "-" && wrap.first != "\u{2010}" {
                // Treat the original visual line endings as spaces. Preserve
                // paragraph breaks for sentence segmentation.
                let value = wrap.filter(\.isNewline).count > 1 ? "\n" : " "
                result += value
                map.append(r.location)
            }
            cursor = NSMaxRange(r)
        }
        copy(to: original.length)
        string = result
        offsets = map
    }

    private static let wraps = try! NSRegularExpression(
        pattern: #"(?<=\p{L})[-\x{2010}\x{00AD}]\h*\R\h*(?=\p{Ll})|\x{00AD}|(?:\h*\R\h*)+"#)

    func originalRange(_ range: NSRange) -> NSRange {
        let start = offsets[range.location]
        return NSRange(location: start, length: offsets[NSMaxRange(range) - 1] + 1 - start)
    }

    var sentences: [NSRange] {
        let value = string as NSString
        var result = [NSRange]()
        var carry: Int?
        value.enumerateSubstrings(in: NSRange(location: 0, length: value.length),
                                  options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            let body = value.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return }
            let last = body.split(whereSeparator: \.isWhitespace).last?.lowercased() ?? ""
            if ["dr.", "mr.", "mrs.", "ms.", "prof.", "sr.", "jr.", "e.g.", "i.e."].contains(last) {
                if carry == nil { carry = range.location }
                return
            }
            let start = carry ?? range.location
            result.append(NSRange(location: start, length: NSMaxRange(range) - start))
            carry = nil
        }
        if let carry { result.append(NSRange(location: carry, length: value.length - carry)) }
        return result
    }
}
