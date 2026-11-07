import XCTest
@testable import ReLayCore

final class FloatingExclusionPlannerTests: XCTestCase {
    private let screen = CGRect(x: 160, y: 38, width: 1760, height: 1050)
    private let floater = CGRect(x: 1420, y: 150, width: 400, height: 400)
    private func plan(_ current: [CGRect], obstacles: [CGRect]? = nil,
                      minimum: CGSize = CGSize(width: 320, height: 280),
                      maximum: CGSize = CGSize(width: 10000, height: 10000)) -> [CGRect]? {
        FloatingExclusionPlanner.frames(current: current,
            minimumSizes: Array(repeating: minimum, count: current.count),
            maximumSizes: Array(repeating: maximum, count: current.count),
            obstacles: obstacles ?? [floater], screen: screen, gap: 8)
    }
    private func check(_ frames: [CGRect], obstacles: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        for (i, frame) in frames.enumerated() {
            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(frame), file: file, line: line)
            for obstacle in obstacles {
                XCTAssertTrue(frame.intersection(obstacle.insetBy(dx: -7, dy: -7)).isEmpty, file: file, line: line)
            }
            for prior in frames.prefix(i) { XCTAssertTrue(frame.intersection(prior).isEmpty, file: file, line: line) }
        }
    }
    func testOneDocumentUsesLargeFreeRegionBesideFloater() throws {
        let frames = try XCTUnwrap(plan([screen]))
        check(frames, obstacles: [floater])
        XCTAssertLessThanOrEqual(frames[0].maxX, 1412)
        XCTAssertGreaterThan(frames[0].width * frames[0].height, 1_000_000)
    }
    func testTwoDocumentsUseFreeSpaceWithoutSwappingSides() throws {
        let frames = try XCTUnwrap(plan([CGRect(x: 160, y: 38, width: 900, height: 1050),
                                        CGRect(x: 1080, y: 600, width: 840, height: 488)]))
        check(frames, obstacles: [floater])
        XCTAssertLessThan(frames[0].midX, frames[1].midX)
    }
    func testCentralAndMultipleFloatersNeverOverlapDocuments() throws {
        let obstacles = [CGRect(x: 800, y: 250, width: 400, height: 400),
                         CGRect(x: 1500, y: 650, width: 300, height: 300)]
        let frames = try XCTUnwrap(plan([CGRect(x: 160, y: 38, width: 600, height: 1050),
                                        CGRect(x: 1200, y: 38, width: 700, height: 500)], obstacles: obstacles))
        check(frames, obstacles: obstacles)
    }
    func testCoveredScreenRejectsEntireArrangement() {
        XCTAssertNil(plan([screen], obstacles: [screen]))
    }
    func testImpossibleNativeMinimumRejectsWithoutFallbackOverlap() {
        XCTAssertNil(plan([screen], minimum: CGSize(width: 1600, height: 1000)))
    }
    func testFixedSizeAppRetainsItsNativeSize() throws {
        let frames = try XCTUnwrap(plan([screen], minimum: CGSize(width: 668, height: 600), maximum: CGSize(width: 668, height: 600)))
        XCTAssertEqual(frames[0].size, CGSize(width: 668, height: 600))
        check(frames, obstacles: [floater])
    }
    func testObstacleOutsideDisplayDoesNotShrinkAvailableSpace() throws {
        let frames = try XCTUnwrap(plan([screen], obstacles: [CGRect(x: -900, y: 50, width: 400, height: 400)]))
        XCTAssertEqual(frames[0], CGRect(x: 164, y: 42, width: 1752, height: 1042))
    }
    func testPartiallyOffscreenFloaterOnlyReservesItsVisibleFootprint() throws {
        let obstacle = CGRect(x: 100, y: 0, width: 400, height: 400)
        let frames = try XCTUnwrap(plan([screen], obstacles: [obstacle]))
        check(frames, obstacles: [obstacle])
        XCTAssertGreaterThanOrEqual(frames[0].minX, 508)
    }
    func testFocusPermutationDoesNotChangeSpatialAssignments() throws {
        let current = [CGRect(x: 160, y: 38, width: 900, height: 1050),
                       CGRect(x: 1080, y: 600, width: 840, height: 488)]
        let forward = try XCTUnwrap(plan(current))
        let reverse = try XCTUnwrap(plan(Array(current.reversed())))
        XCTAssertEqual(forward, Array(reverse.reversed()))
    }
    func testSixDocumentsFitWithoutOverlappingFloatOrEachOther() throws {
        let current = (0..<6).map { i in CGRect(x: 160 + (i % 3) * 580, y: 38 + (i / 3) * 525,
                                              width: 570, height: 515) }
        let frames = try XCTUnwrap(plan(current, minimum: CGSize(width: 160, height: 180)))
        XCTAssertEqual(frames.count, 6)
        check(frames, obstacles: [floater])
    }
    func testOnlySideSwappedFitIsRejected() {
        let current = [CGRect(x: 0, y: 0, width: 750, height: 700),
                       CGRect(x: 900, y: 0, width: 300, height: 700)]
        let sizes = [CGSize(width: 750, height: 700), CGSize(width: 300, height: 700)]
        XCTAssertNil(FloatingExclusionPlanner.frames(current: current, minimumSizes: sizes, maximumSizes: sizes,
            obstacles: [CGRect(x: 320, y: 0, width: 80, height: 800)],
            screen: CGRect(x: 0, y: 0, width: 1200, height: 800), gap: 8))
    }
}
