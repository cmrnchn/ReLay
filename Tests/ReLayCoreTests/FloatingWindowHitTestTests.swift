import XCTest
@testable import ReLayCore

final class FloatingWindowHitTestTests: XCTestCase {
    private let panel = WindowServerList.Entry(pid: 10, bounds: CGRect(x: 100, y: 100, width: 600, height: 500), layer: 3, alpha: 1)
    private let document = WindowServerList.Entry(pid: 20, bounds: CGRect(x: 0, y: 280, width: 1000, height: 700), layer: 0, alpha: 1)

    func testSwipeOnFloatingTitleBarTargetsPanel() {
        XCTAssertEqual(TitleBarHitTest.candidate(at: CGPoint(x: 300, y: 120), in: [panel, document])?.pid, 10)
    }

    func testScrollingPanelContentDoesNotSnapDocumentBehindIt() {
        XCTAssertNil(TitleBarHitTest.candidate(at: CGPoint(x: 300, y: 300), in: [panel, document]))
    }

    func testDraggingFloatingPanelDoesNotLinkResizeDocumentBehindIt() {
        XCTAssertNil(WindowServerList.linkedResizeTarget(at: CGPoint(x: 300, y: 280), in: [panel, document], slack: 6))
    }

    func testUncoveredDocumentStillAllowsSwipeAndResize() {
        XCTAssertEqual(TitleBarHitTest.candidate(at: CGPoint(x: 850, y: 300), in: [panel, document])?.pid, 20)
        XCTAssertEqual(WindowServerList.linkedResizeTarget(at: CGPoint(x: 850, y: 280), in: [panel, document], slack: 6)?.pid, 20)
    }

    func testSystemTrackingSurfaceDoesNotBlockRealAppWindows() {
        let tracking = WindowServerList.Entry(pid: 30, bounds: CGRect(x: 0, y: 0, width: 2000, height: 1200), layer: 20, alpha: 1)
        let order = [tracking, panel, document]
        XCTAssertEqual(TitleBarHitTest.candidate(at: CGPoint(x: 300, y: 120), in: order,
            ownerAllowed: { $0 != 30 })?.pid, 10)
        XCTAssertEqual(WindowServerList.linkedResizeTarget(at: CGPoint(x: 850, y: 280), in: order, slack: 6,
            ownerAllowed: { $0 != 30 })?.pid, 20)
    }
}
