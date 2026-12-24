import SwiftUI
import XCTest
@testable import Narr8

final class BrandingTests: XCTestCase {
    @MainActor
    func testMenuBarUsesAnAccessibleTemplate() async {
        let icon = Narr8Logo.menuBarIcon()
        XCTAssertTrue(icon.isValid)
        XCTAssertTrue(icon.isTemplate)
        XCTAssertEqual(icon.accessibilityDescription, "Narr8")
        XCTAssertEqual(icon.size.width, icon.size.height)
        XCTAssertLessThanOrEqual(icon.size.height, 22)
    }

    @MainActor
    func testMarkAndWordmarkAdaptToAppearance() async throws {
        for artwork in [Narr8Logo.Artwork.mark, .wordmark] {
            for scheme in [ColorScheme.light, .dark] {
                let logo = Narr8Logo(artwork: artwork)
                    .frame(width: artwork == .mark ? 48 : 131, height: 48)
                    .environment(\.colorScheme, scheme)
                let image = try XCTUnwrap(ImageRenderer(content: logo).cgImage)
                let bitmap = NSBitmapImageRep(cgImage: image)
                let pixels = (0..<bitmap.pixelsWide).compactMap {
                    bitmap.colorAt(x: $0, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
                }
                let ink = pixels.filter { $0.alphaComponent > 0.9 }
                XCTAssertFalse(ink.isEmpty)
                XCTAssertTrue(ink.allSatisfy { scheme == .dark ? $0.brightnessComponent > 0.9 : $0.brightnessComponent < 0.1 })
                XCTAssertTrue(pixels.contains { $0.alphaComponent == 0 })
            }
        }
    }
}
