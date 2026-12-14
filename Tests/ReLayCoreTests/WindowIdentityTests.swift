import XCTest
@testable import ReLayCore

final class WindowIdentityTests: XCTestCase {
    private let accessibility = CGRect(x: 170, y: 42, width: 1746, height: 1100)
    private let server = CGRect(x: 1047, y: 42, width: 869, height: 1100)
    private let thumbnail = CGRect(x: 16, y: 726, width: 135, height: 145)
    private let screen = CGRect(x: 0, y: 38, width: 1920, height: 1107)

    func testSharedEdgeBindsTheNarrowServerWindowAndRejectsTheThumbnail() {
        XCTAssertTrue(WindowServerList.framesShareIdentity(accessibility, server))
        XCTAssertFalse(WindowServerList.framesShareIdentity(accessibility, thumbnail))
        XCTAssertFalse(WindowServerList.framesMatch(accessibility, server, tolerance: 24))
        XCTAssertEqual(WindowServerList.occupancyFrame(accessibility: accessibility, server: server), server)
    }

    func testAbuttingTilesAreNotTheSameWindow() {
        let left = CGRect(x: 0, y: 42, width: 960, height: 1100)
        let right = CGRect(x: 960, y: 42, width: 960, height: 1100)
        let below = CGRect(x: 0, y: 1142, width: 1920, height: 500)
        XCTAssertFalse(WindowServerList.framesShareIdentity(left, right))
        XCTAssertFalse(WindowServerList.framesShareIdentity(left, below))
    }

    func testServerDisagreementFailsTheCommittedWrite() {
        XCTAssertFalse(WindowServerList.serverWriteLanded(
            requested: accessibility, accessibility: accessibility, server: server))
        XCTAssertTrue(WindowServerList.serverWriteLanded(
            requested: server, accessibility: server, server: server.offsetBy(dx: 8, dy: 0)))
        XCTAssertTrue(WindowServerList.serverWriteLanded(
            requested: server, accessibility: server, server: server.offsetBy(dx: 40, dy: 0)),
            "A same-size shadow inset still counts as landed")
        XCTAssertFalse(WindowServerList.serverWriteLanded(
            requested: server, accessibility: server, server: server.offsetBy(dx: 400, dy: 0)))
        XCTAssertTrue(WindowServerList.serverWriteLanded(
            requested: accessibility, accessibility: accessibility, server: nil))
        XCTAssertFalse(WindowServerList.serverWriteLanded(
            requested: accessibility, accessibility: server, server: accessibility))
    }

    func testBestEntryPrefersTheSharedEdgePanelOverTheThumbnail() {
        let entries = [
            WindowServerList.Entry(pid: 7, bounds: thumbnail, layer: 0, alpha: 1, id: 202),
            WindowServerList.Entry(pid: 7, bounds: server, layer: 0, alpha: 1, id: 246),
            WindowServerList.Entry(pid: 8, bounds: accessibility, layer: 0, alpha: 1, id: 310),
        ]
        XCTAssertEqual(WindowServerList.bestEntry(matching: accessibility, pid: 7, in: entries)?.id, 246)
        XCTAssertEqual(WindowServerList.zOrder(of: accessibility, pid: 7, in: entries), 1)
        XCTAssertNil(WindowServerList.zOrder(of: accessibility, pid: 7, in: [entries[0]]))
    }

    func testSnappedReservationKeepsThePanelAndDropsTheThumbnail() {
        let entries = [
            WindowServerList.Entry(pid: 7, bounds: thumbnail, layer: 0, alpha: 1, id: 202),
            WindowServerList.Entry(pid: 7, bounds: server, layer: 3, alpha: 1, id: 246),
            WindowServerList.Entry(pid: 7, bounds: CGRect(x: 4000, y: 42, width: 800, height: 600), layer: 3, alpha: 1, id: 240),
        ]
        let reserved = SnappedWindows.reservedFrames(
            entries: entries, ids: [202, 246, 240], excluding: [], screen: screen)
        XCTAssertEqual(reserved, [server])
        XCTAssertTrue(SnappedWindows.reservedFrames(
            entries: entries, ids: [246], excluding: [246], screen: screen).isEmpty)
    }

    func testElevatedPanelOccupiesLayoutAndThumbnailDoesNot() {
        XCTAssertTrue(WindowEligibility.isServerPanel(bounds: CGRect(x: 600, y: 200, width: 800, height: 800), layer: 3))
        XCTAssertFalse(WindowEligibility.occupiesLayout(
            layer: 3, bounds: CGRect(x: 600, y: 200, width: 800, height: 800), on: screen))
        XCTAssertFalse(WindowEligibility.isServerPanel(bounds: thumbnail, layer: 0))
        XCTAssertFalse(WindowEligibility.isServerPanel(bounds: thumbnail, layer: 3))
        XCTAssertFalse(WindowEligibility.occupiesLayout(layer: 0, bounds: thumbnail, on: screen))
    }

    func testLargeUnclassifiedWindowIsNotCachedAsAbsent() {
        let panel = CGRect(x: 100, y: 100, width: 800, height: 600)
        XCTAssertEqual(FloatingWindowCollector.retryAfterClassification(
            floating: false, document: false, serverBounds: panel, now: 10), 10.5)
        XCTAssertNil(FloatingWindowCollector.retryAfterClassification(
            floating: true, document: false, serverBounds: panel, now: 10))
        XCTAssertNil(FloatingWindowCollector.retryAfterClassification(
            floating: false, document: false, serverBounds: thumbnail, now: 10))
    }

    func testDisagreedPanelStillRepresentsTheSameDocument() {
        XCTAssertTrue(FloatingWindowCollector.representsDocument(serverBounds: server, nativeBounds: accessibility))
        XCTAssertFalse(FloatingWindowCollector.representsDocument(serverBounds: thumbnail, nativeBounds: accessibility))
    }
}
