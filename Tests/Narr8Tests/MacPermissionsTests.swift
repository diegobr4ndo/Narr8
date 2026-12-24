import XCTest
@testable import Narr8

final class MacPermissionsTests: XCTestCase {
    func testIndicatorsAreIndependentAndRespondToRevocation() {
        for (ax, display) in [(false, false), (true, false), (true, true), (false, true), (false, false)] {
            let grants = MacPermissions(accessibility: ax, screenRecording: display)
            XCTAssertEqual(grants.allows(.accessibility), ax)
            XCTAssertEqual(grants.allows(.screenRecording), display)
        }
    }

    func testEachButtonTargetsTheCorrectPrivacyPane() {
        XCTAssertEqual(MacPermissions.Kind.accessibility.settingsURL.query, "Privacy_Accessibility")
        XCTAssertEqual(MacPermissions.Kind.screenRecording.settingsURL.query, "Privacy_ScreenCapture")
    }
}
