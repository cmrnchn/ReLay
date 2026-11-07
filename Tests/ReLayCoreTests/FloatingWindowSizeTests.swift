import XCTest
import ApplicationServices
@testable import ReLayCore

final class FloatingWindowSizeTests: XCTestCase {
    func testUnknownFloatingFrameUsesCompactSquareInsteadOfFullscreen() {
        let screen = CGRect(x: 200, y: 30, width: 1600, height: 1000)
        XCTAssertEqual(LayoutFrameResolver.frame(for: .floating, in: screen),
                       CGRect(x: 800, y: 330, width: 400, height: 400))
    }

    func testFloatingFallbackFitsSmallUsableScreen() {
        XCTAssertEqual(LayoutFrameResolver.frame(for: .floating,
            in: CGRect(x: 100, y: 50, width: 300, height: 250)),
            CGRect(x: 104, y: 54, width: 292, height: 242))
    }

    func testReturnToFloatingWithoutRememberedFrameIsNotFullscreen() {
        let screen = CGRect(x: 0, y: 30, width: 1600, height: 1000)
        let window = AXUIElementCreateApplication(4242)
        var state = State()
        state.layout = .center
        let config = Config(lockThreshold: 20, cancelThreshold: 25, actionThreshold: 100,
                            flickVelocity: 800, snapDuration: 0.24, layoutGap: 8)
        state = reduce(state, Input(dx: 0, dy: 0, phase: .began, window: window,
            screenFrame: screen, startFrame: .zero), config: config)
        state = reduce(state, Input(dx: 0, dy: 200, phase: .ended, window: window,
            screenFrame: screen, startFrame: .zero), config: config)
        XCTAssertEqual(state.layout, .floating)
        XCTAssertEqual(state.targetFrame, CGRect(x: 600, y: 330, width: 400, height: 400))
    }

    func testReturningToFloatingPreservesUserFrameInsteadOfDefaultSize() {
        let screen = CGRect(x: 0, y: 30, width: 1600, height: 1000)
        let remembered = CGRect(x: 1050, y: 150, width: 460, height: 520)
        let current = CGRect(x: 200, y: 30, width: 1200, height: 1000)
        let window = AXUIElementCreateApplication(4242)
        var state = State()
        state.layout = .center
        state.floatingFrame = remembered
        let config = Config(lockThreshold: 20, cancelThreshold: 25, actionThreshold: 100,
                            flickVelocity: 800, snapDuration: 0.24, layoutGap: 8)
        state = reduce(state, Input(dx: 0, dy: 0, phase: .began, window: window,
            screenFrame: screen, startFrame: current), config: config)
        state = reduce(state, Input(dx: 0, dy: 200, phase: .ended, window: window,
            screenFrame: screen, startFrame: current), config: config)
        XCTAssertEqual(state.layout, .floating)
        XCTAssertEqual(state.targetFrame, remembered)
    }
}
