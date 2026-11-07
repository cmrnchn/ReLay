import XCTest
@testable import ReLayCore

final class AppLibraryRefreshTests: XCTestCase {
    func testRefreshRetainsPreviouslyIndexedInstalledApps() throws {
        let store = AppLibraryStore.shared
        let before = Set(store.allApps.map(\.id))
        try XCTSkipIf(before.isEmpty, "No installed apps available")
        store.refresh()
        XCTAssertTrue(before.isSubset(of: Set(store.allApps.map(\.id))),
                      "Refreshing the shelf must not discard apps that remain installed")
        XCTAssertTrue(store.allApps.allSatisfy { store.app(bundleID: $0.id) == $0 })
    }
}
