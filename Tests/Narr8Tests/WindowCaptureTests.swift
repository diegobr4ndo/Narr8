import CoreGraphics
import XCTest
@testable import Narr8

final class WindowCaptureTests: XCTestCase {
    private let targetPID = ProcessInfo.processInfo.processIdentifier + 1

    private func window(_ id: CGWindowID, pid: pid_t, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowNumber as String: NSNumber(value: id),
         kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: alpha)]
    }

    func testFirstVisibleOrdinaryWindowOfFrontAppWins() {
        let windows = [
            window(1, pid: targetPID + 1),
            window(2, pid: targetPID, layer: 3),
            window(3, pid: targetPID, alpha: 0),
            window(4, pid: targetPID),
            window(5, pid: targetPID)
        ]
        XCTAssertEqual(ScreenReader.frontWindowID(for: targetPID, in: windows), 4)
    }

    func testMissingWindowAndOwnProcessNeverFallBackToOtherApps() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let windows = [window(1, pid: ownPID), window(2, pid: targetPID + 1)]
        XCTAssertNil(ScreenReader.frontWindowID(for: targetPID, in: windows))
        XCTAssertNil(ScreenReader.frontWindowID(for: ownPID, in: windows))
        XCTAssertNil(ScreenReader.frontWindowID(for: targetPID, in: []))
    }

    func testUnidentifiedFrontWindowDoesNotExposeTheOneBehind() {
        var top = window(1, pid: targetPID)
        top.removeValue(forKey: kCGWindowNumber as String)
        let windows = [top, window(2, pid: targetPID)]
        XCTAssertNil(ScreenReader.frontWindowID(for: targetPID, in: windows))
    }

    func testWindowAndWordFramesOnDisplayAboveAndLeft() {
        let quartz = CGRect(x: -900, y: -450, width: 800, height: 400)
        let frame = ScreenReader.appKitRect(quartz, primaryHeight: 900)
        XCTAssertEqual(frame, CGRect(x: -900, y: 950, width: 800, height: 400))
        let word = CGRect(x: 0.25, y: 0.75, width: 0.125, height: 0.05)
        XCTAssertEqual(ScreenReader.screenRect(word, in: frame),
                       CGRect(x: -700, y: 1_250, width: 100, height: 20))
    }
}
