import XCTest
@testable import Narr8

final class CoreTests: XCTestCase {
    func testChunksPreserveUnicodeAndHighlightOffsets() throws {
        let text = String(repeating: "mañana 👩🏽‍💻 e\u{301} 見る。", count: 175)
        let plan = ReadingPlan(text, limit: 43)
        XCTAssertGreaterThan(plan.parts.count, 10)
        XCTAssertEqual(plan.length, text.utf16.count)
        XCTAssertEqual(plan.parts.map(\.text).joined(separator: "").utf16.count, text.utf16.count)
        XCTAssertEqual(plan.parts.map(\.text).joined(separator: ""), text)
        for part in plan.parts {
            let range = try XCTUnwrap(Range(part.range, in: text))
            XCTAssertEqual(String(text[range]), part.text)
            XCTAssertLessThanOrEqual(part.range.length, 43)
        }
    }

    func testTinyLimitDoesNotSplitAnEmojiOrStall() {
        let text = "👋🏿e\u{301}🐚"
        let plan = ReadingPlan(text, limit: 1)
        XCTAssertEqual(plan.parts.map(\.text), text.map(String.init))
    }

    func testSeekAndProgressRoundTripAcrossParts() throws {
        let plan = ReadingPlan("abcdefghijklmnopqrstuv", limit: 15)
        for (index, piece) in plan.parts.enumerated() {
            let start = plan.progress(part: index, fraction: 0)
            let position = try XCTUnwrap(plan.position(at: start))
            XCTAssertEqual(position.index, index)
            XCTAssertEqual(position.local, 0, accuracy: 1e-12)
            XCTAssertEqual(start, Double(piece.range.location) / Double(plan.length))
            let halfway = try XCTUnwrap(plan.position(at: plan.progress(part: index, fraction: 0.5)))
            XCTAssertEqual(halfway.index, index)
            XCTAssertEqual(halfway.local, 0.5, accuracy: 1e-12)
        }
        XCTAssertEqual(plan.position(at: -0.5)?.index, 0)
        XCTAssertEqual(plan.position(at: -0.5)?.local, 0)
        XCTAssertEqual(plan.position(at: 1.5)?.index, 1)
        XCTAssertEqual(plan.position(at: 1.5)?.local, 1)
        XCTAssertNil(plan.position(at: .nan))
        XCTAssertNil(plan.position(at: .infinity))
        XCTAssertNil(ReadingPlan("").position(at: 0))
    }

    func testWhitespaceOnlyPartsAreSkipped() {
        XCTAssertTrue(ReadingPlan(" \t\n   ", limit: 2).parts.isEmpty)
        let plan = ReadingPlan("abc      xyz", limit: 3)
        XCTAssertEqual(plan.parts.map(\.text), ["abc", "xyz"])
        XCTAssertEqual(plan.position(at: 0.5)?.index, 1)
        XCTAssertEqual(plan.position(at: 0.5)?.local, 0)
    }

    func testReorderedLinesKeepOriginalWordFrames() throws {
        let text = "Header\r\n\r\n🦋 title\r\nmenu\r\nA short story"
        let regions = ["title", "menu", "story"].enumerated().map { index, word in
            TextRegion(range: (text as NSString).range(of: word),
                       frame: CGRect(x: index * 40, y: 10, width: 38, height: 25))
        }
        let doc = ReadingDocument(text: text, regions: regions, source: "Editor")
        let selected = try FocusService.Lines(doc).selected(by: "[4,2]")
        XCTAssertEqual(selected.source, "Editor")
        XCTAssertEqual(selected.text, "A short story\n🦋 title")
        XCTAssertEqual(selected.regions.map(\.frame), [regions[2].frame, regions[0].frame])
        let words = selected.regions.map { (selected.text as NSString).substring(with: $0.range) }
        XCTAssertEqual(words, ["story", "title"])
    }

    func testMultiLineHighlightIsClippedToKeptLines() throws {
        let text = "Top\nMissing\nBottom"
        let box = TextRegion(range: NSRange(location: 0, length: text.utf16.count),
                             frame: CGRect(x: 20, y: 150, width: 50, height: 30))
        let original = ReadingDocument(text: text, regions: [box], source: "Document")
        let doc = try FocusService.Lines(original).selected(by: "[1,3]")
        XCTAssertEqual(doc.regions.map(\.range), [NSRange(location: 0, length: 3), NSRange(location: 4, length: 6)])
        XCTAssertEqual(doc.regions.map(\.frame), [box.frame, box.frame])
    }

    func testFocusRejectsInventedOrInvalidLines() throws {
        let doc = ReadingDocument(text: "toolbar\ntext", regions: [], source: "Window")
        let lines = try FocusService.Lines(doc)
        for reply in ["[]", "[0]", "[1,1]", "[3]", "[-1]", "new text", "[1.5]", #"["text"]"#] {
            XCTAssertThrowsError(try lines.selected(by: reply), reply)
        }
    }

    func testStreamWaitsForResponseCompletion() throws {
        var stream = FocusService.ResponseStream()
        XCTAssertNil(try stream.consume("event: response.output_text.delta"))
        XCTAssertNil(try stream.consume(#"data: {"type":"response.output_text.delta","delta":"[1,"}"#))
        XCTAssertNil(try stream.consume(#"data: {"type":"response.output_text.delta","delta":"3]"}"#))
        XCTAssertNil(try stream.consume(#"data: {"type":"response.output_text.done"}"#))
        XCTAssertEqual(try stream.consume(#"data: {"type":"response.completed"}"#), "[1,3]")
    }

    func testStreamRejectsIncompleteOrFailedResponses() {
        var stream = FocusService.ResponseStream()
        XCTAssertThrowsError(try stream.consume(#"data: {"type":"response.incomplete"}"#))
        XCTAssertThrowsError(try stream.consume(#"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#))
        XCTAssertThrowsError(try stream.consume("data: {invalid"))
    }

    func testCustomSpeechURLsRequireHTTPSExceptLoopback() throws {
        for base in ["https://example.org/v1", "http://127.0.0.1:8000/v1", "http://localhost", "http://[::1]:9000"] {
            XCTAssertEqual(try SpeechService.customEndpoint(base).absoluteString, base + "/audio/speech")
        }
        for base in ["", "/relative", "file:///tmp", "http://example.org", "http://localhost.example.org",
                     "https://user:password@example.org", "https://example.org/?query", "https://example.org/#fragment"] {
            XCTAssertThrowsError(try SpeechService.customEndpoint(base), base)
        }
    }

    func testVisionCoordinatesRespectSecondaryDisplayOrigin() {
        let normalized = CGRect(x: 0.25, y: 0.5, width: 0.125, height: 0.25)
        let external = CGRect(x: -1600, y: -400, width: 1600, height: 1000)
        XCTAssertEqual(ScreenReader.screenRect(normalized, in: external),
                       CGRect(x: -1200, y: 100, width: 200, height: 250))
    }
}
