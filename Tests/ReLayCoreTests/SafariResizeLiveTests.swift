import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class SafariResizeLiveTests: XCTestCase {
    func testSafariLocalResponsivePageReflowsDuringNativeAnimation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_SAFARI_LIVE"] == "1", "Opt-in local Safari fixture")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required")
        let safari = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first)
        safari.activate(options: [.activateIgnoringOtherApps])
        let app = AXUIElementCreateApplication(safari.processIdentifier)
        var window: AXUIElement?
        let deadline = Date().addingTimeInterval(30)
        repeat {
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref)
            window = (ref as? [AXUIElement] ?? []).first { AXWindowOps.title($0).hasPrefix("ReLayResizeFixture|") }
            if window == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        } while window == nil && Date() < deadline
        let targetWindow = try XCTUnwrap(window, "Open Tests/Fixtures/SafariResponsive.html in Safari first")
        let original = try XCTUnwrap(AXWindowOps.frame(targetWindow))
        defer { LayoutMotion.cancelAnimations(); XCTAssertTrue(AXWindowOps.setFrame(targetWindow, original)) }
        let screen = WindowRuntime.usableScreen(containing: original)
        let wide = CGRect(x: screen.minX + 4, y: screen.minY + 4, width: 1100, height: 700)
        XCTAssertTrue(AXWindowOps.setFrame(targetWindow, wide))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        func metrics() -> [Double] {
            AXWindowOps.title(targetWindow).split(separator: "|").dropFirst().prefix(3)
                .compactMap { Double($0.prefix { $0.isNumber || $0 == "." }) }
        }
        let before = metrics()
        XCTAssertEqual(before.count, 3)
        let target = CGRect(x: screen.minX + 4, y: screen.minY + 4,
            width: max(800, AXWindowOps.minimumSize(for: targetWindow).width), height: 700)
        XCTAssertTrue(LayoutMotion.apply(windows: [targetWindow], frames: [target], duration: 0.24,
            animated: true, screenHeight: 0, screen: screen))
        let settledDeadline = Date().addingTimeInterval(15)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let current = metrics()
            if current.count == 3, abs(current[0] - target.width) <= 3,
               let frame = AXWindowOps.frame(targetWindow),
               WindowServerList.framesMatch(frame, target, tolerance: 3) { break }
        } while Date() < settledDeadline
        let actual = try XCTUnwrap(AXWindowOps.frame(targetWindow))
        print("Safari requested=\(target) actual=\(actual) metrics=\(metrics())")
        XCTAssertTrue(WindowServerList.framesMatch(actual, target, tolerance: 3))
        let after = metrics()
        guard before.count == 3, after.count == 3 else { return XCTFail("Missing fixture viewport metrics") }
        XCTAssertEqual(after[0], actual.width, accuracy: 3)
        XCTAssertLessThanOrEqual(after[1], after[0] + 1)
        XCTAssertGreaterThan(after[2], before[2])
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { XCTAssertGreaterThanOrEqual(after[2] - before[2], 2) }
        print("Safari local fixture viewport=\(after[0]) document=\(after[1]) nativeResizeEvents=\(after[2] - before[2])")
    }
}
