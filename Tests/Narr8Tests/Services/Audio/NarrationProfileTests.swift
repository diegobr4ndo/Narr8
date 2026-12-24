import XCTest
@testable import Narr8

final class NarrationProfileTests: XCTestCase {
    func testOnlyLargeSustainedShiftsAreFlagged() {
        func profile(_ pitches: [Float]) -> NarrationProfile {
            NarrationProfile(level: 0.04, peak: 0.55, pitches: pitches)
        }
        let reference = profile([Float](repeating: 110, count: 40))
        let shifted = profile([Float](repeating: 190, count: 40))
        XCTAssertTrue(shifted.shifts(from: reference))
        XCTAssertTrue(reference.shifts(from: shifted))
        XCTAssertFalse(profile(Array(repeating: 165, count: 40)).shifts(from: reference))
        XCTAssertFalse(profile(Array(repeating: 220, count: 5)).shifts(from: reference))
        let varied: [Float] = Array(repeating: 100, count: 12) + Array(repeating: 190, count: 28)
        XCTAssertFalse(profile(varied).shifts(from: reference))
    }

    func testMidReadingShiftsNeedSeparateSustainedVoicedWindows() {
        func changes(_ pitches: [Float?]) -> Bool {
            NarrationProfile(level: 0.04, peak: 0.55, pitches: pitches).changesMidReading
        }
        let low = [Float?](repeating: 110, count: 60)
        let high = [Float?](repeating: 200, count: 60)
        let normal = [Float?](repeating: 165, count: 60)
        let quiet = [Float?](repeating: nil, count: 60)
        XCTAssertTrue(changes(low + high))
        XCTAssertTrue(changes(high + quiet + low))
        XCTAssertFalse(changes(low + normal))
        XCTAssertFalse(changes(low + quiet + low))
        XCTAssertFalse(changes(low + high.prefix(10) + low))
        XCTAssertFalse(changes(low + high.prefix(20) + quiet))
    }

    func testGainLeavesSmallDifferencesAloneAndLimitsPeaks() {
        let reference = NarrationProfile(level: 0.04, peak: 0.55, pitches: [])
        func gain(_ level: Float, peak: Float) -> Float {
            NarrationProfile(level: level, peak: peak, pitches: []).gain(matching: reference)
        }
        XCTAssertEqual(gain(0.037, peak: 0.44), 1)
        XCTAssertEqual(gain(0.010, peak: 0.12), 1.41)
        XCTAssertEqual(gain(0.090, peak: 0.88), 0.71)
        XCTAssertEqual(gain(0.020, peak: 0.95) * 0.95, 0.98, accuracy: 0.001)
    }
}
