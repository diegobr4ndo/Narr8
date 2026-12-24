import XCTest
@testable import Narr8

final class ArticleDetectorTests: XCTestCase {
    private func page(_ lines: [(String, CGFloat, CGFloat, CGFloat, CGFloat)]) -> ReadingDocument {
        var text = ""
        var regions = [TextRegion]()
        for (line, x, y, width, height) in lines {
            if !text.isEmpty { text += "\n" }
            let range = NSRange(location: text.utf16.count, length: line.utf16.count)
            regions.append(TextRegion(range: range, frame: CGRect(x: x, y: y, width: width, height: height)))
            text += line
        }
        return ReadingDocument(text: text, regions: regions.reversed(), source: "Browser", fromDisplay: true)
    }

    func testArticleAndTitleWithoutNavigationSidebarOrAds() throws {
        let page = page([
            ("Home | News | Events | Careers | About | Contact", 90, 790, 640, 16),
            ("How cities change", 220, 706, 280, 30),
            ("And they bring neighbors together.", 110, 550, 288, 16),
            ("More ideas for your garden", 700, 634, 192, 14),
            ("At sunrise, parks in the city begin to fill up with", 110, 634, 500, 16),
            ("Another story in this series", 700, 614, 190, 14),
            ("runners and cyclists.", 110, 612, 188, 16),
            ("Advertisement", 110, 590, 135, 16),
            ("Share", 110, 530, 50, 16),
            ("The paths keep people active all through the year.", 110, 572, 495, 16)
        ])
        let article = try XCTUnwrap(ArticleDetector.extract(page))
        XCTAssertEqual(article.text, """
            How cities change
            At sunrise, parks in the city begin to fill up with runners and cyclists.
            The paths keep people active all through the year. And they bring neighbors together.
            """)
        XCTAssertEqual(article.source, "Browser")
        XCTAssertTrue(article.fromDisplay)
        XCTAssertEqual(article.regions.map(\.frame.minY), [706, 634, 612, 572, 550])
    }

    func testUnicodeWordBoxesSurviveTrimAndReflow() throws {
        let original = "Menu\r\n  We watched a 🦋 flying over the bright  \r\nflowers near the cafe\u{301} this morning."
        let frames = ["We", "🦋", "bright", "flowers", "cafe\u{301}", "morning"].enumerated().map { i, word in
            TextRegion(range: (original as NSString).range(of: word),
                       frame: CGRect(x: (i % 3) * 140, y: i < 3 ? 532 : 510, width: 40, height: 16))
        }
        let article = try XCTUnwrap(ArticleDetector.extract(
            ReadingDocument(text: original, regions: frames, source: "Window", fromDisplay: true)
        ))
        XCTAssertEqual(article.text, "We watched a 🦋 flying over the bright flowers near the cafe\u{301} this morning.")
        let words = article.regions.map { (article.text as NSString).substring(with: $0.range) }
        XCTAssertEqual(words, ["We", "🦋", "bright", "flowers", "cafe\u{301}", "morning"])
        XCTAssertEqual(article.regions.map(\.frame), frames.map(\.frame))
    }

    func testControlsOnlyFailClosed() {
        let document = page([
            ("https://example.com/some/long/path/to/article", 0, 200, 360, 14),
            ("Menu", 0, 175, 36, 14),
            ("Subscribe to our weekly newsletter for the latest news.", 0, 150, 355, 14),
            ("Log in", 0, 125, 55, 14),
            ("Privacy policy", 0, 100, 140, 14)
        ])
        XCTAssertNil(ArticleDetector.extract(document))
        XCTAssertNil(ArticleDetector.extract(ReadingDocument(text: "No geometry.", regions: [], source: "Unknown")))
    }

    func testWrappedSingleSentencePreservesShortLastLineAndHighlights() throws {
        let opening: (String, CGFloat, CGFloat, CGFloat, CGFloat) =
            ("A narrow river flows through the valley", -710, 335, 228, 12)
        let ending = "on a sunny morning."
        let article = try XCTUnwrap(ArticleDetector.extract(page([
            opening, ("Home", -360, 335, 40, 12), (ending, -710, 316, 100, 12)
        ])))
        XCTAssertEqual(article.text, opening.0 + " " + ending)
        let finalBox = try XCTUnwrap(article.regions.last)
        XCTAssertEqual((article.text as NSString).substring(with: finalBox.range), ending)
        XCTAssertEqual(finalBox.frame.minY, 316)
        XCTAssertNil(ArticleDetector.extract(page([opening, (ending, -360, 316, 100, 12)])))
        XCTAssertNil(ArticleDetector.extract(page([opening, (ending, -710, 230, 100, 12)])))
    }

    func testSingleSentenceAndEastAsianText() throws {
        let sentence = "A bird landed quietly on the kitchen windowsill."
        XCTAssertEqual(ArticleDetector.extract(page([(sentence, 0, 100, 390, 18)]))?.text, sentence)
        let japanese = page([
            ("静かな日の朝に川のそばを歩きました。", 70, 322, 320, 16),
            ("青い空に白い鳥が飛んでいました。", 70, 300, 300, 16)
        ])
        XCTAssertEqual(ArticleDetector.extract(japanese)?.regions.count, 2)
    }
}
