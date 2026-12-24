import AppKit
@preconcurrency import ApplicationServices
import ScreenCaptureKit
import Vision

struct ReadingDocument: Sendable {
    let text: String
    let regions: [TextRegion]
    let source: String
    var fromDisplay = false
    var selectionGeometry: SelectionGeometry? = nil
}

struct TextRegion: Sendable {
    /// UTF-16 offsets into ReadingDocument.text and global AppKit screen coordinates in points.
    let range: NSRange
    let frame: CGRect
}

enum ScreenReaderError: LocalizedError {
    case accessibility, screenRecording, noSelection, protectedField, noWindow, captureFailed, noText

    var errorDescription: String? {
        switch self {
        case .accessibility:
            return "Allow Narr8 in System Settings → Privacy & Security → Accessibility, then select text and try again."
        case .screenRecording:
            return "Allow Narr8 in Privacy & Security → Screen & System Audio Recording, then reopen Narr8."
        case .noSelection:
            return "Highlight text in the active app, or choose Automatic to find the main passage."
        case .protectedField:
            return "Move focus away from the password field before reading."
        case .noWindow:
            return "Click the window you want Narr8 to read, then start reading again."
        case .captureFailed:
            return "Couldn’t capture the active window. Check Screen Recording access and try again."
        case .noText:
            return "Couldn’t find a passage. Enlarge the text or choose Selected Text and highlight a passage."
        }
    }
}

@MainActor
final class ScreenReader {
    func read(mode: ReadingMode) async throws -> ReadingDocument {
        try Task.checkCancellation()
        guard let primary = NSScreen.screens.first else { throw ScreenReaderError.captureFailed }
        let front = NSWorkspace.shared.frontmostApplication

        if AXIsProcessTrusted() {
            if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               let document = try await Self.selection(pid: front.processIdentifier, mode: mode,
                                                       source: front.localizedName ?? "Selection",
                                                       primaryHeight: primary.frame.height) {
                try Task.checkCancellation()
                return document
            }
            if mode == .selectedText { throw ScreenReaderError.noSelection }
        } else if mode == .selectedText {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            throw ScreenReaderError.accessibility
        }

        try Task.checkCancellation()
        guard let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            throw ScreenReaderError.noWindow
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw ScreenReaderError.screenRecording
        }
        let pid = front.processIdentifier
        let (image, bounds, id) = try await capture(pid: pid)
        try Task.checkCancellation()
        let document = try await Self.recognize(image, frame: Self.appKitRect(bounds, primaryHeight: primary.frame.height),
            source: front.localizedName ?? "Active window", nativeSource: AXIsProcessTrusted() ? (pid, bounds) : nil)
        guard currentWindowID(for: pid) == id else { throw ScreenReaderError.noWindow }
        return document
    }

    // Quartz provides front-to-back ordering. Pick the window before checking
    // whether it can be shared so we never silently read a window behind it.
    nonisolated static func frontWindowID(for pid: pid_t, in windows: [[String: Any]]) -> CGWindowID? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let front = windows.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
            $0[kCGWindowLayer as String] as? Int == 0 &&
            ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0
        }
        return front?[kCGWindowNumber as String] as? CGWindowID
    }

    private func currentWindowID(for pid: pid_t) -> CGWindowID? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return Self.frontWindowID(for: pid, in: windows)
    }

    private func capture(pid: pid_t) async throws -> (CGImage, CGRect, CGWindowID) {
        guard let id = currentWindowID(for: pid) else { throw ScreenReaderError.noWindow }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  window.owningApplication?.processID == pid, window.isOnScreen, window.windowLayer == 0,
                  !window.frame.isEmpty, !window.frame.isInfinite else {
                throw ScreenReaderError.noWindow
            }
            // Capture a single window directly. Cropping a display screenshot
            // could include notifications, the overlay, or unrelated apps.
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            config.width = Int((window.frame.width * scale).rounded())
            config.height = Int((window.frame.height * scale).rounded())
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = false
            if #available(macOS 14.2, *) { config.includeChildWindows = false }
            config.showsCursor = false
            try Task.checkCancellation()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard currentWindowID(for: pid) == id else { throw ScreenReaderError.noWindow }
            return (image, window.frame, id)
        } catch let error as ScreenReaderError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw CGPreflightScreenCaptureAccess() ? ScreenReaderError.captureFailed : .screenRecording
        }
    }

    // AX calls can block on another application. Keep them and Vision off the main actor.
    private nonisolated static func selection(pid: pid_t, mode: ReadingMode, source: String,
                                               primaryHeight: CGFloat) async throws -> ReadingDocument? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard let raw = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        if attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            throw ScreenReaderError.protectedField
        }
        // Automatic still checks for password fields, but ignores a stale selection.
        guard mode == .selectedText else { return nil }
        guard let text = attribute(element, kAXSelectedTextAttribute) as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        try Task.checkCancellation()
        var document = ReadingDocument(text: text, regions: [], source: source)
        var range = attribute(element, kAXSelectedTextRangeAttribute)
        if range == nil, let ranges = attribute(element, kAXSelectedTextRangesAttribute) as? [AnyObject],
           ranges.count == 1 { range = ranges.first }
        var selection = CFRange()
        if let range, CFGetTypeID(range) == AXValueGetTypeID(),
           AXValueGetValue(range as! AXValue, .cfRange, &selection),
           selection.location >= 0, selection.length == text.utf16.count {
            var window: AXUIElement?
            if let raw = attribute(element, kAXWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                window = (raw as! AXUIElement)
            }
            // Resolve only the currently spoken word. The selection can be
            // many pages long and the user may scroll after playback starts.
            document.selectionGeometry = SelectionGeometry(
                element: element, window: window, start: selection.location, text: text, primaryHeight: primaryHeight
            )
        }
        return document
    }

    private nonisolated static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    // Both screen capture and Accessibility measure down from the primary display’s top left.
    nonisolated static func appKitRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        var frame = rect
        frame.origin.y = primaryHeight - frame.maxY
        return frame
    }

    /// Small rasterized letters can look like numbers to Vision, especially on
    /// 1× monitors. Give the recognizer more samples without changing the
    /// window bounds used to map each word back to the display. Cap additional
    /// raster memory at 48 MB and keep larger inputs at their native resolution.
    nonisolated static func recognitionImage(_ image: CGImage, frame: CGRect) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0,
              width > 0, height > 0 else { return image }
        let scale = min(3, 3 * frame.width / width, 3 * frame.height / height,
                        sqrt(12_000_000 / (width * height)))
        guard scale >= 1.2,
              let canvas = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        return canvas.makeImage() ?? image
    }

    nonisolated static func recognize(_ image: CGImage, frame: CGRect, source: String,
                                      nativeSource: (pid_t, CGRect)? = nil) async throws -> ReadingDocument {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        // The accurate path can stall indefinitely during model compilation on
        // macOS 27. Keep word-level boxes and run fast OCR at a text-friendly scale.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let raster = recognitionImage(image, frame: frame)
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: raster).perform([request])

        try Task.checkCancellation()
        let native = nativeSource.flatMap { VisibleOCRText(pid: $0.0, windowFrame: $0.1) }
        var text = ""
        var regions: [TextRegion] = []
        var offset = 0
        for observation in request.results ?? [] {
            try Task.checkCancellation()
            guard let candidate = observation.topCandidates(1).first else { continue }
            let original = OCRLine(candidate.string)
            guard !original.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var line = original
            if let native, let (_, bounds) = nativeSource, original.words.count >= 4 {
                let rect = screenRect(observation.boundingBox, in: frame)
                let quartz = appKitRect(rect, primaryHeight: frame.maxY + bounds.minY)
                if let spelling = native.line(at: quartz) { line = original.corrected(using: spelling) }
            }
            if !text.isEmpty {
                text.append("\n")
                offset += 1
            }
            text.append(line.text)
            let count = regions.count
            for (input, output) in zip(original.words, line.words) {
                guard let range = Range(input, in: original.text),
                      let box = try? candidate.boundingBox(for: range), !box.boundingBox.isEmpty else { continue }
                let relative = NSRange(location: output.location + offset, length: output.length)
                regions.append(TextRegion(range: relative, frame: screenRect(box.boundingBox, in: frame)))
            }
            if regions.count == count {
                regions.append(TextRegion(range: NSRange(location: offset, length: line.text.utf16.count),
                                          frame: screenRect(observation.boundingBox, in: frame)))
            }
            offset += line.text.utf16.count
        }
        guard !text.isEmpty else { throw ScreenReaderError.noText }
        return ReadingDocument(text: text, regions: regions, source: source, fromDisplay: true)
    }

    /// Vision and AppKit both use bottom-left origins. Scale in points, independent of Retina resolution.
    nonisolated static func screenRect(_ normalized: CGRect, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + normalized.minX * frame.width, y: frame.minY + normalized.minY * frame.height,
               width: normalized.width * frame.width, height: normalized.height * frame.height)
    }
}
