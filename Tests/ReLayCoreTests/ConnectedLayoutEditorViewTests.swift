import AppKit
import XCTest
@testable import ReLayCore

@MainActor
final class ConnectedLayoutEditorViewTests: XCTestCase {
    private func editor(layout: ConnectedLayout = ConnectedLayout(), minimums: [Int: CGSize] = [:], gap: CGFloat = 8, onChange: @escaping (ConnectedLayout) -> Void = { _ in }) -> ConnectedLayoutEditorView {
        ConnectedLayoutEditorView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), layout: layout, assignments: [:], screenSize: CGSize(width: 1200, height: 800), minimums: minimums, gap: gap, onChange: onChange, onAssign: { _, _ in }, onClear: { _ in })
    }

    func testAddStopsAtSixAndNotifiesOnlyForChanges() {
        var changes = 0
        let view = editor(onChange: { _ in changes += 1 })
        for _ in 0..<8 { view.addBlock() }
        XCTAssertEqual(view.draft.blockIDs.count, 6)
        XCTAssertEqual(changes, 4)
    }

    func testRemoveKeepsAtLeastOneAndSelectionValid() {
        let view = editor()
        for _ in 0..<8 { view.removeSelectedBlock() }
        XCTAssertEqual(view.draft.blockIDs.count, 1)
        XCTAssertTrue(view.draft.blockIDs.contains(view.selectedBlockID))
    }

    func testRepeatedSplitsCannotCollapseEmptyNeighbors() {
        let view = editor(minimums: [0: CGSize(width: 300, height: 400)])
        for _ in 0..<8 { view.addBlock() }
        var minimums = Dictionary(uniqueKeysWithValues: view.draft.blockIDs.map { ($0, CGSize(width: 80, height: 60)) })
        minimums[0] = CGSize(width: 300, height: 400)
        XCTAssertNotNil(view.draft.frames(in: CGRect(x: 0, y: 0, width: 1200, height: 800), minimums: minimums, gap: 8), "Empty neighbors must retain a visible, draggable footprint")
    }

    func testExternalUpdateDoesNotEchoChangeAndRepairsSelection() {
        var changes = 0
        let view = editor(onChange: { _ in changes += 1 })
        let replacement = ConnectedLayout(count: 1)
        view.update(layout: replacement, assignments: [:], screenSize: CGSize(width: 800, height: 600), minimums: [:], maximums: [:])
        XCTAssertEqual(view.draft, replacement)
        XCTAssertTrue(replacement.blockIDs.contains(view.selectedBlockID))
        XCTAssertEqual(changes, 0)
    }

    func testInvalidSplitIsNotAdopted() {
        let layout = ConnectedLayout(count: 1)
        let view = editor(layout: layout, minimums: [layout.blockIDs[0]: CGSize(width: 1200, height: 800)])
        view.addBlock()
        XCTAssertEqual(view.draft, layout)
    }

    func testDefaultGapRejectsSplitThatOnlyFitsWithoutPaddingAndExplainsWhy() {
        let layout = ConnectedLayout(count: 1)
        let view = editor(layout: layout, minimums: [0: CGSize(width: 600, height: 400), 1: CGSize(width: 600, height: 400)])
        view.addBlock()
        XCTAssertEqual(view.draft, layout)
        XCTAssertTrue(view.accessibilityHelp()?.contains("Cannot add") == true)
        let withoutGap = editor(layout: layout, minimums: [0: CGSize(width: 600, height: 400), 1: CGSize(width: 600, height: 400)], gap: 0)
        withoutGap.addBlock()
        XCTAssertEqual(withoutGap.draft.blockIDs.count, 2)
    }

    func testToolbarAndPreviewSurviveBoundsChanges() {
        let view = editor()
        view.frame.size = CGSize(width: 320, height: 260)
        view.layoutSubtreeIfNeeded()
        let buttons = view.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 3)
        XCTAssertTrue(buttons.allSatisfy { view.bounds.contains($0.frame) })
        XCTAssertTrue(view.isFlipped)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testBodyDropSwapsBlocksWithoutChangingAssignments() {
        let view = editor()
        let original = view.draft
        // A 1200:800 screen fits at (69,76), 462x308 inside the 600x400 view.
        // Obtain block centers from model geometry, then map them into that preview.
        let frames = original.frames(in: CGRect(x: 0, y: 0, width: 1200, height: 800))!
        let ids = original.blockIDs
        func point(_ id: Int) -> CGPoint {
            let r = frames[id]!
            return CGPoint(x: 69 + r.midX * 0.385, y: 76 + r.midY * 0.385)
        }
        view.mouseDown(with: mouse(.leftMouseDown, point(ids[0])))
        view.mouseDragged(with: mouse(.leftMouseDragged, point(ids[1])))
        var expected = original
        expected.swap(ids[0], ids[1])
        XCTAssertEqual(view.draft, expected, "Other blocks must react before mouse-up")
        view.mouseDragged(with: mouse(.leftMouseDragged, point(ids[0])))
        XCTAssertEqual(view.draft, original, "Returning to the starting region restores the original draft")
        view.mouseDragged(with: mouse(.leftMouseDragged, point(ids[1])))
        XCTAssertEqual(view.draft, expected)
        view.mouseUp(with: mouse(.leftMouseUp, point(ids[1])))
        XCTAssertEqual(view.draft, expected)
    }

    func testClickWithoutDragOnlySelects() {
        var changes = 0
        let view = editor(onChange: { _ in changes += 1 })
        let original = view.draft
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 180, y: 200)))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 180, y: 200)))
        XCTAssertEqual(view.draft, original)
        XCTAssertEqual(changes, 0)
    }

    func testOuterCornerStillMovesItsSharedEdge() throws {
        let view = editor()
        let original = try XCTUnwrap(view.draft.frames(in: CGRect(x: 0, y: 0, width: 1200, height: 800), gap: 8)?[0])
        let corner = CGPoint(x: 69 + original.maxX * 0.385, y: 76)
        view.mouseDown(with: mouse(.leftMouseDown, view.convert(corner, to: nil)))
        view.mouseDragged(with: mouse(.leftMouseDragged, view.convert(CGPoint(x: corner.x + 50, y: corner.y), to: nil)))
        let changed = try XCTUnwrap(view.draft.frames(in: CGRect(x: 0, y: 0, width: 1200, height: 800), gap: 8)?[0])
        XCTAssertGreaterThan(changed.width, original.width, "A fixed outer top edge must not veto the shared right edge")
    }
}
