import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class LayoutLibraryLiveTests: XCTestCase {
    func testAutoFillResolvesDistinctWindowsAndAppliesFrames() throws {
        try withLayoutFixture { windows in
            let template = try XCTUnwrap(LayoutTemplate.all.first { $0.id == "split" })
            let screen = WindowRuntime.mainUsableScreen()
            let items = windows.enumerated().map { index, window in
                LayoutWindowItem(id: "fixture-\(index)", element: window, title: "Fixture", appName: "Fixture",
                    bundleID: "com.example.fixture", appIcon: nil, role: .other)
            }
            let assignments = LayoutAssignment.autoFill(template: template, windows: items)
            let resolved = LayoutAssignment.assignedWindows(assignments: assignments, windows: items)
            let selected = try template.slots.map { try XCTUnwrap(resolved[$0.id]?.element) }
            XCTAssertEqual(selected.count, 2)
            XCTAssertFalse(CFEqual(selected[0], selected[1]))
            let frames = template.slots.map { LayoutAssignment.frameForSlot($0, in: screen) }
            XCTAssertTrue(LayoutMotion.apply(windows: selected, frames: frames, duration: 0.24,
                animated: false, screenHeight: 0, screen: screen))
            for (window, expected) in zip(selected, frames) {
                XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(window)), expected, tolerance: 3))
            }
        }
    }
    func testQuickApplyPlacesWindowsAndRepeatIsStable() throws {
        // Cold app indexing can outlast a Stage Manager transition. Initialize
        // before capturing the screen geometry used by this fixture assertion.
        let library = LayoutLibrary.shared
        try withLayoutFixture { windows in
            let pair = Array(windows.prefix(2))
            let template = try XCTUnwrap(LayoutTemplate.all.first { $0.id == "split" })
            for _ in 0..<2 {
                // Stage Manager animates its thumbnails when the active group
                // changes. Compare against a settled boundary for each apply.
                var screen = WindowRuntime.usableScreen(containing: try XCTUnwrap(AXWindowOps.frame(pair[0])))
                var stable = 0
                let deadline = Date().addingTimeInterval(5)
                repeat {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    let next = WindowRuntime.usableScreen(containing: try XCTUnwrap(AXWindowOps.frame(pair[0])))
                    stable = WindowServerList.framesMatch(next, screen, tolerance: 1) ? stable + 1 : 0
                    screen = next
                } while stable < 4 && Date() < deadline
                library.quickApply(templateID: "split", triggerWindow: pair[0], windows: pair)
                for (window, slot) in zip(pair, template.slots) {
                    let actual = try XCTUnwrap(AXWindowOps.frame(window))
                    let expected = LayoutAssignment.frameForSlot(slot, in: screen)
                    XCTAssertTrue(WindowServerList.framesMatch(actual, expected, tolerance: 3), "actual=\(actual) expected=\(expected)")
                }
            }
        }
    }
}
