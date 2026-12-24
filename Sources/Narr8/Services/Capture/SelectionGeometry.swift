import AppKit
@preconcurrency import ApplicationServices

/// Resolve UTF-16 offsets on the original element, off the main actor. A slow
/// response must not queue a backlog of lookups for words already spoken.
actor SelectionGeometry {
    private let element: AXUIElement
    private let window: AXUIElement?
    private let start: Int
    private let text: NSString
    private let primaryHeight: CGFloat

    init(element: AXUIElement, window: AXUIElement?, start: Int, text: String, primaryHeight: CGFloat) {
        self.element = element
        self.window = window
        self.start = start
        self.text = text as NSString
        self.primaryHeight = primaryHeight
        AXUIElementSetMessagingTimeout(element, 0.1)
        if let window { AXUIElementSetMessagingTimeout(window, 0.1) }
    }

    func frame(for word: NSRange) -> CGRect? {
        guard !Task.isCancelled,
              let range = Self.absolute(word, start: start, length: text.length) else { return nil }
        let viewport = Self.attributes(of: element, names: [
            kAXPositionAttribute, kAXSizeAttribute, kAXVisibleCharacterRangeAttribute, kAXSubroleAttribute
        ])
        if let viewport {
            if viewport[3] as? String == kAXSecureTextFieldSubrole { return nil }
            var visible = CFRange()
            if Self.read(viewport[2], type: .cfRange, into: &visible),
               visible.location >= 0, visible.length > 0, visible.location <= Int.max - visible.length,
               NSIntersectionRange(range, NSRange(location: visible.location, length: visible.length)).length == 0 {
                return nil
            }
        }
        guard !Task.isCancelled,
              let box = Self.wordBounds(range, in: text, relative: word, query: bounds) else { return nil }
        var clips: [CGRect] = []
        if let viewport, let frame = Self.rect(viewport) { clips.append(frame) }
        if let window, let attributes = Self.attributes(of: window, names: [kAXPositionAttribute, kAXSizeAttribute]),
           let frame = Self.rect(attributes) { clips.append(frame) }
        guard !Task.isCancelled, let clipped = Self.clipped(box, to: clips) else { return nil }
        return ScreenReader.appKitRect(clipped, primaryHeight: primaryHeight)
    }

    private func bounds(_ range: NSRange) -> CGRect? {
        var range = CFRange(location: range.location, length: range.length)
        var value: CFTypeRef?
        var rect = CGRect.zero
        guard !Task.isCancelled, let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(
                element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &value
              ) == .success, let value, Self.read(value, type: .cgRect, into: &rect) else { return nil }
        return rect
    }

    private static func attributes(of element: AXUIElement, names: [String]) -> [AnyObject]? {
        var result: CFArray?
        guard !Task.isCancelled,
              AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == names.count else { return nil }
        return values
    }

    private static func read<T>(_ value: AnyObject, type: AXValueType, into output: inout T) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let ax = value as! AXValue
        return AXValueGetType(ax) == type && withUnsafeMutablePointer(to: &output) { AXValueGetValue(ax, type, $0) }
    }

    private static func rect(_ attributes: [AnyObject]) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard read(attributes[0], type: .cgPoint, into: &origin),
              read(attributes[1], type: .cgSize, into: &size) else { return nil }
        let rect = CGRect(origin: origin, size: size)
        return valid(rect) ? rect : nil
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite &&
            rect.size.width > 0 && rect.size.height > 0 && !rect.isInfinite
    }

    static func absolute(_ word: NSRange, start: Int, length: Int) -> NSRange? {
        guard start >= 0, length > 0, start <= Int.max - length,
              word.location >= 0, word.length > 0, word.location <= length - word.length else { return nil }
        return NSRange(location: start + word.location, length: word.length)
    }

    static func clipped(_ box: CGRect, to frames: [CGRect]) -> CGRect? {
        guard valid(box) else { return nil }
        let visible = frames.reduce(box) { $0.intersection($1) }
        return valid(visible) ? visible : nil
    }

    // Some controls return no box or a full line for a word. Query the first
    // and last graphemes instead, without splitting emoji or combining marks.
    static func wordBounds(_ range: NSRange, in text: NSString, relative: NSRange,
                           query: (NSRange) -> CGRect?) -> CGRect? {
        func plausible(_ frame: CGRect, count: Int) -> Bool {
            valid(frame) && frame.width <= 2 * frame.height * CGFloat(count)
        }
        if let frame = query(range), plausible(frame, count: range.length) { return frame }
        let first = text.rangeOfComposedCharacterSequence(at: relative.location)
        let last = text.rangeOfComposedCharacterSequence(at: NSMaxRange(relative) - 1)
        let offset = range.location - relative.location
        guard first != last,
              let a = query(NSRange(location: offset + first.location, length: first.length)),
              let b = query(NSRange(location: offset + last.location, length: last.length)),
              plausible(a, count: 1), plausible(b, count: 1),
              abs(a.midY - b.midY) <= max(a.height, b.height) / 2 else { return nil }
        let word = a.union(b)
        return plausible(word, count: range.length) ? word : nil
    }
}
