import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class LayoutLibraryInteractionTests: XCTestCase {
    @MainActor func testRemovingFirstSameAppBlockRefreshesRemainingWindowLimits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = AXUIElementCreateApplication(90001), second = AXUIElementCreateApplication(90002)
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory),
            windowSource: { _ in [first, second] }, constraintSource: { window in
                (CGSize(width: CFEqual(window, first) ? 600 : 320, height: 280), CGSize(width: 10000, height: 10000))
            })
        library.present()
        defer { library.dismiss() }
        library.selectSavedLayout(SavedLayout(name: "Same app", templateID: "split", slotBundleIDs: [0: "same", 1: "same"], connectedLayout: ConnectedLayout()))
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        let editor = try XCTUnwrap(descendants(try XCTUnwrap(library.window?.contentView)).compactMap { $0 as? ConnectedLayoutEditorView }.first)
        XCTAssertEqual(editor.minimums[1]?.width, 320)
        editor.removeSelectedBlock()
        XCTAssertEqual(editor.minimums[1]?.width, 600, "Remaining slot must now use the first resolved same-app window’s size limits")
    }
    @MainActor func testPendingRestoreFreezesConnectedEditorDraft() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory), launchApp: { _ in
            try await Task.sleep(nanoseconds: 2_000_000_000)
        })
        library.present()
        defer { library.dismiss() }
        library.selectSavedLayout(SavedLayout(name: "Draft", templateID: "split", slotBundleIDs: [0: "example.missing"], connectedLayout: ConnectedLayout()))
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        let content = try XCTUnwrap(library.window?.contentView)
        let editor = try XCTUnwrap(descendants(content).compactMap { $0 as? ConnectedLayoutEditorView }.first)
        let restore = try XCTUnwrap(descendants(content).compactMap { $0 as? NSButton }.first { $0.title == "Restore Workspace" || $0.title == "Apply Layout" })
        let before = library.connectedDraft
        restore.performClick(nil)
        XCTAssertNotNil(library.restoreTask)
        editor.addBlock()
        XCTAssertEqual(library.connectedDraft, before)
        XCTAssertEqual(editor.draft, before)
    }
    func testAppShelfFitsItsViewportWithoutCompressingItems() throws {
        let apps = (0..<3).map { AppInfo(id: "example.\($0)", name: "App \($0)", url: URL(fileURLWithPath: "/tmp/App\($0).app")) }
        let dock = LibraryAppDockView(frame: CGRect(x: 0, y: 0, width: 400, height: 92), apps: apps)
        let scroll = try XCTUnwrap(dock.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(document.frame.height, document.fittingSize.height,
                                    "Item height plus stack padding must fit the app shelf")
        XCTAssertGreaterThanOrEqual(document.frame.width, document.fittingSize.width)
    }

    @MainActor func testEscapeClosesLibraryWhileSearchFieldIsEditing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory))
        library.present()
        defer { library.dismiss() }
        let panel = try XCTUnwrap(library.window)
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 24))
        editor.isFieldEditor = true
        panel.contentView?.addSubview(editor)
        XCTAssertTrue(panel.makeFirstResponder(editor))
        library.handleKeyCode(53)
        XCTAssertFalse(library.isPresented, "Escape must exit without choosing or applying a layout")
        XCTAssertNil(library.restoreTask)
    }

    func testSavedWorkspaceStripKeepsCardsNonoverlapping() throws {
        let saved = SavedLayout(name: "Research", templateID: "split", slotBundleIDs: [0: "example.app"])
        let strip = LayoutTemplateStrip(frame: CGRect(x: 0, y: 0, width: 960, height: 114),
            templates: LayoutTemplate.all, savedLayouts: [saved], selectedID: "split", onSelect: { _ in }, onApplySaved: { _ in })
        let panel = NSPanel(contentRect: strip.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.contentView = strip
        strip.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        let cards = document.subviews.compactMap { $0 as? LayoutTemplateCard }.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(cards.count, LayoutTemplate.all.count + 1)
        for card in cards { XCTAssertFalse(card.frame.isEmpty) }
        for pair in zip(cards, cards.dropFirst()) {
            XCTAssertTrue(pair.0.frame.intersection(pair.1.frame).isEmpty)
        }
    }

    func testLibraryPanelCanReceiveKeyboardInput() throws {
        let panel = try XCTUnwrap(LayoutLibrary.shared.window)
        XCTAssertTrue(panel.canBecomeKey, "Workspace naming and keyboard controls require a key-capable panel")
    }

    func testWorkspaceCardSupportsAccessibilityPress() {
        var selections = 0
        let card = LayoutTemplateCard(templateID: "split", name: "Research", template: nil,
            isSaved: true, isSelected: false, onTap: { selections += 1 })
        XCTAssertTrue(card.accessibilityPerformPress())
        XCTAssertEqual(selections, 1)
    }

    @MainActor func testSelectingSavedWorkspaceDoesNotStartRestore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory))
        let saved = SavedLayout(name: "Research", templateID: "split", slotBundleIDs: [0: "example.missing"])
        library.selectSavedLayout(saved)
        // Selecting a preview must not launch apps or schedule frame writes.
        let startedRestore = library.restoreTask
        startedRestore?.cancel()
        XCTAssertNil(startedRestore)
        XCTAssertEqual(library.selectedSavedID, saved.id)
    }

    @MainActor func testReturnWhileEditingTextDoesNotRestoreWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory))
        library.selectSavedLayout(SavedLayout(name: "Draft", templateID: "split", slotBundleIDs: [0: "example.missing"]))
        let panel = try XCTUnwrap(library.window)
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 24))
        editor.isFieldEditor = true
        panel.contentView?.addSubview(editor)
        XCTAssertTrue(panel.makeFirstResponder(editor))
        library.handleKeyCode(36)
        let startedRestore = library.restoreTask
        startedRestore?.cancel()
        XCTAssertNil(startedRestore, "Return belongs to the active text field, not Apply/Restore")
    }

    @MainActor func testFailedFitReplacesThePreviousPreview() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var minimum = CGSize(width: 200, height: 200)
        let window = AXUIElementCreateApplication(4242)
        let library = LayoutLibrary(history: LayoutHistoryStore(directory: directory),
            windowSource: { _ in [window] },
            constraintSource: { _ in (minimum, CGSize(width: 20000, height: 20000)) })
        library.present()
        defer { library.dismiss() }
        library.selectSavedLayout(SavedLayout(name: "Split", templateID: "split", slotBundleIDs: [0: "example.one"]))
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        func slotHeights() -> [CGFloat] {
            descendants(library.window?.contentView ?? NSView()).compactMap { $0 as? LibrarySlotView }.map(\.frame.height)
        }
        let fitted = slotHeights()
        XCTAssertTrue(fitted.contains { $0 < 50 }, "An empty slot in a fitting layout sits on the shelf, not in the grid")
        minimum = CGSize(width: 100_000, height: 100_000)
        library.assignApp("example.two", toSlot: 1)
        let shown = slotHeights()
        XCTAssertFalse(shown.contains { $0 < 50 }, "A layout that no longer fits must draw the current template, not the last shelf")
        XCTAssertEqual(shown.count, 2)
        let status = descendants(library.window?.contentView ?? NSView()).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(status.contains { $0.localizedCaseInsensitiveContains("cannot fit") })
    }

    func testAssignedSlotCanBeClearedWithoutClosingTheApp() throws {
        var removed = 0
        let info = AppInfo(id: "example.app", name: "Example", url: URL(fileURLWithPath: "/tmp/Example.app"))
        let slot = LibrarySlotView(frame: CGRect(x: 0, y: 0, width: 300, height: 200),
                                   slotID: 0, appInfo: info, onClear: { removed += 1 }, onDrop: { _ in })
        let remove = try XCTUnwrap(slot.subviews.compactMap { $0 as? NSButton }.first)
        remove.performClick(nil)
        XCTAssertFalse(slot.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Example" })
        XCTAssertEqual(removed, 1)
    }
}
