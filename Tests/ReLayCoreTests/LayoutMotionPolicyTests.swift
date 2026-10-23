import XCTest
@testable import ReLayCore

final class LayoutMotionPolicyTests: XCTestCase {
    func testUnchangedWindowsDoNotNeedAnotherFrameWrite() {
        let a = CGRect(x: 0, y: 0, width: 500, height: 800)
        let b = CGRect(x: 510, y: 0, width: 500, height: 800)
        XCTAssertEqual(LayoutMotion.changedIndices(originals: [a, b], targets: [a.offsetBy(dx: 0.5, dy: 0), b.offsetBy(dx: 20, dy: 0)]), [1])
    }
    func testReduceMotionDisablesDecorativeTransitions() {
        XCTAssertFalse(LayoutMotion.shouldAnimate(requested: true, reduceMotion: true))
        XCTAssertFalse(LayoutMotion.shouldAnimate(requested: false, reduceMotion: false))
        XCTAssertTrue(LayoutMotion.shouldAnimate(requested: true, reduceMotion: false))
    }
}
