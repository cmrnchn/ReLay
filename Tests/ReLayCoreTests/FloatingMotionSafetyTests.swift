import XCTest
import ApplicationServices
@testable import ReLayCore

final class FloatingMotionSafetyTests: XCTestCase {
    func testRollbackAttemptsEveryWindowAndReportsUnrestoredGeometry() {
        let originals = [CGRect(x: 0, y: 0, width: 500, height: 500),
                         CGRect(x: 510, y: 0, width: 500, height: 500)]
        var actual = originals.map { $0.offsetBy(dx: 100, dy: 100) }
        let restored = LayoutMotion.restoreOriginalFrames(originals, write: { index, frame in
            if index == 0 { return false }
            actual[index] = frame; return true
        }, read: { actual[$0] })
        XCTAssertFalse(restored)
        XCTAssertNotEqual(actual[0], originals[0])
        XCTAssertEqual(actual[1], originals[1], "A failed first restore must not skip remaining windows")
    }
    func testRollbackVerifiesGeometryEvenWhenWriteReportsSuccess() {
        let original = CGRect(x: 0, y: 0, width: 500, height: 500)
        XCTAssertFalse(LayoutMotion.restoreOriginalFrames([original], write: { _, _ in true },
            read: { _ in original.offsetBy(dx: 100, dy: 0) }))
    }
    func testFinalFitCannotFallbackUnderAnObstacle() {
        let window = AXUIElementCreateApplication(999999)
        let screen = CGRect(x: 100, y: 30, width: 1600, height: 1000)
        XCTAssertNil(LayoutMotion.constrainedFrames(windows: [window], requested: [screen], plan: nil,
            screen: screen, avoiding: [screen]))
    }
}
