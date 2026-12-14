import XCTest
@testable import ReLayCore

final class ScreenCenterTests: XCTestCase {
    func testPhysicalCenterSplitsUsableFrameWithoutEnteringStageStrip() {
        let usable = CGRect(x: 160, y: 30, width: 1840, height: 1000)
        let left = LayoutFrameResolver.frame(for: .leftHalf, in: usable, gap: 8, centerX: 1000)
        let right = LayoutFrameResolver.frame(for: .rightHalf, in: usable, gap: 8, centerX: 1000)
        XCTAssertEqual(left.minX, 164)
        XCTAssertEqual(left.maxX, 996)
        XCTAssertEqual(right.minX, 1004)
        XCTAssertEqual(right.maxX, 1996)
    }

    func testGridUsesPhysicalCenterWithRightHandStrip() throws {
        let usable = CGRect(x: 0, y: 30, width: 1840, height: 1000)
        let frames = try XCTUnwrap(AutoLayoutEngine.frames(for: 4, in: usable, gap: 8, centerX: 1000))
        XCTAssertEqual(frames[0].maxX, 996)
        XCTAssertEqual(frames[1].minX, 1004)
        XCTAssertEqual(frames[2].maxX, 996)
        XCTAssertEqual(frames[3].minX, 1004)
    }

    func testMinimumWidthCanMoveTheSplit() throws {
        let usable = CGRect(x: 160, y: 30, width: 1840, height: 1000)
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .companions(.leftHalf), minimumSizes: [CGSize(width: 950, height: 1), .zero], in: usable, gap: 8, centerX: 1000))
        XCTAssertEqual(frames[0].width, 950)
        XCTAssertEqual(frames[1].minX, frames[0].maxX + 8)
    }

    func testCompanionPlannerUsesSameCenter() throws {
        let usable = CGRect(x: 160, y: 30, width: 1840, height: 1000)
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .companions(.leftHalf), minimumSizes: [.zero, .zero], in: usable, gap: 8, centerX: 1000))
        XCTAssertEqual(frames[0].maxX, 996)
        XCTAssertEqual(frames[1].minX, 1004)
    }
}
