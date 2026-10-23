import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class BrowserReflowLiveTests: XCTestCase {
    func testRealAnimatedResizeReflowsWebContentWithoutHorizontalOverflow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_LIVE_SMOKE"] == "1", "Opt-in live fixture test")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility not granted to test runner")
        let executable = try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_BROWSER_FIXTURE_EXECUTABLE"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("relay-reflow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let report = directory.appendingPathComponent("report.json")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.environment = ProcessInfo.processInfo.environment
        process.environment?["RELAY_REFLOW_REPORT"] = report.path
        try process.run()
        NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(options: [.activateIgnoringOtherApps])
        defer { LayoutMotion.cancelAnimations(); process.terminate(); process.waitUntilExit(); try? FileManager.default.removeItem(at: directory) }
        func wait(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return condition()
        }
        enum FixtureFailure: Error { case validation(String) }
        func require(_ condition: Bool, _ message: String) throws {
            guard condition else { XCTFail(message); throw FixtureFailure.validation(message) }
        }
        try require(wait(timeout: 30) { FileManager.default.fileExists(atPath: report.path) }, "WebKit did not produce its initial layout report")
        let app = AXUIElementCreateApplication(process.processIdentifier)
        var ref: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref), .success)
        let window = try XCTUnwrap((ref as? [AXUIElement])?.first { AXWindowOps.isStandardWindow($0) })
        // WebKit's report and its out-of-process AX tree become ready separately.
        var minimum = AXWindowOps.minimumSize(for: window)
        try require(wait { minimum = AXWindowOps.minimumSize(for: window); return minimum.width >= 800 },
                    "Embedded WebKit accessibility geometry never became available")
        let initialData = try Data(contentsOf: report)
        let initial = try XCTUnwrap(JSONSerialization.jsonObject(with: initialData) as? [String: Double])
        let initialResizeCount = initial["resizeCount"] ?? 0
        let screen = WindowRuntime.mainUsableScreen()
        let target = CGRect(x: screen.maxX - minimum.width - 4, y: screen.minY + 4, width: minimum.width, height: 600)
        try require(screen.contains(target), "The current display cannot contain the browser fixture target")
        try require(LayoutMotion.apply(windows: [window], frames: [target], duration: 0.24, animated: true,
            screenHeight: NSScreen.screens.first?.frame.height ?? 0, screen: screen), "Browser resize was rejected")
        try require(wait {
            guard let actual = AXWindowOps.frame(window) else { return false }
            return WindowServerList.framesMatch(actual, target, tolerance: 3)
        }, "Browser frame never reached the requested size")
        try require(wait {
            guard let data = try? Data(contentsOf: report),
                  let metrics = (try? JSONSerialization.jsonObject(with: data)) as? [String: Double],
                  let width = metrics["width"] else { return false }
            return abs(width - target.width) <= 1 && (metrics["resizeCount"] ?? 0) > initialResizeCount
        }, "Web content did not acknowledge the new native viewport")
        let data = try Data(contentsOf: report)
        let metrics = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Double])
        let width = try XCTUnwrap(metrics["width"]), scrollWidth = try XCTUnwrap(metrics["scrollWidth"])
        try require(width >= 799 && scrollWidth <= width + 1, "Responsive content overflowed the resized viewport")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require((metrics["resizeCount"] ?? 0) - initialResizeCount >= 2,
                        "Web content did not receive intermediate native resize events")
        }
        print("WebKit reflow verified: viewport=\(width), document=\(scrollWidth), resize events=\(metrics["resizeCount"] ?? 0)")
    }
}
