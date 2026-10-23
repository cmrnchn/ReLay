import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class WorkspaceRestoreLiveTests: XCTestCase {
    @MainActor func testMissingAppLaunchesThroughWorkspaceAndRestoresDistinctWindows() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_WORKSPACE_LIVE"] == "1", "Opt-in isolated app-launch test")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required")
        let multipleDisplays = ProcessInfo.processInfo.environment["RELAY_MULTI_DISPLAY_LIVE"] == "1"
        if multipleDisplays { try XCTSkipUnless(NSScreen.screens.count >= 2, "Reconnect the extended display") }
        let executable = try XCTUnwrap(ProcessInfo.processInfo.environment["RELAY_GRID_FIXTURE_EXECUTABLE"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("relay-workspace-\(UUID().uuidString)")
        let bundle = directory.appendingPathComponent("WorkspaceFixture.app")
        let contents = bundle.appendingPathComponent("Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        let bundleID = "com.relay.workspacefixture.\(UUID().uuidString.lowercased())"
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: executable, toPath: macOS.appendingPathComponent("WorkspaceFixture").path)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleExecutable": "WorkspaceFixture",
            "CFBundleName": "ReLay Workspace Fixture", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        defer {
            LayoutMotion.cancelAnimations()
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() }
            try? FileManager.default.removeItem(at: directory)
        }
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty)
        var launches = 0
        let restorer = WorkspaceRestorer<AXUIElement>(windows: { _ in
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &ref)
            return (ref as? [AXUIElement] ?? []).filter { AXWindowOps.isStandardWindow($0) }
        }, launch: { id in
            launches += 1
            try await WorkspaceApplicationLauncher.launch(bundleID: id, applicationURL: bundle)
        }, attempts: 300)
        let store = LayoutHistoryStore(directory: directory.appendingPathComponent("workspace-store"))
        let saved = SavedLayout(name: "Display restore fixture", templateID: "split", slotBundleIDs: [0: bundleID, 1: bundleID])
        XCTAssertTrue(store.saveSavedLayout(saved))
        let reloaded = try XCTUnwrap(LayoutHistoryStore(directory: directory.appendingPathComponent("workspace-store")).getSavedLayouts().first)
        XCTAssertEqual(reloaded.name, "Display restore fixture")
        let template = try XCTUnwrap(LayoutTemplate.all.first { $0.id == "split" })
        let destinations = multipleDisplays ? NSScreen.screens : [NSScreen.main ?? NSScreen.screens[0]]
        let primaryHeight = NSScreen.screens[0].frame.height
        for (index, destination) in destinations.enumerated() {
        let screen = UsableScreenGeometry.frame(for: destination, primaryHeight: primaryHeight)
        try await restorer.restore(assignments: reloaded.slotBundleIDs) { resolved in
            let windows = try [0, 1].map { try XCTUnwrap(resolved[$0]) }
            XCTAssertFalse(CFEqual(windows[0], windows[1]))
            let frames = try XCTUnwrap(LayoutFitPolicy.frames(template: template, slotIDs: [0, 1],
                minimums: windows.map { AXWindowOps.minimumSize(for: $0) }, maximums: windows.map { AXWindowOps.maximumSize(for: $0) },
                screen: screen, gap: ReLaySettings.layoutPadding))
            guard LayoutMotion.apply(windows: windows, frames: frames, duration: 0.24, animated: false,
                screenHeight: 0, screen: screen) else { return false }
            for (window, target) in zip(windows, frames) {
                XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(window)), target, tolerance: 3))
            }
            return true
        }
        print("WORKSPACE_RESTORED display=\(index) name=\(destination.localizedName) usable=\(screen) appLaunches=\(launches)")
        }
        XCTAssertEqual(launches, 1)
    }
}
