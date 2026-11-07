import XCTest
@testable import ReLayCore

final class LayoutReadSnapshotTests: XCTestCase {
    func testOneRefreshReadsEachAppWindowAndDisplayOnlyOnce() {
        var appReads = 0, constraintReads = 0, screenReads = 0
        let snapshot = LayoutReadSnapshot<String>(windows: { _ in appReads += 1; return ["window"] },
            constraints: { _ in constraintReads += 1; return (CGSize(width: 320, height: 280), CGSize(width: 1000, height: 900)) },
            sameWindow: ==, screen: { screenReads += 1; return CGRect(x: 0, y: 0, width: 1000, height: 900) })
        for _ in 0..<12 {
            XCTAssertEqual(snapshot.windows(for: "browser"), ["window"])
            XCTAssertEqual(snapshot.constraints(for: "window").0.width, 320)
            XCTAssertEqual(snapshot.screen().width, 1000)
        }
        XCTAssertEqual(appReads, 1)
        XCTAssertEqual(constraintReads, 1)
        XCTAssertEqual(screenReads, 1)
    }

    func testNewRefreshDoesNotKeepStaleWindowLists() {
        var windows = ["old"]
        func make() -> LayoutReadSnapshot<String> {
            LayoutReadSnapshot(windows: { _ in windows }, constraints: { _ in (.zero, CGSize(width: 1000, height: 900)) },
                               sameWindow: ==, screen: { .zero })
        }
        let first = make()
        XCTAssertEqual(first.windows(for: "app"), ["old"])
        windows = ["new"]
        XCTAssertEqual(make().windows(for: "app"), ["new"])
    }
}
