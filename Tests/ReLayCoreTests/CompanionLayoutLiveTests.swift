import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class CompanionLayoutLiveTests: XCTestCase {
    func testCompanionsRespectCapacityAndNativeConstraints() throws {
        try withLayoutFixture { windows in
            let screen = WindowRuntime.mainUsableScreen()
            let frames = LayoutFrameResolver.companionFrames(for: .leftHalf, count: 4, in: screen)
            XCTAssertEqual(frames.count, 3)
            let targets = [LayoutFrameResolver.frame(for: .leftHalf, in: screen)] + frames
            XCTAssertTrue(LayoutMotion.apply(windows: windows, frames: targets, duration: 0.24,
                animated: false, screenHeight: 0, plan: .companions(.leftHalf), screen: screen))
            var placed: [CGRect] = []
            for (index, window) in windows.enumerated() {
                let frame = try XCTUnwrap(AXWindowOps.frame(window))
                if index == 0 {
                    XCTAssertLessThanOrEqual(frame.maxX, screen.midX + 1)
                } else {
                    XCTAssertGreaterThanOrEqual(frame.minX, screen.midX - 1)
                }
                XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(frame))
                XCTAssertGreaterThanOrEqual(frame.height, AXWindowOps.minimumSize(for: window).height - 1)
                for prior in placed { XCTAssertTrue(prior.intersection(frame).isEmpty) }
                placed.append(frame)
            }
        }
    }
}
