import XCTest
@testable import ReLayCore

final class ConnectedWorkspaceTests: XCTestCase {
    @MainActor func testEmptyCustomLayoutCanBeSavedAndEditingUpdatesSameCard() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LayoutHistoryStore(directory: directory)
        let library = LayoutLibrary(history: store)
        let saved = SavedLayout(name: "Six blocks", templateID: "split", slotBundleIDs: [:], connectedLayout: ConnectedLayout(count: 6),
                                createdAt: Date(timeIntervalSince1970: 123), lastUsedAt: Date(timeIntervalSince1970: 456), usageCount: 9)
        XCTAssertTrue(store.saveSavedLayout(saved))
        library.selectSavedLayout(saved)
        XCTAssertTrue(library.saveCurrentWorkspace(name: "My six-block layout"))
        XCTAssertEqual(store.getSavedLayouts().count, 1)
        XCTAssertEqual(store.getSavedLayouts().first?.id, saved.id)
        XCTAssertEqual(store.getSavedLayouts().first?.connectedLayout?.blockIDs.count, 6)
        XCTAssertEqual(store.getSavedLayouts().first?.createdAt, saved.createdAt)
        XCTAssertEqual(store.getSavedLayouts().first?.lastUsedAt, saved.lastUsedAt)
        XCTAssertEqual(store.getSavedLayouts().first?.usageCount, 9)
        XCTAssertTrue(library.saveCurrentWorkspace(name: "Renamed layout"))
        XCTAssertEqual(store.getSavedLayouts().count, 1)
        XCTAssertEqual(store.getSavedLayouts().first?.name, "Renamed layout")
    }

    func testCustomGeometrySurvivesWorkspaceSaveAndReload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LayoutHistoryStore(directory: directory)
        var layout = ConnectedLayout(count: 2)
        XCTAssertTrue(layout.resize(blockID: 0, edge: .right, to: CGPoint(x: 700, y: 300),
                                    in: CGRect(x: 0, y: 0, width: 1000, height: 600)))
        let saved = SavedLayout(name: "Custom desk", templateID: "split", slotBundleIDs: [0: "browser", 1: "notes"], connectedLayout: layout)
        XCTAssertTrue(store.saveSavedLayout(saved))
        let reloaded = try XCTUnwrap(LayoutHistoryStore(directory: directory).getSavedLayouts().first)
        XCTAssertEqual(reloaded.connectedLayout, layout)
        XCTAssertEqual(reloaded.slotBundleIDs, [0: "browser", 1: "notes"])
    }

    func testLegacyWorkspaceWithoutGeometryStillDecodes() throws {
        let legacy = SavedLayout(name: "Legacy", templateID: "split", slotBundleIDs: [0: "browser"])
        let encoded = try JSONEncoder().encode(legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "connectedLayout")
        let decoded = try JSONDecoder().decode(SavedLayout.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.connectedLayout)
        XCTAssertEqual(decoded.name, "Legacy")
        XCTAssertEqual(decoded.templateID, "split")
    }
}
