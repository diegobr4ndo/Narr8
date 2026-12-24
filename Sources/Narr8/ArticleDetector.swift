import Foundation

/// Finds a passage in Vision's line observations before they leave the Mac.
/// Screen coordinates are in AppKit points, with larger Y values at the top.
enum ArticleDetector {
    private struct Line {
        let text: String
        let range: NSRange
        let frame: CGRect
        let boxes: [TextRegion]
        let letters: Int
        let edge: CGFloat

        var height: CGFloat { frame.height }
        var endsSentence: Bool { text.last.map { ".?!。！？؟…”»".contains($0) } == true }
        var body: Bool { letters >= 21 && frame.width >= height * 6 }
    }

    static func extract(_ document: ReadingDocument) -> ReadingDocument? {
        let lines = observations(document)
        // Use long lines to establish a column. A paragraph's short last line
        // and an inset headline can then be recovered without scoring menus.
        var columns = [[Line]]()
        for line in lines where line.body {
            if let match = columns.lastIndex(where: { group in
                guard let first = group.first, let last = group.last else { return false }
                let step = last.frame.midY - line.frame.midY
                return aligned(line, first) && step > first.height * 0.45 && step < first.height * 7
            }) {
                columns[match].append(line)
            } else {
                columns.append([line])
            }
        }

        // Prose is generally denser and wider than a stack of sidebar links.
        func score(_ column: [Line]) -> CGFloat {
            column.reduce(0) { sum, line in
                sum + CGFloat(line.letters) * min(45, line.frame.width / line.height)
            }
        }
        let passages = columns.filter { column in
            if column.count >= 2 { return true }
            guard let first = column.first else { return false }
            if first.endsSentence { return first.letters >= 32 }
            // A single sentence may wrap onto a final line too short to
            // establish a column on its own. Count that line before rejecting it.
            return lines.contains { line in
                let step = first.frame.midY - line.frame.midY
                return step > first.height * 0.45 && step < first.height * 1.8
                    && aligned(line, first) && line.endsSentence && first.letters + line.letters >= 32
            }
        }
        guard let column = passages.max(by: { score($0) < score($1) }),
              let first = column.first, let last = column.last,
              let widest = column.max(by: { $0.frame.width < $1.frame.width }) else { return nil }

        let body = lines.filter { line in
            guard aligned(line, first), line.frame.midY <= first.frame.midY else { return false }
            if line.frame.midY >= last.frame.midY { return true }
            return last.frame.midY - line.frame.midY <= first.height * 2
                && (!last.endsSentence || line.endsSentence)
        }
        guard let top = body.first else { return nil }

        // A title may be centred, larger, and span more than one line.
        let titles = lines.filter { line in
            let gap = line.frame.minY - top.frame.maxY
            return gap >= 0 && gap <= top.height * 7 && line.height >= top.height * 1.15
                && (abs(line.edge - top.edge) < top.height * 2 ||
                    abs(line.frame.midX - widest.frame.midX) < widest.frame.width * 0.22)
        }.suffix(2)
        return assemble(Array(titles) + body, width: widest.frame.width, document: document)
    }

    private static func aligned(_ line: Line, _ reference: Line) -> Bool {
        let ratio = line.height / reference.height
        return (0.72...1.32).contains(ratio) && abs(line.edge - reference.edge) <= reference.height * 2
    }

    private static let controls: Set<String> = [
        "home", "menu", "search", "sign in", "log in", "sign up", "subscribe", "share", "save",
        "advertisement", "advertising", "sponsored", "read more", "related stories", "more stories",
        "comments", "accept all", "reject all", "manage cookies", "skip to content", "privacy policy"
    ]

    private static func observations(_ document: ReadingDocument) -> [Line] {
        let boxes = document.regions.sorted { $0.range.location < $1.range.location }
        var index = 0
        var lines = [Line]()
        let source = document.text as NSString
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: .byLines) {
            fragment, raw, _, _ in
            guard let text = fragment?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            let label = text.lowercased()
            guard !controls.contains(label), !label.hasPrefix("https://"), !label.hasPrefix("http://"),
                  !label.hasPrefix("www."), !label.hasPrefix("subscribe to "), !label.hasPrefix("sign in to "),
                  !label.hasPrefix("we use cookies"), !label.contains(" | ") else { return }

            let range = source.range(of: text, options: .literal, range: raw)
            while index < boxes.count && NSMaxRange(boxes[index].range) <= range.location { index += 1 }
            var frame = CGRect.null
            var marks = [TextRegion]()
            for box in boxes[index...] {
                if box.range.location >= NSMaxRange(range) { break }
                let overlap = NSIntersectionRange(box.range, range)
                guard overlap.length > 0, !box.frame.isEmpty, !box.frame.isInfinite else { continue }
                frame = frame.union(box.frame)
                marks.append(TextRegion(range: overlap, frame: box.frame))
            }
            guard !frame.isNull else { return }

            // Ideographs carry more information per character than alphabetic letters.
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            let count = letters.reduce(0) { $0 + ($1.properties.isIdeographic ? 3 : 1) }
            guard count > 0 else { return }
            let rtl = letters.first.map { (0x0590...0x08FF).contains($0.value) } ?? false
            lines.append(Line(text: text, range: range, frame: frame, boxes: marks,
                              letters: count, edge: rtl ? frame.maxX : frame.minX))
        }
        return lines.sorted {
            $0.frame.midY == $1.frame.midY ? $0.frame.minX < $1.frame.minX : $0.frame.midY > $1.frame.midY
        }
    }

    private static func assemble(_ lines: [Line], width: CGFloat, document: ReadingDocument) -> ReadingDocument {
        var text = ""
        var regions = [TextRegion]()
        var previous: Line?
        var offset = 0
        for line in lines {
            if let prior = previous {
                let wrap = aligned(line, prior) && prior.frame.width > width * 0.72
                    && prior.frame.midY - line.frame.midY < prior.height * 1.8
                let separator = wrap ? (prior.text.hasSuffix("-") ? "" : " ") : "\n"
                text += separator
                offset += separator.utf16.count
            }
            for box in line.boxes {
                let range = NSRange(location: offset + (box.range.location - line.range.location), length: box.range.length)
                regions.append(TextRegion(range: range, frame: box.frame))
            }
            text += line.text
            offset += line.range.length
            previous = line
        }
        return ReadingDocument(text: text, regions: regions, source: document.source, fromDisplay: document.fromDisplay)
    }
}
