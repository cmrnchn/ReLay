import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class LayoutLibrarySaveRestoreLiveTests: XCTestCase {
    @MainActor func testNativeSaveSheetReloadAndRestoreButtons() async throws {
        try await exerciseSaveAndRestore(custom: false)
    }

    @MainActor func testCustomGeometrySurvivesNativeSaveAndMissingAppRestore() async throws {
        try await exerciseSaveAndRestore(custom: true)
    }

    // Catches dropped custom geometry in persistence or a restore that silently
    // substitutes the preset's 50/50 split for the saved 65/35 arrangement.
    @MainActor private func exerciseSaveAndRestore(custom: Bool) async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_LIBRARY_UI_LIVE"] == "1", "Opt-in native Library UI flow")
        try XCTSkipUnless(AXIsProcessTrusted(), "Accessibility required")
        let bundleID = "com.relay.library-validation"
        let app = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                               "Launch the disposable ReLay Library Test app first")
        // Stage Manager may leave the fixture in a background group after other
        // tests activate their own panels. Establish the fixture before AX reads.
        app.activate(options: [])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("relay-library-ui-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LayoutHistoryStore(directory: directory)
        let library = LayoutLibrary(history: store)
        defer { library.dismiss() }
        func descendants(_ root: NSView) -> [NSView] { root.subviews.flatMap { [$0] + descendants($0) } }
        func wait(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<400 {
                if condition() { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return condition()
        }
        func windows() -> [AXUIElement] {
            guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(running.processIdentifier), kAXWindowsAttribute as CFString, &value)
            return (value as? [AXUIElement] ?? []).filter { AXWindowOps.isStandardWindow($0) }
        }
        let ready = await wait { windows().count == 4 }
        XCTAssertTrue(ready)
        let trigger = try XCTUnwrap(windows().first)
        library.present(triggerWindow: trigger)
        XCTAssertTrue(library.window?.canBecomeKey == true)
        var geometry = ConnectedLayout(count: 2)
        XCTAssertTrue(geometry.resize(blockID: 0, edge: .right, to: CGPoint(x: 650, y: 0),
                                      in: CGRect(x: 0, y: 0, width: 1000, height: 800)))
        library.selectSavedLayout(SavedLayout(name: "Draft", templateID: "split", slotBundleIDs: [0: bundleID, 1: bundleID],
                                             connectedLayout: custom ? geometry : nil))
        XCTAssertNil(library.restoreTask)
        library.promptSaveCurrentFromMenu()
        let panel = try XCTUnwrap(library.window)
        let sheet = try XCTUnwrap(panel.attachedSheet)
        let controls = descendants(try XCTUnwrap(sheet.contentView))
        let field = try XCTUnwrap(controls.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        field.stringValue = "Library validation workspace"
        let save = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "Save" })
        save.performClick(nil)
        let saved = await wait { store.getSavedLayouts().count == 1 && panel.attachedSheet == nil }
        XCTAssertTrue(saved, "Save sheet must persist before confirming success")
        let reloaded = LayoutHistoryStore(directory: directory)
        let workspace = try XCTUnwrap(reloaded.getSavedLayouts().first)
        XCTAssertEqual(workspace.name, "Library validation workspace")
        XCTAssertEqual(workspace.slotBundleIDs, [0: bundleID, 1: bundleID])
        XCTAssertEqual(workspace.connectedLayout, custom ? geometry : nil)
        let savedStatus = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue.contains("Saved “Library validation workspace”") }
        XCTAssertTrue(savedStatus)
        library.dismiss()
        let hidden = await wait { panel.isVisible == false }
        XCTAssertTrue(hidden)

        // Relaunch through the real Restore action, not a test-specific launcher.
        app.terminate()
        let stopped = await wait { app.isTerminated }
        XCTAssertTrue(stopped)
        let reopened = LayoutLibrary(history: reloaded)
        defer { reopened.dismiss() }
        reopened.present()
        let content = try XCTUnwrap(reopened.window?.contentView)
        let card = try XCTUnwrap(descendants(content).compactMap { $0 as? LayoutTemplateCard }
            .first { $0.savedID == workspace.id })
        XCTAssertTrue(card.accessibilityPerformPress())
        XCTAssertNil(reopened.restoreTask, "Preview must not launch apps")
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty)
        let restore = try XCTUnwrap(descendants(content).compactMap { $0 as? NSButton }
            .first { $0.title == "Check & Restore" || $0.title == "Restore Workspace" })
        restore.performClick(nil)
        let restored = await wait { !reopened.isPresented && reopened.restoreTask == nil }
        XCTAssertTrue(restored, "Restore button must complete the missing-app workspace")
        XCTAssertEqual(reloaded.getSavedLayouts().first?.usageCount, 1)
        let frames = windows().compactMap { AXWindowOps.frame($0) }
        XCTAssertEqual(frames.count, 4)
        let placed = Array(frames.prefix(2))
        guard placed.count == 2 else { XCTFail("Restored windows are missing"); return }
        XCTAssertTrue(placed[0].intersection(placed[1]).isEmpty,
                      "The two resolved windows must occupy separate slots")
        if custom {
            let ordered = placed.sorted { $0.minX < $1.minX }
            let totalWidth = ordered[1].maxX - ordered[0].minX
            XCTAssertEqual(ordered[0].width / totalWidth, 0.65, accuracy: 0.03,
                           "Restore must honor custom proportions instead of the preset split")
        }
        print("LIBRARY_UI_FLOW_VERIFIED custom=\(custom) saveSheet=true persistedName=true previewOnly=true missingAppLaunch=true restoreButton=true")
    }
}
