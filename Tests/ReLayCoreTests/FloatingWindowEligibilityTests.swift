import XCTest
@testable import ReLayCore

final class FloatingWindowEligibilityTests: XCTestCase {
    func testFloatingPanelIsSwipeEligibleButNeverAutomaticallyTiled() {
        XCTAssertTrue(WindowEligibility.isGestureWindow(role: "AXWindow", subrole: "AXFloatingWindow", minimized: false))
        XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXFloatingWindow", minimized: false, layer: 3))
    }

    func testExplicitSwipeDoesNotAllowDialogsMenusOrMinimizedPanels() {
        for subrole in ["AXDialog", "AXSystemDialog", "AXMenu"] {
            XCTAssertFalse(WindowEligibility.isGestureWindow(role: "AXWindow", subrole: subrole, minimized: false))
        }
        XCTAssertFalse(WindowEligibility.isGestureWindow(role: "AXWindow", subrole: "AXFloatingWindow", minimized: true))
    }

    func testElevatedStandardWindowStillAcceptsExplicitSwipe() {
        XCTAssertTrue(WindowEligibility.isGestureWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false))
        XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false, layer: 3))
    }
    func testElevatedPanelOccupiesASlotWithoutBecomingADocument() {
        let panel = CGRect(x: 400, y: 80, width: 720, height: 640)
        XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false, layer: 3))
        XCTAssertTrue(WindowEligibility.isServerPanel(bounds: panel, layer: 3))
        XCTAssertFalse(WindowEligibility.occupiesLayout(layer: 3, bounds: panel, on: CGRect(x: 0, y: 30, width: 1920, height: 1080)),
                       "An elevated panel floats on top and does not take a tile")
    }

    func testElevatedPanelCannotMasqueradeAsStandardDocument() {
        for layer in [3, 8, 25] {
            XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false, layer: layer))
        }
    }

    func testOrdinaryDocumentFromSameAppRemainsEligible() {
        XCTAssertTrue(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false, layer: 0))
        XCTAssertTrue(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: false, layer: nil))
    }

    func testDialogsAndMinimizedDocumentsRemainExcluded() {
        for subrole in ["AXFloatingWindow", "AXDialog", "AXSystemDialog"] {
            XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: subrole, minimized: false, layer: 0))
        }
        XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXWindow", subrole: "AXStandardWindow", minimized: true, layer: 0))
        XCTAssertFalse(WindowEligibility.isDocumentWindow(role: "AXScrollArea", subrole: "AXStandardWindow", minimized: false, layer: 0))
    }
}
