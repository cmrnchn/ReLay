import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class FloatingWindowLiveTests: XCTestCase {
    @MainActor func testDocumentsAvoidFloaterAndImpossibleFitLeavesFramesUnchanged() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_FLOATING_LIVE"] == "1", "Opt-in disposable floating-panel check")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required for test runner")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_FLOATING_FIXTURE_EXECUTABLE"]))
        try process.run()
        defer { LayoutMotion.cancelAnimations(); process.terminate(); process.waitUntilExit() }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        var windows: [AXUIElement] = []
        let deadline = Date().addingTimeInterval(10)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            windows = value as? [AXUIElement] ?? []
        } while windows.count < 2 && Date() < deadline
        XCTAssertTrue(try XCTUnwrap(NSRunningApplication(processIdentifier: process.processIdentifier)).activate(options: []))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let panel = try XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture panel" })
        let document = try XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture document" })
        let panelFrame = try XCTUnwrap(AXWindowOps.frame(panel))
        let start = try XCTUnwrap(AXWindowOps.frame(document))
        let screen = WindowRuntime.usableScreen(containing: start)
        let snapshotStarted = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(FloatingWindowCollector.snapshot().obstacles.contains { CFEqual($0.window, panel) },
                       "A floating panel stays on top and is not a layout obstacle")
        print("FLOATING_COLLECTION_MS=\((ProcessInfo.processInfo.systemUptime - snapshotStarted) * 1000)")
        let warmStarted = ProcessInfo.processInfo.systemUptime
        for _ in 0..<5 { _ = FloatingWindowCollector.snapshot() }
        print("FLOATING_COLLECTION_WARM_AVERAGE_MS=\((ProcessInfo.processInfo.systemUptime - warmStarted) * 200)")
        let entry = WindowServerList.Entry(pid: process.processIdentifier, bounds: start, layer: 0, alpha: 1)
        let watcher = FloatingReflowWatcher()
        watcher.reflow(snapshot: .init(obstacles: [.init(window: panel, frame: panelFrame)], documents: [entry]),
            changedAreas: [panelFrame])
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let adapted = try XCTUnwrap(AXWindowOps.frame(document))
        XCTAssertTrue(adapted.intersection(panelFrame.insetBy(dx: -7, dy: -7)).isEmpty)
        XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(adapted), "Stage Manager usable bounds must be respected")
        XCTAssertEqual(AXWindowOps.frame(panel), panelFrame, "The floater must not receive a resize or move")
        var notices = 0
        XCTAssertFalse(LayoutMotion.apply(windows: [document], frames: [screen], duration: 0.24, animated: false,
            screenHeight: 0, screen: screen, avoiding: [screen], onInsufficientSpace: {
                notices += 1; LayoutNotice.notEnoughSpace(on: screen)
            }))
        XCTAssertEqual(notices, 1)
        XCTAssertEqual(AXWindowOps.frame(document), adapted, "Impossible fit must perform no frame changes")
        XCTAssertEqual(AXWindowOps.frame(panel), panelFrame)
        XCTAssertTrue(AXWindowOps.setFrame(document, start))
        let unresolved = WindowServerList.Entry(pid: 999999, bounds: start.offsetBy(dx: 10, dy: 0), layer: 0, alpha: 1)
        watcher.reflow(snapshot: .init(obstacles: [.init(window: panel, frame: panelFrame)], documents: [entry, unresolved]),
            changedAreas: [panelFrame])
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(AXWindowOps.frame(document), start, "One unresolved document must prevent partial rearrangement")
        func text(in view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap { text(in: $0) }
        }
        XCTAssertTrue(NSApplication.shared.windows.contains { window in
            window.isVisible && window.contentView.map { text(in: $0).contains("Not enough space") } == true
        }, "Failure notice must actually be visible")
        let beforeDefaultPlacement = try XCTUnwrap(AXWindowOps.frame(document))
        let accepted = LayoutMotion.apply(windows: [document], frames: [screen], duration: 0.24, animated: false,
            screenHeight: 0, screen: screen, onInsufficientSpace: {})
        let afterDefaultPlacement = try XCTUnwrap(AXWindowOps.frame(document))
        if accepted {
            XCTAssertTrue(afterDefaultPlacement.intersection(panelFrame.insetBy(dx: -7, dy: -7)).isEmpty,
                          "Default gesture/workspace placement must collect the floating obstacle")
        } else {
            XCTAssertEqual(afterDefaultPlacement, beforeDefaultPlacement)
        }
        XCTAssertEqual(AXWindowOps.frame(panel), panelFrame)
        print("FLOATING_EXCLUSION_LIVE_VERIFIED documentAvoids=true floaterUnchanged=true usableScreen=true noFitAtomic=true noticeVisible=true")
    }

    @MainActor func testSmallFloatingToolbarIsNotIgnored() throws {
        try checkSpecialFixture(environment: "RELAY_FIXTURE_NARROW_PANEL") { panel, _ in
            let frame = try XCTUnwrap(AXWindowOps.frame(panel))
            XCTAssertLessThan(frame.height, 80)
            XCTAssertFalse(FloatingWindowCollector.snapshot().obstacles.contains { CFEqual($0.window, panel) },
                           "A small floating panel stays on top and does not reserve a tile")
            XCTAssertEqual(AXWindowOps.frame(panel), frame)
        }
    }

    @MainActor func testUnadvertisedNativeMinimumRestoresOriginalGeometry() throws {
        try checkSpecialFixture(environment: "RELAY_FIXTURE_HIDDEN_MIN") { panel, document in
            let panelFrame = try XCTUnwrap(AXWindowOps.frame(panel))
            let original = try XCTUnwrap(AXWindowOps.frame(document))
            let screen = WindowRuntime.usableScreen(containing: original)
            var notices = 0
            XCTAssertFalse(LayoutMotion.apply(windows: [document], frames: [screen], duration: 0.24, animated: false,
                screenHeight: 0, screen: screen, avoiding: [panelFrame], onInsufficientSpace: { notices += 1 }))
            XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(document)), original),
                          "Native clamping must roll back before reporting an unchanged layout")
            XCTAssertEqual(AXWindowOps.frame(panel), panelFrame)
            XCTAssertEqual(notices, 1)
        }
    }

    @MainActor private func checkSpecialFixture(environment: String,
        body: (AXUIElement, AXUIElement) throws -> Void) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_FLOATING_LIVE"] == "1", "Opt-in floating fixture")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_FLOATING_FIXTURE_EXECUTABLE"]))
        process.environment = ProcessInfo.processInfo.environment
        process.environment?[environment] = "1"
        try process.run()
        defer { LayoutMotion.cancelAnimations(); process.terminate(); process.waitUntilExit() }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        var windows: [AXUIElement] = []
        let deadline = Date().addingTimeInterval(10)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref)
            windows = ref as? [AXUIElement] ?? []
        } while windows.count < 2 && Date() < deadline
        _ = NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(options: [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        try body(XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture panel" }),
                 XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture document" }))
    }

    @MainActor func testPanelIsManualOnlyBeforeAndAfterExplicitFramePlacement() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_FLOATING_LIVE"] == "1", "Opt-in disposable floating-panel check")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required for test runner")
        let executable = try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_FLOATING_FIXTURE_EXECUTABLE"])
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        try process.run()
        defer { LayoutMotion.cancelAnimations(); process.terminate(); process.waitUntilExit() }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        var windows: [AXUIElement] = []
        let deadline = Date().addingTimeInterval(10)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            windows = value as? [AXUIElement] ?? []
        } while windows.count < 2 && Date() < deadline
        // An unbundled test process starts behind the current Stage Manager
        // group. Establish it before asserting a real topmost hit.
        let running = try XCTUnwrap(NSRunningApplication(processIdentifier: process.processIdentifier))
        XCTAssertTrue(running.activate(options: []))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let panel = try XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture panel" })
        let document = try XCTUnwrap(windows.first { AXWindowOps.title($0) == "ReLay floating fixture document" })
        let original = try XCTUnwrap(AXWindowOps.frame(panel))
        let originalDocument = try XCTUnwrap(AXWindowOps.frame(document))
        XCTAssertFalse(AXWindowOps.isStandardWindow(panel), "Automatic placement must ignore floating panels")
        XCTAssertTrue(AXWindowOps.isGestureWindow(panel), "An explicit swipe must still be allowed")
        XCTAssertTrue(AXWindowOps.isStandardWindow(document), "Same-app documents remain manageable")
        let screen = WindowRuntime.usableScreen(containing: original)
        let point = CGPoint(x: original.midX, y: original.minY + 12)
        let order = WindowServerList.onScreenOrder(normalLayerOnly: false)
        XCTAssertEqual(TitleBarHitTest.candidate(at: point, in: order,
            ownerAllowed: { WindowEligibility.isTileableApp(pid: $0) })?.pid, process.processIdentifier)
        let hit = try XCTUnwrap(TitleBarHitTest.windowForGesture(at: point))
        XCTAssertTrue(CFEqual(hit, panel), "Title-bar hit must bind the floating panel, not its document")
        let target = CGRect(x: screen.midX + 4, y: screen.minY + 4,
                            width: screen.width / 2 - 8, height: screen.height - 8)
        XCTAssertTrue(LayoutMotion.apply(windows: [panel], frames: [target], duration: 0.24,
            animated: false, screenHeight: 0, screen: screen, avoiding: []))
        XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(panel)), target))
        XCTAssertFalse(AXWindowOps.isStandardWindow(panel), "An explicit snap must not opt the panel into future automatic layouts")
        XCTAssertEqual(AXWindowOps.frame(document), originalDocument, "This isolated check must not move other windows")
        XCTAssertTrue(AXWindowOps.setFrame(panel, original))
        XCTAssertEqual(AXWindowOps.frame(panel), original)
        print("FLOATING_FIXTURE_VERIFIED autoExcluded=true titleBarTarget=true explicitPlacement=true remainsManualOnly=true documentUnmoved=true restoredOriginal=true")
    }
}
