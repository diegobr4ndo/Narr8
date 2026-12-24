import Foundation

/// All offsets are UTF-16, like Accessibility and AVSpeechSynthesizer.
struct ReadingPlan {
    struct Part {
        let text: String
        let range: NSRange
    }

    let parts: [Part]
    let length: Int

    init(_ text: String, limit: Int = 780) {
        let value = text as NSString
        length = value.length
        var result: [Part] = []
        var start = 0
        let sentence = CharacterSet(charactersIn: ".!?。！？\n")
        while start < value.length {
            var end = min(start + max(limit, 1), value.length)
            if end < value.length {
                let safeEnd = value.rangeOfComposedCharacterSequence(at: end).location
                end = safeEnd > start ? safeEnd : NSMaxRange(value.rangeOfComposedCharacterSequence(at: start))
                let minEnd = start + (end - start) / 2
                let tail = NSRange(location: minEnd, length: end - minEnd)
                for separators in [sentence, .whitespacesAndNewlines] {
                    let spot = value.rangeOfCharacter(from: separators, options: .backwards, range: tail)
                    if spot.location != NSNotFound {
                        end = NSMaxRange(value.rangeOfComposedCharacterSequence(at: spot.location))
                        break
                    }
                }
            }
            let range = NSRange(location: start, length: end - start)
            let part = value.substring(with: range)
            if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(Part(text: part, range: range))
            }
            start = end
        }
        parts = result
    }

    func position(at fraction: Double) -> (index: Int, local: Double)? {
        guard !parts.isEmpty, fraction.isFinite else { return nil }
        let offset = max(0, min(1, fraction)) * Double(length)
        let index = parts.firstIndex { Double(NSMaxRange($0.range)) / Double(length) > fraction } ?? parts.count - 1
        let range = parts[index].range
        return (index, max(0, min(1, (offset - Double(range.location)) / Double(range.length))))
    }

    func progress(part index: Int, fraction: Double) -> Double {
        let range = parts[index].range
        return (Double(range.location) + Double(range.length) * fraction) / Double(length)
    }
}
