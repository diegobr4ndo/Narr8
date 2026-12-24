import Foundation
import Observation

struct UsageSummary: Codable, Equatable {
    var words = 0
    var seconds = 0.0
    var sessions = 0
    var byProvider: [String: Int] = [:]
}

/// One aggregate per local calendar day. No screen content, window names or credentials.
@MainActor @Observable
final class UsageStore {
    private let defaults: UserDefaults
    private let now: () -> Date
    private let timeZone: TimeZone
    private let storageKey = "dailyUsage.v1"

    @ObservationIgnored private var history: [Int: UsageSummary]
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var lastSave = ContinuousClock.now
    @ObservationIgnored private var lastUpdate = ContinuousClock.now
    private var revision = 0

    init(defaults: UserDefaults = .standard, timeZone: TimeZone = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.timeZone = timeZone
        self.now = now
        history = defaults.data(forKey: storageKey).flatMap {
            try? JSONDecoder().decode([Int: UsageSummary].self, from: $0)
        } ?? [:]
    }

    /// Map local civil dates to consecutive integers, including through daylight saving changes.
    private func day(_ date: Date) -> Int {
        return Int(floor((date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))) / 86_400))
    }

    func record(seconds: Double, words: Int, newSession: Bool, provider: String) {
        let duration = seconds.isFinite ? max(0, seconds) : 0
        guard words > 0 || duration > 0 || newSession else { return }
        let key = day(now())
        var entry = history[key] ?? UsageSummary()
        entry.seconds += duration
        // Settings can reset the store in the middle of an active reading.
        // Count the continued reading once without restoring any old totals.
        let beginsSession = newSession || history.isEmpty
        if beginsSession { entry.sessions += 1 }
        if words > 0 {
            entry.words += words
            entry.byProvider[provider, default: 0] += words
        }
        history[key] = entry
        dirty = true

        // The player can report at 25 Hz. Keep every tick but throttle disk and view work.
        let clock = ContinuousClock.now
        if clock - lastSave >= .seconds(10) {
            flush()
        } else if beginsSession || clock - lastUpdate >= .seconds(1) {
            revision &+= 1
            lastUpdate = clock
        }
    }

    func flush() {
        guard dirty, let data = try? JSONEncoder().encode(history) else { return }
        defaults.set(data, forKey: storageKey)
        dirty = false
        lastSave = .now
        lastUpdate = lastSave
        revision &+= 1
    }

    func reset() {
        history.removeAll()
        dirty = false
        defaults.removeObject(forKey: storageKey)
        revision &+= 1
    }

    var hasListeningHistory: Bool {
        _ = revision
        return !history.isEmpty
    }

    // The dashboard can stay open across midnight or a time zone change
    // without a playback tick to invalidate the current reporting window.
    func refreshCalendar() { revision &+= 1 }

    func activityDates(weeks: Int) -> (today: Date, days: [Date]) {
        _ = revision
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now())
        let offset = calendar.component(.weekday, from: today) - 1
        let days = (0..<(7 * weeks)).map {
            calendar.date(byAdding: .day, value: $0 - 7 * (weeks - 1) - offset, to: today)!
        }
        return (today, days)
    }

    /// Positive spans include today. Zero returns the full local history.
    func summary(days: Int) -> UsageSummary {
        _ = revision
        let today = day(now())
        var result = UsageSummary()
        for (key, entry) in history where days <= 0 || (key <= today && today - key < days) {
            result.words += entry.words
            result.seconds += entry.seconds
            result.sessions += entry.sessions
            result.byProvider.merge(entry.byProvider, uniquingKeysWith: +)
        }
        return result
    }

    func words(on date: Date) -> Int {
        _ = revision
        return history[day(date)]?.words ?? 0
    }

    /// Yesterday's streak remains active while there is still time to read today.
    var streak: Int {
        _ = revision
        let today = day(now())
        var cursor = (history[today]?.words ?? 0) > 0 ? today : today - 1
        let end = cursor
        while (history[cursor]?.words ?? 0) > 0 { cursor -= 1 }
        return end - cursor
    }

    var longestStreak: Int {
        _ = revision
        var longest = 0
        var run = 0
        var previous: Int?
        for key in history.keys.sorted() where (history[key]?.words ?? 0) > 0 {
            run = previous == key - 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = key
        }
        return longest
    }
}
