import Foundation

/// For the spoken copy of an English transcript only. Keep the source string
/// intact for highlighting. Unrecognised forms pass through unchanged.
enum SpokenEnglish {
    private static let titles = [
        "Dr.": "Doctor", "Mr.": "Mister", "Mrs.": "Missus", "Ms.": "Ms", "Prof.": "Professor"
    ]

    private static let pattern: NSRegularExpression = {
        let integer = #"(?:[1-9][0-9]{0,2}(?:,[0-9]{3}){1,3}|[1-9][0-9]{0,11}|0)"#
        // Consume web addresses, paths and email tokens first, even when
        // they embed complete words or currency amounts.
        let protected = #"(?<!\S)\S*(?:[/@\\=]|\?\w)\S*"#
        let amount = #"[$€]"# + integer + #"(?:\.[0-9]{2})?"#
        let percent = integer + #"(?:\.[0-9]{1,6})?%"#
        let clock = #"(?:0?[1-9]|1[0-2])(?::[0-5][0-9])?[ \u00A0]*(?i:[ap](?:\.m\.|m))"#
        let title = #"(?:Dr|Mr|Mrs|Ms|Prof)\.(?=[ \u00A0]+\p{Lu}\p{Ll})"#
        let initials = #"(?:AI|API|HTML|TTS|FBI|USA|UK|EU|CEO|GDP|PDF|CPU|GPU|USB|BBC|NYC)"#
        // Never consume a prefix of a larger amount or a suffix of a
        // malformed time, decimal, grouped number or identifier.
        let before = #"(?<![\w.$€£¥@#%+\-−–:])(?<![0-9][.,])"#
        let after = #"(?![\w$€£¥@#%+\-−–]|[.,:]\w)"#
        let body = [amount, percent, clock, title, initials].joined(separator: "|")
        return try! NSRegularExpression(pattern: protected + "|" + before + "(?:" + body + ")" + after)
    }()

    static func expand(_ text: String) -> String {
        let source = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let numbers = NumberFormatter()
        numbers.numberStyle = .spellOut
        numbers.locale = Locale(identifier: "en_US")
        func words(_ n: Int) -> String { numbers.string(from: n as NSNumber) ?? String(n) }

        func spoken(_ token: String, end: Int) -> String {
            guard !token.contains(where: { "/@\\?=".contains($0) }) else { return token }
            if let title = titles[token] { return title }
            if token.allSatisfy(\.isUppercase) { return token.map(String.init).joined(separator: " ") }
            if token.first == "$" || token.first == "€" {
                let parts = token.dropFirst().replacingOccurrences(of: ",", with: "").split(separator: ".")
                guard let major = Int(parts[0]) else { return token }
                let minor = parts.count == 2 ? Int(parts[1]) ?? 0 : 0
                let unit = token.first == "$" ? "dollar" : "euro"
                let price = words(major) + " " + unit + (major == 1 ? "" : "s")
                guard minor > 0 else { return price }
                let cents = words(minor) + (minor == 1 ? " cent" : " cents")
                return major == 0 && unit == "dollar" ? cents : price + " and " + cents
            }
            if token.last == "%" {
                let parts = token.dropLast().replacingOccurrences(of: ",", with: "").split(separator: ".")
                guard let whole = Int(parts[0]) else { return token }
                let fraction = parts.count == 2
                    ? " point " + parts[1].compactMap(\.wholeNumberValue).map(words).joined(separator: " ") : ""
                return words(whole) + fraction + " percent"
            }

            // Only read a time when am/pm makes the interpretation explicit.
            let clock = token.prefix { $0.isNumber || $0 == ":" }.split(separator: ":")
            guard let digits = clock.first, let hour = Int(digits) else { return token }
            var phrase = words(hour)
            if clock.count == 2, let minutes = Int(clock[1]), minutes > 0 {
                phrase += (minutes < 10 ? " oh " : " ") + words(minutes)
            }
            phrase += token.lowercased().contains("a") ? " A M" : " P M"
            if token.last == "." {
                let tail = source.substring(from: end).drop(while: { $0.isWhitespace })
                if tail.isEmpty || tail.first?.isUppercase == true { phrase += "." }
            }
            return phrase
        }

        var result = ""
        var cursor = 0
        for hit in matches {
            result += source.substring(with: NSRange(location: cursor, length: hit.range.location - cursor))
            cursor = NSMaxRange(hit.range)
            result += spoken(source.substring(with: hit.range), end: cursor)
        }
        return result + source.substring(from: cursor)
    }
}
