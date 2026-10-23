import XCTest
@testable import ReLayCore

final class WindowLayoutPlannerTests: XCTestCase {
    func testSpatialReflowKeepsCornerSurvivorsAndFitsTallRightWindow() throws {
        let old = [CGRect(x: 0, y: 0, width: 880, height: 580),
                   CGRect(x: 900, y: 0, width: 880, height: 580),
                   CGRect(x: 0, y: 600, width: 880, height: 580)]
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1200)
        let sizes = [CGSize(width: 320, height: 260), CGSize(width: 320, height: 1000), CGSize(width: 320, height: 260)]
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .spatial(old), minimumSizes: sizes, in: screen, gap: 8))
        XCTAssertLessThan(frames[0].midY, frames[2].midY)
        XCTAssertLessThan(frames[0].midX, frames[1].midX)
        XCTAssertLessThan(frames[2].midX, frames[1].midX)
        XCTAssertGreaterThanOrEqual(frames[1].height, 1000)
        for (i, frame) in frames.enumerated() {
            XCTAssertTrue(screen.contains(frame))
            XCTAssertGreaterThanOrEqual(frame.height, sizes[i].height)
            for other in frames.dropFirst(i + 1) {
                XCTAssertTrue(frame.intersection(other).isNull || frame.intersection(other).isEmpty)
            }
        }
        XCTAssertNil(WindowLayoutPlanner.frames(plan: .spatial(old), minimumSizes:
            [CGSize(width: 320, height: 700), sizes[1], CGSize(width: 320, height: 700)], in: screen, gap: 8),
            "Do not silently rearrange rows when minimum sizes make their arrangement impossible")
    }
    private let usable = CGRect(x: 160, y: 38, width: 1760, height: 1117)
    private let floor = CGSize(width: 320, height: 280)
    private func check(_ frames: [CGRect], minima: [CGSize]) {
        XCTAssertEqual(frames.count, minima.count)
        for (i, frame) in frames.enumerated() {
            XCTAssertTrue(usable.contains(frame))
            XCTAssertGreaterThanOrEqual(frame.width, minima[i].width)
            XCTAssertGreaterThanOrEqual(frame.height, minima[i].height)
            for other in frames.dropFirst(i + 1) {
                XCTAssertTrue(frame.intersection(other).isNull || frame.intersection(other).isEmpty)
            }
        }
    }
    func testGridAdaptsRowHeightForChatGPTAndAvoidsDockAndStageStrip() throws {
        let minima = [floor, floor, floor, CGSize(width: 640, height: 600)]
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .grid, minimumSizes: minima, in: usable, gap: 8))
        check(frames, minima: minima)
        XCTAssertEqual(frames[3].height, 600)
        XCTAssertEqual(frames[2].minY, frames[3].minY)
        XCTAssertEqual(frames[0].maxY, frames[1].maxY)
    }
    func testSwipeRearrangesThreePeersIncludingTallChatGPT() throws {
        let minima = [floor, CGSize(width: 500, height: 300), CGSize(width: 500, height: 300), CGSize(width: 640, height: 600)]
        for layout in [WindowLayoutState.leftHalf, .rightHalf, .leftThird, .rightThird, .leftTwoThirds, .rightTwoThirds] {
            let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .companions(layout), minimumSizes: minima, in: usable, gap: 8))
            check(frames, minima: minima)
            XCTAssertEqual(frames[0].height, usable.height - 8)
        }
    }
    func testNormalAppsIncludingChatGPTAreNotRestrictedToAnAllowlist() {
        for bundle in ["com.openai.codex", "com.openai.chat", "org.mozilla.firefox", "com.google.Chrome", "com.example.new-app"] {
            XCTAssertTrue(WindowEligibility.isMutableApp(bundleID: bundle))
        }
    }
    func testImpossibleLayoutIsRejectedInsteadOfOverlapping() {
        let minima = Array(repeating: CGSize(width: 900, height: 800), count: 4)
        XCTAssertNil(WindowLayoutPlanner.frames(plan: .grid, minimumSizes: minima, in: usable, gap: 8))
        XCTAssertNil(WindowLayoutPlanner.frames(plan: .companions(.leftHalf), minimumSizes: minima, in: usable, gap: 8))
    }
}
