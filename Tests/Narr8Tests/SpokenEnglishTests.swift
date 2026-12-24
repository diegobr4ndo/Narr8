import XCTest
@testable import Narr8

final class SpokenEnglishTests: XCTestCase {
    func testCurrencyAndDecimals() {
        XCTAssertEqual(SpokenEnglish.expand("They paid $1,256.75 and €10.20."),
                       "They paid one thousand two hundred fifty-six dollars and seventy-five cents and ten euros and twenty cents.")
        XCTAssertEqual(SpokenEnglish.expand("$0.01, €1.00, $1.01, $0."),
                       "one cent, one euro, one dollar and one cent, zero dollars.")
        XCTAssertEqual(SpokenEnglish.expand("Up 3.5% from 0.05% to 100%!"),
                       "Up three point five percent from zero point zero five percent to one hundred percent!")
    }

    func testTitlesTimesAndInitialisms() {
        XCTAssertEqual(SpokenEnglish.expand("Dr. Lewis left at 9:30 a.m. and returned at 1:05 PM."),
                       "Doctor Lewis left at nine thirty A M and returned at one oh five P M.")
        XCTAssertEqual(SpokenEnglish.expand("At 10 AM the FBI called. She left at 12:00 p.m."),
                       "At ten A M the F B I called. She left at twelve P M.")
        XCTAssertEqual(SpokenEnglish.expand("AI API HTML TTS FBI USA."),
                       "A I A P I H T M L T T S F B I U S A.")
        XCTAssertEqual(SpokenEnglish.expand("Do you use AI? Was it $5?"),
                       "Do you use A I? Was it five dollars?")
    }

    func testPreservesAmbiguousAndPartialMatches() {
        for source in [
            "Read AI2, API_KEY, NASA, us, US, XAI, and ABC. Meet on Sunset Dr.",
            "Time 9:30, ratio 3:1, 23:05 PM, 9:90 a.m., 1:15:30 pm, 9amazing.",
            "US$5, -$4, $99K, $3.5, $1,5, €20,20, €1,000.123, $10–20, 123,45%, 0.45.6%.",
            "https://example.org/API?price=$12#AI AI@example.org /path/AI www.API.com @USA #AI API.org.",
            "They'll read the book in their own time. 常に。 ¡Bien! 🇺🇸", ""
        ] {
            XCTAssertEqual(SpokenEnglish.expand(source), source)
        }
    }

    func testMixedWithProtectedTokensAndEmoji() {
        XCTAssertEqual(SpokenEnglish.expand("👋🏽 AI costs $10.20. Visit https://example.org/AI?price=$10.20 for 10%."),
                       "👋🏽 A I costs ten dollars and twenty cents. Visit https://example.org/AI?price=$10.20 for ten percent.")
    }
}
