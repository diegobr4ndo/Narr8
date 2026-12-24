import XCTest
@testable import Narr8

final class SoundScriptTests: XCTestCase {
    func testOriginalUTF16OffsetsAndStageDirections() throws {
        let text = "  👋🏽 He\u{301}llo [quietly] now.\n  Try again!  "
        let script = SoundScript(text: text)
        let source = text as NSString
        XCTAssertEqual(script.rows.map(\.text), ["👋🏽 He\u{301}llo (quietly) now.", "Try again!"])
        XCTAssertEqual(source.substring(with: try XCTUnwrap(script.rows.first).range),
                       "👋🏽 He\u{301}llo [quietly] now.")
        XCTAssertEqual(script.word(at: -0.1), source.range(of: "He\u{301}llo"))
        let second = try XCTUnwrap(script.rows.last)
        XCTAssertEqual(script.word(at: second.start / script.seconds), source.range(of: "Try"))
        XCTAssertEqual(script.word(at: 1.1), source.range(of: "again"))
        XCTAssertNil(script.word(at: .nan))
    }

    func testLongSentencesRetainEachWordOnceInOrder() {
        let clause = "We walked to the corner to find our favorite little cafe,"
        let text = Array(repeating: clause, count: 5).joined(separator: " ") + " and had lunch."
        let script = SoundScript(text: text)
        XCTAssertGreaterThan(script.rows.count, 1)
        XCTAssertEqual(script.rows.first?.text, clause)
        XCTAssertEqual(script.rows.map(\.text).joined(separator: " "), text)
        var lastEnd = 0.0
        for row in script.rows {
            XCTAssertGreaterThanOrEqual(row.start, lastEnd)
            XCTAssertGreaterThan(row.end, row.start)
            XCTAssertLessThanOrEqual(row.end, script.seconds)
            XCTAssertEqual((text as NSString).substring(with: row.range), row.text)
            lastEnd = row.end
        }
        XCTAssertEqual(script.seconds * 10, (script.seconds * 10).rounded(), accuracy: 0.0001)
    }

    func testEmptyInputHasNoClipOrHighlight() {
        let empty = SoundScript(text: " \t\n\n ")
        XCTAssertEqual(empty.seconds, 0)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertNil(empty.word(at: 0))
    }

    func testMultilingualRowsAndCompactWriting() {
        let text = "朋友，你好吗？\nهذه فقرة باللغة العربية."
        let script = SoundScript(text: text)
        XCTAssertEqual(script.rows.map(\.text).joined(separator: "\n"), text)
        XCTAssertGreaterThan(script.seconds, 1)
        XCTAssertNotNil(script.word(at: 0))
        XCTAssertNotNil(script.word(at: 1))
        let long = String(repeating: text + " ", count: 100)
        let parts = SoundScript.sections(for: long)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.map(\.text).joined(), long)
        XCTAssertTrue(parts.allSatisfy { SoundScript(text: $0.text).seconds <= SoundScript.maximumSeconds })
    }
}
