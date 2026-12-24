import AppKit
import XCTest
@testable import Narr8

final class HighlightTests: XCTestCase {
    private let display = CGRect(x: -1440, y: -120, width: 1440, height: 900)

    func testMarkerClipsToSecondaryScreenAndRejectsBadGeometry() {
        let edge = CGRect(x: -1442, y: 128, width: 36, height: 20)
        XCTAssertEqual(Highlight.markerFrame(edge, screens: [display]),
                       CGRect(x: -1440, y: 125, width: 38, height: 26))
        for invalid in [CGRect.zero, .infinite, .null, display, CGRect(x: 55, y: 300, width: 80, height: 16)] {
            XCTAssertNil(Highlight.markerFrame(invalid, screens: [display]))
        }
    }

    func testCaptionAvoidsPlayerAndBoundsLongWords() {
        let player = CGRect(x: -921, y: -96, width: 402, height: 106)
        let caption = Highlight.captionFrame(textWidth: 900, screen: display, avoiding: player)
        XCTAssertTrue(display.contains(caption))
        XCTAssertEqual(caption.midX, display.midX)
        XCTAssertEqual(caption.minY, player.maxY + 12)
        XCTAssertEqual(caption.width, 380)
        let free = Highlight.captionFrame(textWidth: 24, screen: display, avoiding: player.offsetBy(dx: 0, dy: 230))
        XCTAssertEqual(free.minY, display.minY + 24)
    }

    @MainActor
    func testHighContrastMarkerAndCaptionDrawOffscreen() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 42,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 32))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let view = HighlightCanvas(frame: CGRect(x: 0, y: 0, width: 128, height: 42))
        view.draw(view.bounds)
        let center = try XCTUnwrap(bitmap.colorAt(x: 64, y: 21))
        XCTAssertEqual(center.alphaComponent, 0.38, accuracy: 0.02)
        XCTAssertGreaterThan(center.redComponent, center.blueComponent)
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 64, y: 1)).alphaComponent, 0.8)
        view.caption = "Read"
        view.draw(view.bounds)
        XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 10, y: 21)).redComponent, 0.2)
        let row = (39...89).compactMap { bitmap.colorAt(x: $0, y: 21)?.redComponent }
        XCTAssertTrue(row.contains { $0 > 0.8 })
        XCTAssertTrue(row.contains { $0 < 0.2 })
    }
}
