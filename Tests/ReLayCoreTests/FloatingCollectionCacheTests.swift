import XCTest
@testable import ReLayCore

final class FloatingCollectionCacheTests: XCTestCase {
    func testStageThumbnailIsNotAnActiveDocumentEvenAboveSizeFloor() {
        XCTAssertFalse(FloatingWindowCollector.representsDocument(
            serverBounds: CGRect(x: 0, y: 100, width: 400, height: 300),
            nativeBounds: CGRect(x: 300, y: 100, width: 1000, height: 800)))
        XCTAssertFalse(FloatingWindowCollector.representsDocument(
            serverBounds: CGRect(x: 0, y: 100, width: 400, height: 300), nativeBounds: nil))
    }
    func testMatchingResizedDocumentRemainsEligible() {
        let frame = CGRect(x: 200, y: 100, width: 400, height: 300)
        XCTAssertTrue(FloatingWindowCollector.representsDocument(serverBounds: frame, nativeBounds: frame))
    }
    func testStableClassifiedWindowDoesNotCausePeriodicAccessibilityRescans() {
        XCTAssertFalse(FloatingWindowCollector.needsRefresh(cachedLayer: 3, layer: 3, retryAfter: nil, now: 100))
    }
    func testLayerChangesInvalidateClassification() {
        XCTAssertTrue(FloatingWindowCollector.needsRefresh(cachedLayer: 0, layer: 3, retryAfter: nil, now: 1))
    }
    func testUnresolvedWindowRetriesAfterBoundedBackoff() {
        XCTAssertFalse(FloatingWindowCollector.needsRefresh(cachedLayer: 0, layer: 0, retryAfter: 10, now: 9))
        XCTAssertTrue(FloatingWindowCollector.needsRefresh(cachedLayer: 0, layer: 0, retryAfter: 10, now: 10))
    }
}
