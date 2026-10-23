import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

/// Isolated AX smoke: only the four windows created by this test are moved.
final class FourWindowLiveTests: XCTestCase {
    func testNewSwipeStopsInFlightWindowAnimation() throws {
        try runFixture(interruptWithSwipe: true)
    }
    func testSpatialThreeWindowReflowWithSubtleFeedback() throws {
        let old = [CGRect(x: 0, y: 0, width: 800, height: 500),
                   CGRect(x: 900, y: 0, width: 800, height: 500),
                   CGRect(x: 0, y: 600, width: 800, height: 500)]
        try runFixture(plan: .spatial(old), windowCount: 3, animated: true)
    }
    func testFourFixtureWindowsLandInSeparateGridCells() throws { try runFixture() }
    func testGridRespectsFixedSizeSettingsStyleWindow() throws { try runFixture(animated: true, fixedSize: true) }
    func testGridAdaptsTo600PointMinimumHeight() throws { try runFixture(minimumHeight: 600) }
    func testExpandedWindowFitsThreePeersIncluding600PointWindow() throws {
        try runFixture(minimumHeight: 600, plan: .companions(.rightHalf))
    }
    func testAdaptiveLayoutsWithCurrentlyRunningApps() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_LIVE_APPS"] == "1",
                          "Set RELAY_LIVE_APPS=1 to resize and restore representative live app windows")
        try runFixture(actualApps: true)
    }
    private func runFixture(minimumHeight: Double? = nil, plan: WindowLayoutPlanner.Plan = .grid,
                            actualApps: Bool = false, windowCount: Int = 4, animated: Bool = false, fixedSize: Bool = false,
                            interruptWithSwipe: Bool = false) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_LIVE_SMOKE"] == "1",
                          "Set RELAY_LIVE_SMOKE=1 for isolated four-window AX smoke")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility not granted for test runner")
        XCTAssertTrue(Thread.isMainThread)
        // Capture the active Stage Manager group before the fixture can replace it.
        let originalScreen = WindowRuntime.mainUsableScreen()
        let originalOrder = WindowServerList.onScreenOrder()
        let originalApps = actualApps ? AXWindowOps.allVisible().filter { window in
            guard let frame = AXWindowOps.frame(window) else { return false }
            var pid: pid_t = 0
            AXUIElementGetPid(window, &pid)
            return WindowServerList.zOrder(of: frame, pid: pid, in: originalOrder, tolerance: 24) != nil
                && WindowEligibility.isTileableWindow(window, on: originalScreen)
        } : []
        let fixtureExecutable = try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_GRID_FIXTURE_EXECUTABLE"],
                                               "Compile Tests/Fixtures/FourWindowFixture.swift first")
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: fixtureExecutable)
        fixture.environment = ProcessInfo.processInfo.environment
        if let minimumHeight { fixture.environment?["RELAY_FIXTURE_MIN_HEIGHT"] = "\(minimumHeight)" }
        if fixedSize { fixture.environment?["RELAY_FIXTURE_FIXED_SIZE"] = "1" }
        try fixture.run()
        NSRunningApplication(processIdentifier: fixture.processIdentifier)?.activate(options: [.activateIgnoringOtherApps])
        defer { fixture.terminate(); fixture.waitUntilExit() }
        let screen = WindowRuntime.mainUsableScreen()
        let axApp = AXUIElementCreateApplication(fixture.processIdentifier)
        var available: [AXUIElement] = []
        let deadline = Date().addingTimeInterval(30)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success {
                available = ref as? [AXUIElement] ?? []
            }
        } while available.count < 4 && Date() < deadline
        let windows = try (0..<4).map { index in
            try XCTUnwrap(available.first { AXWindowOps.title($0) == "ReLay grid fixture \(index)" })
        }
        XCTAssertEqual(windows.count, 4)
        let template = LayoutTemplate.all.first { $0.id == "grid4" }!
        let items = windows.enumerated().map { index, window in
            LayoutWindowItem(id: "fixture-\(index)", element: window, title: "Fixture", appName: "Fixture",
                             bundleID: "com.example.grid-fixture", appIcon: nil, role: .other)
        }
        let assignments = LayoutAssignment.autoFill(template: template, windows: items)
        let resolved = LayoutAssignment.assignedWindows(assignments: assignments, windows: items)
        let assigned = try template.slots.prefix(windowCount).map { try XCTUnwrap(resolved[$0.id]?.element) }
        XCTAssertEqual(assigned.count, windowCount)
        defer { LayoutMotion.cancelAnimations() }
        if interruptWithSwipe {
            try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion bypasses animation")
            let window = assigned[0]
            let original = try XCTUnwrap(AXWindowOps.frame(window))
            XCTAssertTrue(LayoutMotion.apply(windows: [window], frames: [original.offsetBy(dx: 120, dy: 0)],
                duration: 0.24, animated: true, screenHeight: 0, screen: screen))
            let runtime = WindowRuntime()
            runtime.didReceive(WindowIntent(dx: 0, dy: 0, phase: .began, location: .zero))
            let stopped = try XCTUnwrap(AXWindowOps.frame(window))
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(window)), stopped, tolerance: 1),
                          "New swipe must prevent stale animation frame writes")
            runtime.didReceive(WindowIntent(dx: 0, dy: 0, phase: .cancelled, location: .zero))
            return
        }
        if actualApps {
            var seen = Set<String>()
            var checked = 0
            for window in originalApps {
                let bundle = AXWindowOps.bundleID(for: window)
                guard !bundle.isEmpty, bundle != "com.cameroncohen.relay",
                      let original = AXWindowOps.frame(window) else { continue }
                guard seen.insert(bundle).inserted else { continue }
                defer { XCTAssertTrue(AXWindowOps.setFrame(window, original), "Restore failed for \(bundle)") }
                let group = Array(assigned.prefix(3)) + [window]
                try applyAndCheck(group, plan: .grid, screen: screen)
                try applyAndCheck(group, plan: .companions(.rightHalf), screen: screen)
                print("Verified and restored app: \(bundle)")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 0)
        } else {
            try applyAndCheck(assigned, plan: plan, screen: screen, animated: animated)
        }
    }
    private func applyAndCheck(_ windows: [AXUIElement], plan: WindowLayoutPlanner.Plan, screen: CGRect,
                               animated: Bool = false) throws {
        let initial = try XCTUnwrap(WindowLayoutPlanner.frames(plan: plan,
            minimumSizes: windows.map { AXWindowOps.minimumSize(for: $0) },
            maximumSizes: windows.map { AXWindowOps.maximumSize(for: $0) }, in: screen, gap: ReLaySettings.layoutPadding))
        XCTAssertTrue(LayoutMotion.apply(windows: windows, frames: initial, duration: 0.18, animated: animated,
            screenHeight: NSScreen.screens.first?.frame.height ?? 0, plan: plan, screen: screen))
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let immediate = windows.compactMap { AXWindowOps.frame($0) }
            XCTAssertFalse(zip(immediate, initial).allSatisfy {
                WindowServerList.framesMatch($0.0, $0.1, tolerance: 4)
            }, "Animated layout must move the real windows over time, not just fade an overlay")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        let expected = try XCTUnwrap(WindowLayoutPlanner.frames(plan: plan,
            minimumSizes: windows.map { AXWindowOps.minimumSize(for: $0) },
            maximumSizes: windows.map { AXWindowOps.maximumSize(for: $0) }, in: screen, gap: ReLaySettings.layoutPadding))
        for (window, target) in zip(windows, expected) {
            let actual = try XCTUnwrap(AXWindowOps.frame(window))
            XCTAssertTrue(WindowServerList.framesMatch(actual, target, tolerance: 4),
                          "Frame \(actual) differs from requested cell \(target)")
            XCTAssertTrue(screen.contains(actual))
        }
    }
}
