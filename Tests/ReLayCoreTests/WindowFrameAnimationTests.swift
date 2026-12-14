import XCTest
@testable import ReLayCore
final class WindowFrameAnimationTests: XCTestCase {
    func testSharedCurveStaysInsideBoundsAndEndsExactly() {
        let start = CGRect(x: 200, y: 80, width: 800, height: 600)
        let end = CGRect(x: 1000, y: 38, width: 900, height: 1117)
        XCTAssertEqual(WindowFrameAnimation.easedProgress(0), 0)
        XCTAssertEqual(WindowFrameAnimation.easedProgress(1), 1)
        // Halfway is already on the target. The rest is a short settle back from a small overshoot.
        XCTAssertGreaterThan(WindowFrameAnimation.easedProgress(0.5), 0.95)
        var peak: CGFloat = 0
        for i in 0...60 {
            let p = CGFloat(i) / 60
            let eased = WindowFrameAnimation.easedProgress(p)
            peak = max(peak, eased)
            XCTAssertGreaterThanOrEqual(eased, 0)
            XCTAssertLessThanOrEqual(eased, 1.08)
            let frame = WindowFrameAnimation.frames(from: [start], to: [end], progress: p)[0]
            XCTAssertGreaterThanOrEqual(frame.minX, 160)
            XCTAssertLessThanOrEqual(frame.maxX, 1980)
            XCTAssertGreaterThanOrEqual(frame.width, 800)
            XCTAssertLessThanOrEqual(frame.width, 900)
        }
        XCTAssertGreaterThan(peak, 1)
        XCTAssertEqual(WindowFrameAnimation.frames(from: [start], to: [end], progress: 1), [end])
    }
    func testRepeatedFrameDoesNotRewrite() {
        let start = CGRect(x: 0, y: 0, width: 800, height: 600)
        let target = CGRect(x: 500, y: 0, width: 900, height: 600)
        var writes = 0
        let animation = WindowFrameAnimation(originals: [start], targets: [target], duration: 0.18, startedAt: 10,
            write: { _ in writes += 1; return true }, complete: { })
        animation.advance(at: 10.04)
        animation.advance(at: 10.04)
        XCTAssertEqual(writes, 1)
    }
    func testRealIntermediateWritesAndCancellationPreventStaleFrames() {
        let start = CGRect(x: 0, y: 0, width: 800, height: 600)
        let target = CGRect(x: 500, y: 0, width: 900, height: 600)
        var writes: [[CGRect]] = [], finishes = 0
        let animation = WindowFrameAnimation(originals: [start], targets: [target], duration: 0.24, startedAt: 10,
            write: { writes.append($0); return true }, complete: { finishes += 1 })
        animation.advance(at: 10.06)
        XCTAssertNotEqual(writes[0][0], start); XCTAssertNotEqual(writes[0][0], target)
        animation.cancel(); animation.advance(at: 11)
        XCTAssertEqual(writes.count, 1); XCTAssertEqual(finishes, 0)
    }
    func testRejectedFrameFinishesOnceForConstraintRecovery() {
        var finishes = 0, writes = 0
        let f = CGRect(x: 0, y: 0, width: 800, height: 600)
        let animation = WindowFrameAnimation(originals: [f], targets: [f.offsetBy(dx: 200, dy: 0)], duration: 0.24, startedAt: 10,
            write: { _ in writes += 1; return false }, complete: { finishes += 1 })
        animation.advance(at: 10.06); animation.advance(at: 10.24)
        XCTAssertEqual(writes, 1); XCTAssertEqual(finishes, 1)
    }
}
