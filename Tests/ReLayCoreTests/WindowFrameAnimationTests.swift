import XCTest
@testable import ReLayCore
final class WindowFrameAnimationTests: XCTestCase {
    func testSharedCurveStaysInsideBoundsAndEndsExactly() {
        let start = CGRect(x: 200, y: 80, width: 800, height: 600)
        let end = CGRect(x: 1000, y: 38, width: 900, height: 1117)
        var prior: CGFloat = -1
        for i in 0...60 {
            let p = CGFloat(i) / 60
            let eased = WindowFrameAnimation.easedProgress(p)
            XCTAssertGreaterThanOrEqual(eased, prior)
            XCTAssertGreaterThanOrEqual(eased, 0); XCTAssertLessThanOrEqual(eased, 1)
            prior = eased
            let frame = WindowFrameAnimation.frames(from: [start], to: [end], progress: p)[0]
            XCTAssertGreaterThanOrEqual(frame.minX, 200)
            XCTAssertLessThanOrEqual(frame.maxX, 1900)
            XCTAssertGreaterThanOrEqual(frame.width, 800)
        }
        XCTAssertEqual(WindowFrameAnimation.frames(from: [start], to: [end], progress: 1), [end])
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
