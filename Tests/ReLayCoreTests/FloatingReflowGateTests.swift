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
    func testClosingFloaterTriggersOneSpaceRecovery() {
        var gate = FloatingReflowGate()
        _ = gate.observe(obstacles: [frame], documentIDs: [1], at: 0, mouseDown: false)
        _ = gate.observe(obstacles: [frame], documentIDs: [1], at: 0.4, mouseDown: false)
        XCTAssertFalse(gate.observe(obstacles: [], documentIDs: [1], at: 1, mouseDown: false))
        XCTAssertTrue(gate.observe(obstacles: [], documentIDs: [1], at: 1.4, mouseDown: false))
        XCTAssertFalse(gate.observe(obstacles: [], documentIDs: [1], at: 2, mouseDown: false))
    }
}
