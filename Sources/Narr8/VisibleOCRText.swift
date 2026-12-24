import Foundation
@preconcurrency import ApplicationServices

/// A screen line may have an exact, accessible counterpart. Keep Vision's
/// word boxes and replace only plausible spelling errors within those boxes.
struct OCRLine {
    let text: String
    let words: [NSRange]

    init(_ text: String) {
        self.text = text
        let source = text as NSString
        var ranges = [NSRange]()
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length),
                                   options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            ranges.append(range)
        }
        words = ranges
    }

    func corrected(using visibleText: String) -> OCRLine {
        guard visibleText != text, !visibleText.contains(where: \.isNewline),
              words.count >= 4, words.count <= 100 else { return self }
        let native = OCRLine(visibleText)
        guard native.words.count == words.count else { return self }
        let result = NSMutableString(string: text)
        var changes = 0
        for (old, new) in zip(words, native.words).reversed() {
            let guess = (text as NSString).substring(with: old)
            let exact = (visibleText as NSString).substring(with: new)
            if guess == exact { continue }
            changes += 1
            // Never add text, numbers or punctuation from a different layout,
            // a changed page or a document behind the recognized line.
            guard changes * 4 <= words.count, exact.allSatisfy(\.isLetter),
                  abs(guess.count - exact.count) <= 2,
                  guess.first == exact.first || guess.last == exact.last else { return self }
            result.replaceCharacters(in: old, with: exact)
        }
        return changes == 0 ? self : OCRLine(result as String)
    }
}

/// Limit native spelling checks to visible lines of a focused text area in
/// the captured window. Never read the whole value or traverse other controls.
struct VisibleOCRText {
    private let area: AXUIElement
    private let visible: CFRange
    private let deadline: ContinuousClock.Instant

    init?(pid: pid_t, windowFrame: CGRect) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        guard let element = Self.element(app, kAXFocusedUIElementAttribute),
              Self.value(element, kAXRoleAttribute) as? String == kAXTextAreaRole,
              Self.value(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let window = Self.element(element, kAXWindowAttribute),
              let focused = Self.element(app, kAXFocusedWindowAttribute), CFEqual(window, focused) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero, range = CFRange()
        guard Self.unpack(Self.value(window, kAXPositionAttribute), .cgPoint, &origin),
              Self.unpack(Self.value(window, kAXSizeAttribute), .cgSize, &size),
              abs(origin.x - windowFrame.minX) < 2, abs(origin.y - windowFrame.minY) < 2,
              abs(size.width - windowFrame.width) < 2, abs(size.height - windowFrame.height) < 2,
              Self.unpack(Self.value(element, kAXVisibleCharacterRangeAttribute), .cfRange, &range),
              range.location >= 0, range.length > 0, range.location <= Int.max - range.length else { return nil }
        area = element
        visible = range
        deadline = .now.advanced(by: .milliseconds(250))
    }

    func line(at box: CGRect) -> String? {
        guard !Task.isCancelled, ContinuousClock.now < deadline, !box.isEmpty else { return nil }
        var point = CGPoint(x: box.midX, y: box.midY)
        var index = CFRange(), range = CFRange(), bounds = CGRect.zero
        guard let pixel = AXValueCreate(.cgPoint, &point),
              Self.unpack(Self.value(area, kAXRangeForPositionParameterizedAttribute, pixel), .cfRange, &index),
              index.location >= visible.location, index.location < visible.location + visible.length,
              let number = Self.value(area, kAXLineForIndexParameterizedAttribute, index.location as NSNumber) as? NSNumber,
              let line = Self.value(area, kAXRangeForLineParameterizedAttribute, number),
              Self.unpack(line, .cfRange, &range), range.location >= visible.location,
              (1...512).contains(range.length), range.location <= visible.location + visible.length - range.length,
              Self.unpack(Self.value(area, kAXBoundsForRangeParameterizedAttribute, line), .cgRect, &bounds),
              Self.matches(bounds, box), !Task.isCancelled, ContinuousClock.now < deadline,
              let string = Self.value(area, kAXStringForRangeParameterizedAttribute, line) as? String,
              string.utf16.count == range.length else { return nil }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(_ bounds: CGRect, _ box: CGRect) -> Bool {
        bounds.contains(CGPoint(x: box.midX, y: box.midY)) && bounds.height <= box.height * 2 &&
        abs(bounds.minX - box.minX) <= box.height && abs(bounds.maxX - box.maxX) <= box.height
    }

    private static func element(_ target: AXUIElement, _ name: String) -> AXUIElement? {
        guard let result = value(target, name), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        let element = result as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        return element
    }

    private static func value(_ target: AXUIElement, _ name: String, _ parameter: CFTypeRef? = nil) -> CFTypeRef? {
        var result: CFTypeRef?
        let status: AXError
        if let parameter {
            status = AXUIElementCopyParameterizedAttributeValue(target, name as CFString, parameter, &result)
        } else {
            status = AXUIElementCopyAttributeValue(target, name as CFString, &result)
        }
        return status == .success ? result : nil
    }

    private static func unpack<T>(_ raw: CFTypeRef?, _ kind: AXValueType, _ result: inout T) -> Bool {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        let value = raw as! AXValue
        return AXValueGetType(value) == kind && withUnsafeMutablePointer(to: &result) { AXValueGetValue(value, kind, $0) }
    }
}
