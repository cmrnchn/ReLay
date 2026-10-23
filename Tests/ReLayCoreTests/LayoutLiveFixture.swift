import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

func withLayoutFixture(_ body: ([AXUIElement]) throws -> Void) throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_LIVE_SMOKE"] == "1", "Opt-in isolated live test")
    try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility not granted to test runner")
    let executable = try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_GRID_FIXTURE_EXECUTABLE"])
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.environment = ProcessInfo.processInfo.environment
    try process.run()
    NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(options: [.activateIgnoringOtherApps])
    defer { LayoutMotion.cancelAnimations(); process.terminate(); process.waitUntilExit() }
    let app = AXUIElementCreateApplication(process.processIdentifier)
    var windows: [AXUIElement] = []
    let deadline = Date().addingTimeInterval(30)
    repeat {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success {
            windows = (ref as? [AXUIElement] ?? []).filter { AXWindowOps.isStandardWindow($0) }
        }
    } while windows.count < 4 && Date() < deadline
    guard windows.count == 4 else { XCTFail("Fixture did not expose four windows"); return }
    try body(windows)
}
