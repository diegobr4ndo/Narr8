import XCTest
@testable import Narr8

final class UsageStoreTests: XCTestCase {
    @MainActor
    func testResetDuringReadingCountsOnlyNewActivity() async throws {
        let suite = "Narr8.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsageStore(defaults: defaults)
        store.record(seconds: 20, words: 52, newSession: true, provider: "macOS")
        store.reset()
        XCTAssertFalse(store.hasListeningHistory)
        for _ in 0..<3 { store.record(seconds: 1, words: 2, newSession: false, provider: "ChatGPT") }
        store.flush()
        let saved = UsageStore(defaults: defaults)
        XCTAssertEqual(saved.summary(days: 7), UsageSummary(words: 6, seconds: 3, sessions: 1, byProvider: ["ChatGPT": 6]))
    }

    @MainActor
    func testCalendarTracksLocalDaysAcrossClockChangeAndRollsForward() async throws {
        let suite = "Narr8.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23)))
        let store = UsageStore(defaults: defaults, timeZone: calendar.timeZone) { date }
        store.record(seconds: 4, words: 12, newSession: true, provider: "macOS")
        date = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: date))
        store.refreshCalendar()
        let (today, days) = store.activityDates(weeks: 16)
        XCTAssertEqual(days.count, 112)
        XCTAssertEqual(days.last, today)
        XCTAssertEqual(store.words(on: days[105]), 12)
        XCTAssertEqual(store.summary(days: 7).words, 12)
        date = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: date))
        store.refreshCalendar()
        XCTAssertEqual(store.summary(days: 7).words, 0)
        XCTAssertTrue(store.hasListeningHistory)
        XCTAssertEqual(store.summary(days: 30).words, 12)
        XCTAssertEqual(store.words(on: store.activityDates(weeks: 16).days[98]), 12)
    }

    @MainActor
    func testTotalsPersistAndReset() async throws {
        let suite = "Narr8.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsageStore(defaults: defaults)
        for i in 0..<100 {
            store.record(seconds: 0.04, words: i % 5 == 0 ? 1 : 0, newSession: i == 0, provider: "macOS")
        }
        store.record(seconds: 2, words: 3, newSession: true, provider: "ElevenLabs")
        let result = store.summary(days: 0)
        XCTAssertEqual(result.words, 23)
        XCTAssertEqual(result.seconds, 6, accuracy: 0.0001)
        XCTAssertEqual(result.sessions, 2)
        XCTAssertEqual(result.byProvider, ["macOS": 20, "ElevenLabs": 3])
        store.flush()
        let reopened = UsageStore(defaults: defaults)
        XCTAssertEqual(reopened.summary(days: 0), result)
        reopened.reset()
        XCTAssertEqual(reopened.streak, 0)
        XCTAssertEqual(UsageStore(defaults: defaults).summary(days: 0), UsageSummary())
    }

    @MainActor
    func testWindowsStreaksAndDaylightSaving() async throws {
        let suite = "Narr8.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23, minute: 55)))
        var date = first
        let store = UsageStore(defaults: defaults, timeZone: calendar.timeZone) { date }
        for offset in [0, 1, 2, 4, 5] {
            date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: first))
            store.record(seconds: 1, words: 10, newSession: true, provider: "macOS")
        }
        XCTAssertEqual(store.words(on: first), 10)
        XCTAssertEqual(store.summary(days: 1).words, 10)
        XCTAssertEqual(store.summary(days: 3).words, 20)
        XCTAssertEqual(store.summary(days: 7).words, 50)
        XCTAssertEqual(store.streak, 2)
        XCTAssertEqual(store.longestStreak, 3)
        date = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: first))
        XCTAssertEqual(store.streak, 2)
        date = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: first))
        XCTAssertEqual(store.streak, 0)
    }
}
