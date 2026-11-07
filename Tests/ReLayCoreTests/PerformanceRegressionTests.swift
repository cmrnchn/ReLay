import XCTest
@testable import ReLayCore

final class PerformanceRegressionTests: XCTestCase {
    func testGestureScreenIsResolvedOnceAndReleasedOnReset() {
        var cache = GestureScreenCache()
        var reads = 0
        let first = CGRect(x: 0, y: 25, width: 1200, height: 775)
        let second = CGRect(x: 1200, y: 25, width: 1000, height: 775)
        func resolve(_ frame: CGRect) -> CGRect {
            reads += 1
            return reads == 1 ? first : second
        }
        let frame = CGRect(x: 50, y: 50, width: 600, height: 500)
        XCTAssertEqual(cache.screen(for: .began, startFrame: frame, resolve: resolve), first)
        for phase in [WindowIntent.Phase.changed, .changed, .ended] {
            XCTAssertEqual(cache.screen(for: phase, startFrame: frame, resolve: resolve), first)
        }
        XCTAssertEqual(reads, 1)
        cache.reset()
        XCTAssertEqual(cache.screen(for: .changed, startFrame: frame, resolve: resolve), .zero)
        XCTAssertEqual(cache.screen(for: .began, startFrame: frame, resolve: resolve), second)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(cache.screen(for: .began, startFrame: .zero, resolve: resolve), .zero)
        XCTAssertEqual(reads, 2)
    }
}
