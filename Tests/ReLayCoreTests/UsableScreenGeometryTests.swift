import XCTest
@testable import ReLayCore
final class UsableScreenGeometryTests: XCTestCase {
    func testSecondaryDisplayReservesNativeTopInsetWithoutLosingBottomSpace() {
        let external = CGRect(x: 1710, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(UsableScreenGeometry.frame(display: external, visible: external,
            stageEnabled: false, recentAppsVisible: false, stripOnRight: false, topInset: 30),
            CGRect(x: 1710, y: 30, width: 1920, height: 1050))
    }

    func testNativeTopInsetDoesNotDoubleApplyExistingMenuOrDockExclusions() {
        XCTAssertEqual(UsableScreenGeometry.frame(display: display, visible: dockAndMenuExcluded,
            stageEnabled: false, recentAppsVisible: false, stripOnRight: false, topInset: 30), dockAndMenuExcluded)
    }
    func testRenderedThumbnailEdgeLeavesOnlyFourPointsBeforeLayoutPadding() {
        XCTAssertEqual(UsableScreenGeometry.measuredStripWidth(
            display: CGRect(x: 0, y: 0, width: 1920, height: 1243),
            strip: CGRect(x: 15, y: 300, width: 131, height: 152), onRight: false), 150)
    }
    func testOffscreenStageStripDoesNotConsumeUsableSpace() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1200)
        XCTAssertEqual(UsableScreenGeometry.measuredStripWidth(display: display,
            strip: CGRect(x: -170, y: 100, width: 160, height: 900), onRight: false), 0)
        XCTAssertEqual(UsableScreenGeometry.measuredStripWidth(display: display,
            strip: CGRect(x: 0, y: 100, width: 140, height: 900), onRight: false), 144)
        XCTAssertEqual(UsableScreenGeometry.measuredStripWidth(display: display,
            strip: CGRect(x: 1780, y: 100, width: 140, height: 900), onRight: true), 144)
    }
    let display = CGRect(x: 0, y: 0, width: 1920, height: 1243)
    let dockAndMenuExcluded = CGRect(x: 0, y: 38, width: 1920, height: 1117)
    func testDockAndMenuRemainExcludedWithStageManagerOff() {
        XCTAssertEqual(UsableScreenGeometry.frame(display: display, visible: dockAndMenuExcluded,
            stageEnabled: false, recentAppsVisible: true, stripOnRight: false), dockAndMenuExcluded)
    }
    func testVisibleStageStripIsReservedOnBothSides() {
        XCTAssertEqual(UsableScreenGeometry.frame(display: display, visible: dockAndMenuExcluded,
            stageEnabled: true, recentAppsVisible: true, stripOnRight: false), CGRect(x: 160, y: 38, width: 1760, height: 1117))
        XCTAssertEqual(UsableScreenGeometry.frame(display: display, visible: dockAndMenuExcluded,
            stageEnabled: true, recentAppsVisible: true, stripOnRight: true), CGRect(x: 0, y: 38, width: 1760, height: 1117))
    }
    func testHiddenStageStripDoesNotWasteScreenSpace() {
        XCTAssertEqual(UsableScreenGeometry.frame(display: display, visible: dockAndMenuExcluded,
            stageEnabled: true, recentAppsVisible: false, stripOnRight: false), dockAndMenuExcluded)
    }
    func testInsetsAreNotAppliedTwiceAndWorkOnSecondDisplay() {
        let d = CGRect(x: -1920, y: 0, width: 1920, height: 1243)
        let v = CGRect(x: -1720, y: 38, width: 1720, height: 1117)
        XCTAssertEqual(UsableScreenGeometry.frame(display: d, visible: v,
            stageEnabled: true, recentAppsVisible: true, stripOnRight: false), v)
    }
}
