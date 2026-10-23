import XCTest
import ApplicationServices
@testable import ReLayCore

final class WorkspaceFeatureTests: XCTestCase {
    func testTemplateSelectionPreservesTheRolesUsedByFitFiltering() throws {
        let browser = AXUIElementCreateApplication(10001), editor = AXUIElementCreateApplication(10002), terminal = AXUIElementCreateApplication(10003)
        let captured = [(browser, "browser", WindowRole.browser), (editor, "editor", .editor), (terminal, "terminal", .terminal)].map { element, id, role in
            LayoutWindowItem(id: id, element: element, title: id, appName: id, bundleID: id, appIcon: nil, role: role)
        }
        let items = try XCTUnwrap(LayoutAssignment.selectedItems(assignments: [0: "browser", 1: "editor", 2: "terminal"],
            resolved: [0: browser, 1: editor, 2: terminal], captured: captured, fallback: { _, _, _ in fatalError("Must preserve captured identity") }))
        let template = LayoutTemplate.all.first { $0.id == "coding" }!
        let assignment = LayoutAssignment.autoFill(template: template, windows: items)
        XCTAssertEqual(assignment, [0: "editor", 1: "browser", 2: "terminal"])
        let screen = CGRect(x: 150, y: 38, width: 1770, height: 1117)
        let large = CGSize(width: 5000, height: 5000)
        XCTAssertNotNil(LayoutFitPolicy.frames(template: template, slotIDs: [0, 1, 2],
            minimums: [CGSize(width: 1000, height: 1100), CGSize(width: 600, height: 280), CGSize(width: 600, height: 280)],
            maximums: [large, large, large], screen: screen, gap: 8))
        XCTAssertNil(LayoutFitPolicy.frames(template: template, slotIDs: [0, 1, 2],
            minimums: [CGSize(width: 600, height: 280), CGSize(width: 1000, height: 1100), CGSize(width: 600, height: 280)],
            maximums: [large, large, large], screen: screen, gap: 8))
    }
    func testCancelledOperationCannotClearNewRestore() {
        var gate = WorkspaceOperationGate()
        let old = gate.begin()
        gate.cancel()
        let new = gate.begin()
        XCTAssertFalse(gate.finish(old))
        XCTAssertTrue(gate.owns(new))
        XCTAssertTrue(gate.finish(new))
        XCTAssertNil(gate.current)
    }

    func testSelectionUsesAllFreshWindowsIncludingRepeatedAppSlots() throws {
        let resolved = try XCTUnwrap(WorkspaceSelection.resolve(assignments: [0: "editor", 1: "editor", 2: "new-app"],
            windows: { $0 == "editor" ? ["old-window", "new-window"] : ["new-app-window"] }))
        XCTAssertEqual(resolved, [0: "old-window", 1: "new-window", 2: "new-app-window"])
    }

    func testMissingSecondWindowIsReadinessNotGeometryFailure() {
        let assignments = [0: "editor", 1: "editor"]
        XCTAssertEqual(WorkspaceSelection.shortages(assignments: assignments, available: ["editor": 1]), ["editor": 1])
        XCTAssertEqual(WorkspaceSelection.offer(assignments: assignments, available: ["editor": 1], fits: false), .needsWindows)
        XCTAssertEqual(WorkspaceSelection.offer(assignments: assignments, available: ["editor": 2], fits: false), .doesNotFit)
        XCTAssertFalse(WorkspaceSelection.offer(assignments: assignments, available: ["editor": 2], fits: false).isOffered)
    }

    func testSparseLayoutPreviewUsesTheSameFullWidthPlacement() throws {
        let split = LayoutTemplate.all.first { $0.id == "split" }!
        let frames = try XCTUnwrap(LayoutFitPolicy.frames(template: split, slotIDs: [1],
            minimums: [CGSize(width: 800, height: 280)], maximums: [CGSize(width: 5000, height: 5000)],
            screen: CGRect(x: 150, y: 38, width: 1770, height: 1117), gap: 8))
        XCTAssertEqual(frames, [CGRect(x: 154, y: 42, width: 1762, height: 1109)])
    }

    func testSaveFailureDoesNotClaimOrRetainUnsavedWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LayoutHistoryStore(directory: directory)
        try FileManager.default.removeItem(at: directory)
        try Data("not a directory".utf8).write(to: directory)
        XCTAssertFalse(store.saveSavedLayout(SavedLayout(name: "Unsaved", templateID: "split", slotBundleIDs: [0: "app"])))
        XCTAssertTrue(store.getSavedLayouts().isEmpty)
    }
    func testNamedWorkspaceSurvivesReloadAndUpdateDoesNotDuplicate() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LayoutHistoryStore(directory: directory)
        var saved = SavedLayout(name: "Research", templateID: "split", slotBundleIDs: [0: "browser", 1: "notes"])
        XCTAssertTrue(store.saveSavedLayout(saved))
        saved.name = "Writing"
        XCTAssertTrue(store.saveSavedLayout(saved))
        let loaded = LayoutHistoryStore(directory: directory).getSavedLayouts()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.name, "Writing")
        XCTAssertEqual(loaded.first?.slotBundleIDs, [0: "browser", 1: "notes"])
    }

    func testFitRejectsTwoReadableBrowsersOnNarrowDisplay() {
        let split = LayoutTemplate.all.first { $0.id == "split" }!
        XCTAssertNil(LayoutFitPolicy.frames(template: split, slotIDs: [0, 1],
            minimums: [CGSize(width: 800, height: 280), CGSize(width: 800, height: 280)],
            maximums: [CGSize(width: 5000, height: 5000), CGSize(width: 5000, height: 5000)],
            screen: CGRect(x: 150, y: 38, width: 1352, height: 900), gap: 8))
    }

    func testFitRespectsFixedSettingsWindowAndExpandsNeighbour() throws {
        let split = LayoutTemplate.all.first { $0.id == "split" }!
        let frames = try XCTUnwrap(LayoutFitPolicy.frames(template: split, slotIDs: [0, 1],
            minimums: [CGSize(width: 668, height: 600), CGSize(width: 800, height: 280)],
            maximums: [CGSize(width: 668, height: 600), CGSize(width: 5000, height: 5000)],
            screen: CGRect(x: 150, y: 38, width: 1770, height: 1117), gap: 8))
        XCTAssertEqual(frames[0], CGRect(x: 154, y: 42, width: 668, height: 600))
        XCTAssertEqual(frames[1], CGRect(x: 830, y: 42, width: 1086, height: 1109))
    }

    @MainActor func testRestoreLaunchesMissingAppWaitsAndAppliesOnce() async throws {
        var available = ["browser": ["browser-window"]]
        var launched: [String] = [], applications = 0, waits = 0
        let restorer = WorkspaceRestorer<String>(windows: { available[$0] ?? [] }, launch: { id in
            launched.append(id)
        }, pause: {
            waits += 1
            available["notes"] = ["notes-window"]
        })
        try await restorer.restore(assignments: [0: "browser", 1: "notes"]) { resolved in
            applications += 1
            XCTAssertEqual(resolved, [0: "browser-window", 1: "notes-window"])
            return true
        }
        XCTAssertEqual(launched, ["notes"])
        XCTAssertEqual(waits, 1)
        XCTAssertEqual(applications, 1)
    }

    @MainActor func testRestoreTimeoutDoesNotApplyPartialLayout() async {
        let restorer = WorkspaceRestorer<String>(windows: { _ in [] }, launch: { _ in }, pause: {}, attempts: 2)
        var applied = false
        do {
            try await restorer.restore(assignments: [0: "missing"]) { _ in applied = true; return true }
            XCTFail("Missing windows must not be silently skipped")
        } catch { XCTAssertFalse(applied) }
    }

    @MainActor func testSameAppSlotsReceiveDistinctWindows() async throws {
        let restorer = WorkspaceRestorer<String>(windows: { _ in ["one", "two"] }, launch: { _ in XCTFail("Already running") }, pause: {})
        try await restorer.restore(assignments: [0: "editor", 1: "editor"]) { resolved in
            XCTAssertEqual(resolved, [0: "one", 1: "two"])
            return true
        }
    }

    @MainActor func testLaunchFailureNeverAppliesPartialWorkspace() async {
        enum Failure: Error { case refused }
        var applied = false
        let restorer = WorkspaceRestorer<String>(windows: { $0 == "ready" ? ["one"] : [] },
            launch: { _ in throw Failure.refused }, pause: {})
        do {
            try await restorer.restore(assignments: [0: "ready", 1: "missing"]) { _ in applied = true; return true }
            XCTFail("Launch failure must be reported")
        } catch { XCTAssertFalse(applied) }
    }

    @MainActor func testRejectedFitReportsFailureRatherThanSuccess() async {
        let restorer = WorkspaceRestorer<String>(windows: { _ in ["one"] }, launch: { _ in }, pause: {})
        do {
            try await restorer.restore(assignments: [0: "app"]) { _ in false }
            XCTFail("A rejected fit must not count as a successful restoration")
        } catch { XCTAssertTrue(error is WorkspaceRestoreError) }
    }
}
