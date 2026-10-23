import XCTest
@testable import ReLayCore
final class WindowSizingPolicyTests: XCTestCase {
    func testFixedSettingsCanSitBesideFullHeightBrowser() throws {
        let bounds = CGRect(x: 160, y: 38, width: 1760, height: 1117)
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .grid,
            minimumSizes: [CGSize(width: 668, height: 600), CGSize(width: 800, height: 280)],
            maximumSizes: [CGSize(width: 668, height: 600), CGSize(width: CGFloat.infinity, height: CGFloat.infinity)],
            in: bounds, gap: 8))
        XCTAssertEqual(frames[0], CGRect(x: 164, y: 42, width: 668, height: 600))
        XCTAssertEqual(frames[1], CGRect(x: 840, y: 42, width: 1076, height: 1109))
        XCTAssertTrue(frames[0].intersection(frames[1]).isEmpty)
    }

    func testTwoReadableBrowsersAreRejectedWhenDisplayCannotFitThem() {
        XCTAssertNil(WindowLayoutPlanner.frames(plan: .grid,
            minimumSizes: [CGSize(width: 800, height: 280), CGSize(width: 800, height: 280)],
            in: CGRect(x: 160, y: 38, width: 1352, height: 920), gap: 8))
    }

    func testTwoFixedWindowsKeepTheirSizesInsteadOfBeingStretched() throws {
        let fixed = CGSize(width: 668, height: 600)
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .grid,
            minimumSizes: [fixed, fixed], maximumSizes: [fixed, fixed],
            in: CGRect(x: 0, y: 0, width: 1800, height: 1200), gap: 8))
        XCTAssertEqual(frames.map(\.size), [fixed, fixed])
        XCTAssertEqual(frames[1].minX - frames[0].maxX, 8)
    }
    func testSafariReceivesReadableContentWidth() {
        let native = CGSize(width: 320, height: 280)
        XCTAssertEqual(WindowSizingPolicy.minimum(bundleID: "com.apple.Safari", observed: native).width, 800)
        XCTAssertEqual(WindowSizingPolicy.minimum(bundleID: "com.apple.Safari", observed: native, webContentInset: 240).width, 1040)
    }
    func testNativeAppKeepsItsOwnLimitsAndLargeBrowserMinimaArePreserved() {
        XCTAssertEqual(WindowSizingPolicy.minimum(bundleID: "com.apple.systempreferences", observed: CGSize(width: 668, height: 600)), CGSize(width: 668, height: 600))
        XCTAssertEqual(WindowSizingPolicy.minimum(bundleID: "com.apple.Safari", observed: CGSize(width: 1200, height: 600)).width, 1200)
    }
    func testFixedSettingsWindowRedistributesSpaceToOtherWindows() throws {
        let bounds = CGRect(x: 160, y: 38, width: 1760, height: 1117)
        let minima = [CGSize(width: 668, height: 600), CGSize(width: 800, height: 280), CGSize(width: 800, height: 280), CGSize(width: 640, height: 280)]
        let maxima = [CGSize(width: 668, height: 600)] + Array(repeating: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), count: 3)
        let frames = try XCTUnwrap(WindowLayoutPlanner.frames(plan: .grid, minimumSizes: minima, maximumSizes: maxima, in: bounds, gap: 8))
        XCTAssertEqual(frames[0].size, CGSize(width: 668, height: 600))
        for (i, frame) in frames.enumerated() {
            XCTAssertTrue(bounds.contains(frame))
            XCTAssertGreaterThanOrEqual(frame.width, minima[i].width)
            for other in frames.dropFirst(i + 1) { XCTAssertTrue(frame.intersection(other).isEmpty || frame.intersection(other).isNull) }
        }
    }
}
