import AppKit
import XCTest
@testable import Narr8

final class OCRAccuracyTests: XCTestCase {
    func testOCRSpellingKeepsOriginalPunctuationAndUpdatesWordPositions() {
        let line = OCRLine("Every n70rning, we walk along the road in warrn sunlight.")
        let corrected = line.corrected(using: "Every morning we walk along the road in warm sunlight!")
        XCTAssertEqual(corrected.text, "Every morning, we walk along the road in warm sunlight.")
        XCTAssertEqual(line.words.count, corrected.words.count)
        XCTAssertEqual((corrected.text as NSString).substring(with: corrected.words.last!), "sunlight")
    }

    func testDifferentLinesOrNumbersAreNotSubstituted() {
        let line = OCRLine("It cost 320 dollars to fix the car.")
        for other in ["It cost 120 dollars to fix the car.",
                      "It cost 320 dollars to fix the car and wheels.",
                      "It cost 320 dollars to fix the car.\nPrivate notes",
                      "The fast brown fox ran down the hill."] {
            XCTAssertEqual(line.corrected(using: other).text, line.text)
        }
    }

    func testOnlyMatchingVisibleSingleLineCanSupplyWords() {
        let line = CGRect(x: -340, y: -89, width: 180, height: 12)
        XCTAssertTrue(VisibleOCRText.matches(line.insetBy(dx: -4, dy: -3), line))
        XCTAssertFalse(VisibleOCRText.matches(line.offsetBy(dx: 0, dy: 13), line))
        XCTAssertFalse(VisibleOCRText.matches(line.insetBy(dx: -150, dy: -3), line))
        XCTAssertFalse(VisibleOCRText.matches(line.insetBy(dx: 0, dy: -10), line))
    }

    func testReadingScaleKeepsWindowCoordinatesAndCapsMemory() throws {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 850, height: 530,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(canvas.makeImage())
        let frame = CGRect(x: -880, y: 990, width: 850, height: 530)
        let result = ScreenReader.recognitionImage(image, frame: frame)
        XCTAssertEqual(result.width, 2550)
        XCTAssertEqual(result.height, 1590)
        XCTAssertEqual(ScreenReader.recognitionImage(image, frame: .zero).width, 850)
        XCTAssertEqual(ScreenReader.recognitionImage(image, frame: CGRect(x: 0, y: 0, width: 283, height: 176)).width, 850)
    }
}
