import AppKit

@MainActor
final class Highlight {
    // A nonactivating panel can still become key when a control accepts focus.
    private final class MarkerPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private lazy var panel: MarkerPanel = {
        let panel = MarkerPanel(contentRect: canvas.bounds, styleMask: [.nonactivatingPanel, .borderless],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        // Sit above floating browser windows and below Narr8's status-bar-level player.
        panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        panel.sharingType = .none
        panel.contentView = canvas
        return panel
    }()
    private lazy var canvas = HighlightCanvas(frame: CGRect(x: 0, y: 0, width: 128, height: 42))
    private var presented = false

    private var player: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.title == "Narr8 Player" }
    }

    /// Returns false when the caller should use a caption instead.
    @discardableResult
    func show(_ rect: CGRect?) -> Bool {
        guard let rect, let frame = Self.markerFrame(rect, screens: NSScreen.screens.map(\.frame)),
              player?.frame.intersects(frame) != true else {
            if presented {
                panel.orderOut(nil)
                canvas.caption = nil
                presented = false
            }
            return false
        }
        present(frame, caption: nil)
        return true
    }

    func showCaption(_ text: String) {
        let word = String(text.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        let player = player
        guard !word.isEmpty, let display = player?.screen ?? NSScreen.main else {
            show(nil)
            return
        }
        let frame = Self.captionFrame(textWidth: HighlightCanvas.textWidth(word),
                                      screen: display.visibleFrame, avoiding: player?.frame)
        present(frame, caption: word)
    }

    private func present(_ frame: CGRect, caption: String?) {
        if panel.isVisible && canvas.caption == caption && panel.frame == frame { return }
        canvas.caption = caption
        panel.setFrame(frame, display: false)
        canvas.needsDisplay = true
        panel.orderFrontRegardless()
        canvas.displayIfNeeded()
        presented = true
    }

    nonisolated static func markerFrame(_ rect: CGRect, screens: [CGRect]) -> CGRect? {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              !rect.isEmpty, !rect.isInfinite else { return nil }
        // Some AX implementations give the whole document as one selection.
        // Avoid covering the window with a giant coloured rectangle.
        let candidates = screens.filter { screen in
            screen.intersects(rect) && rect.height <= screen.height / 4 && rect.width <= screen.width
        }
        return candidates.map { rect.insetBy(dx: -4, dy: -3).integral.intersection($0) }
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    nonisolated static func captionFrame(textWidth: CGFloat, screen: CGRect, avoiding player: CGRect?) -> CGRect {
        let width = min(max(128, ceil(textWidth) + 40), 380, screen.width)
        var frame = CGRect(x: (screen.midX - width / 2).rounded(), y: screen.minY + 24, width: width, height: 42)
        if let player, frame.intersects(player.insetBy(dx: -12, dy: -12)) {
            frame.origin.y = player.maxY + 12
        }
        return frame
    }
}

/// Draw directly into AppKit's backing store. An NSView's layer can be replaced
/// when the content view is attached to its window or changes display scale.
@MainActor
final class HighlightCanvas: NSView {
    var caption: String?
    private static let font = NSFont.systemFont(ofSize: 17, weight: .semibold)
    private let yellow = NSColor(srgbRed: 1, green: 0.86, blue: 0.17, alpha: 1)
    private let ink = NSColor(white: 0.065, alpha: 1)

    static func textWidth(_ word: String) -> CGFloat {
        (word as NSString).size(withAttributes: [.font: font]).width
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        if let word = caption {
            let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 21, yRadius: 21)
            ink.setFill()
            capsule.fill()
            NSColor.white.withAlphaComponent(0.23).setStroke()
            capsule.stroke()
            let width = min(bounds.width - 16, ceil(Self.textWidth(word)) + 20)
            let label = CGRect(x: bounds.midX - width / 2, y: 6, width: width, height: 30)
            yellow.setFill()
            NSBezierPath(roundedRect: label, xRadius: 15, yRadius: 15).fill()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            (word as NSString).draw(in: label.insetBy(dx: 8, dy: 4), withAttributes: [
                .font: Self.font, .foregroundColor: ink, .paragraphStyle: style
            ])
        } else {
            // Contrasting rims keep the mark visible on light and dark pages.
            let mark = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)
            yellow.withAlphaComponent(0.38).setFill()
            mark.fill()
            mark.lineWidth = 3
            ink.withAlphaComponent(0.7).setStroke()
            mark.stroke()
            mark.lineWidth = 1.5
            yellow.setStroke()
            mark.stroke()
        }
    }
}
