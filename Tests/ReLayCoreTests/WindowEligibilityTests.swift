import XCTest
@testable import ReLayCore

final class WindowEligibilityTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 38, width: 1512, height: 907)

    func testRejectsTinyPalette() {
        let frame = CGRect(x: 100, y: 100, width: 280, height: 400)
        XCTAssertFalse(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }

    func testRejectsMenuBarSizedDropdown() {
        // Typical status-item panel: clears absolute min but not screen fraction.
        let frame = CGRect(x: 1100, y: 40, width: 360, height: 480)
        XCTAssertFalse(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }

    func testAcceptsHalfWindow() {
        let frame = CGRect(x: 4, y: 42, width: 748, height: 899)
        XCTAssertTrue(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }

    func testAcceptsQuarterGridCell() {
        let frame = CGRect(x: 4, y: 42, width: 748, height: 444)
        XCTAssertTrue(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }

    func testAcceptsThirdColumn() {
        let frame = CGRect(x: 4, y: 42, width: 496, height: 899)
        XCTAssertTrue(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }

    func testChatGPTStaysFloatingAndIsNotAutoManaged() {
        for bundle in ["com.openai.codex", "com.openai.chat"] {
            XCTAssertTrue(WindowEligibility.staysFloating(bundleID: bundle))
            XCTAssertTrue(WindowEligibility.isMutableApp(bundleID: bundle),
                          "An explicit title-bar snap or edge resize can still target ChatGPT")
        }
        XCTAssertFalse(WindowEligibility.staysFloating(bundleID: "com.apple.Safari"))
        XCTAssertFalse(WindowEligibility.staysFloating(bundleID: "com.google.Chrome"))
        XCTAssertFalse(WindowEligibility.staysFloating(bundleID: "com.google.GeminiMacOS"))
        XCTAssertEqual(WindowMutabilityPolicy.decision(for: "com.apple.LocalAuthentication.UIAgent"), .deny)
    }

    func testPasskeyAndQuickChatFloatInsteadOfSplitting() {
        let screen = CGRect(x: 0, y: 38, width: 1728, height: 1117)
        let passkey = CGRect(x: 620, y: 280, width: 480, height: 560)
        let quickChat = CGRect(x: 500, y: 220, width: 420, height: 640)
        let half = CGRect(x: 8, y: 46, width: 850, height: 1080)
        XCTAssertTrue(WindowEligibility.isInsetOverlay(passkey, on: screen))
        XCTAssertTrue(WindowEligibility.isInsetOverlay(quickChat, on: screen))
        XCTAssertFalse(WindowEligibility.isInsetOverlay(half, on: screen))
        XCTAssertFalse(WindowEligibility.occupiesLayout(layer: 0, bounds: passkey, on: screen))
        XCTAssertFalse(WindowEligibility.occupiesLayout(layer: 3, bounds: quickChat, on: screen))
        XCTAssertTrue(WindowEligibility.occupiesLayout(layer: 0, bounds: half, on: screen))
    }

    func testRejectsOffscreenWindow() {
        let frame = CGRect(x: -1600, y: 100, width: 900, height: 700)
        XCTAssertFalse(WindowEligibility.isSubstantialFrame(frame, on: screen))
    }
}
