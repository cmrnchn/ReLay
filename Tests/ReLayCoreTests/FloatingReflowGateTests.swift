import XCTest
@testable import ReLayCore

final class FloatingReflowGateTests: XCTestCase {
    private let frame = CGRect(x: 900, y: 80, width: 400, height: 400)
    func testWaitsForSettledGeometryAndDoesNotRepeat() {
        var gate = FloatingReflowGate()
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 0, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 0.2, mouseDown: false))
        XCTAssertTrue(gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 0.4, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 1, mouseDown: false))
    }
    func testHeldDragWaitsUntilAfterReleaseEvenIfStationary() {
        var gate = FloatingReflowGate()
        _ = gate.observe(obstacles: [frame], documentIDs: [1], at: 0, mouseDown: true)
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [1], at: 2, mouseDown: true))
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [1], at: 2.1, mouseDown: false))
        XCTAssertTrue(gate.observe(obstacles: [frame], documentIDs: [1], at: 2.5, mouseDown: false))
    }
    func testFocusOrderDoesNotReflowButNewStageMembershipDoes() {
        var gate = FloatingReflowGate()
        _ = gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 0, mouseDown: false)
        _ = gate.observe(obstacles: [frame], documentIDs: [1, 2], at: 0.4, mouseDown: false)
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [2, 1], at: 1, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [frame], documentIDs: [3], at: 2, mouseDown: false))
        XCTAssertTrue(gate.observe(obstacles: [frame], documentIDs: [3], at: 2.4, mouseDown: false))
    }
    func testOneDocumentIsNotMovedAroundFloaters() {
        XCTAssertFalse(FloatingReflowGate.movesDocuments(count: 1))
        XCTAssertFalse(FloatingReflowGate.movesDocuments(count: 0))
        XCTAssertTrue(FloatingReflowGate.movesDocuments(count: 2))
        let current = CGRect(x: 0, y: 0, width: 800, height: 600)
        let shifted = current.offsetBy(dx: 40, dy: 0)
        XCTAssertFalse(FloatingReflowGate.changesFrames([current], to: [shifted]))
        XCTAssertTrue(FloatingReflowGate.changesFrames([current, shifted], to: [shifted, current]))
        XCTAssertFalse(FloatingReflowGate.changesFrames([current, shifted], to: [current, shifted]))
    }
    func testClosingFloaterLeavesTheDeskAlone() {
        var gate = FloatingReflowGate()
        _ = gate.observe(obstacles: [frame], documentIDs: [1], at: 0, mouseDown: false)
        _ = gate.observe(obstacles: [frame], documentIDs: [1], at: 0.4, mouseDown: false)
        XCTAssertFalse(gate.observe(obstacles: [], documentIDs: [1], at: 1, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [], documentIDs: [1], at: 1.4, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [], documentIDs: [1], at: 2, mouseDown: false))
        XCTAssertFalse(FloatingReflowGate.shouldReflow(documentCount: 2, obstacleCount: 0))
        XCTAssertTrue(FloatingReflowGate.shouldReflow(documentCount: 2, obstacleCount: 1))
    }
}
