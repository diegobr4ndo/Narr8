import XCTest
@testable import Narr8

final class SelectionGeometryTests: XCTestCase {
    func testLongSelectionAndOriginalUTF16Offset() throws {
        let text = String(repeating: "🏔️ mountain ", count: 500) + "end"
        let word = (text as NSString).range(of: "end")
        let range = try XCTUnwrap(SelectionGeometry.absolute(word, start: 378, length: text.utf16.count))
        XCTAssertEqual(range, NSRange(location: 378 + text.utf16.count - 3, length: 3))
        let frame = CGRect(x: 125, y: 88, width: 34, height: 19)
        var queries = [NSRange]()
        let result = SelectionGeometry.wordBounds(range, in: text as NSString, relative: word) {
            queries.append($0)
            return frame
        }
        XCTAssertEqual(result, frame)
        XCTAssertEqual(queries, [range])
    }

    func testInvalidRangesDoNotReachAccessibility() {
        for word in [NSRange(location: -1, length: 1), NSRange(location: NSNotFound, length: 1),
                     NSRange(location: 5, length: 0), NSRange(location: 4, length: 2)] {
            XCTAssertNil(SelectionGeometry.absolute(word, start: 35, length: 5))
        }
        XCTAssertNil(SelectionGeometry.absolute(NSRange(location: 0, length: 3), start: Int.max, length: 5))
    }

    func testMissingOrLineWideBoundsUseGraphemeEndpoints() throws {
        let text = " x e\u{301}nd" as NSString
        let word = NSRange(location: 3, length: 4)
        let absolute = try XCTUnwrap(SelectionGeometry.absolute(word, start: 200, length: text.length))
        for unusable: CGRect? in [nil, .zero, .infinite, CGRect(x: 0, y: 20, width: 900, height: 16)] {
            let result = SelectionGeometry.wordBounds(absolute, in: text, relative: word) { range in
                switch range {
                case absolute: return unusable
                case NSRange(location: 203, length: 2): return CGRect(x: 20, y: 20, width: 8, height: 16)
                case NSRange(location: 206, length: 1): return CGRect(x: 36, y: 20, width: 8, height: 16)
                default: return nil
                }
            }
            XCTAssertEqual(result, CGRect(x: 20, y: 20, width: 24, height: 16))
        }
    }

    func testInvalidAndOffscreenFramesAreHidden() {
        let viewport = CGRect(x: 200, y: 150, width: 300, height: 150)
        let window = CGRect(x: 220, y: 170, width: 400, height: 180)
        let box = CGRect(x: 215, y: 165, width: 30, height: 22)
        XCTAssertEqual(SelectionGeometry.clipped(box, to: [viewport, window]),
                       CGRect(x: 220, y: 170, width: 25, height: 17))
        XCTAssertNil(SelectionGeometry.clipped(box.offsetBy(dx: 1_000, dy: 0), to: [viewport]))
        XCTAssertNil(SelectionGeometry.clipped(CGRect(x: CGFloat.nan, y: 0, width: 2, height: 3), to: []))
        XCTAssertNil(SelectionGeometry.clipped(.infinite, to: []))
    }
}
