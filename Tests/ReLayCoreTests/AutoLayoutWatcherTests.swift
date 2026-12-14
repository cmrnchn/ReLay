import XCTest
import ApplicationServices
@testable import ReLayCore

final class AutoLayoutWatcherTests: XCTestCase {
    func testTransientAdditionDoesNotLosePendingClosure() {
        let a = entry(1, x: 0), b = entry(2, x: 600), c = entry(3, x: 1200)
        var snapshot = [a, b, c]
        var transientEligible = true
        let watcher = configured { snapshot }
        watcher.eligibilityProvider = { $0.id != 4 || transientEligible }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [a, c, entry(4, x: 500)]
        watcher.tick(at: now)
        transientEligible = false
        snapshot = [a, c]
        watcher.tick(at: now.addingTimeInterval(0.1))
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 1)
    }

    func testConfirmedClosureDoesNotMarkOtherHiddenWindowForRestore() {
        let a = entry(1, x: 0), b = entry(2, x: 600), c = entry(3, x: 1200)
        var snapshot = [a, b, c]
        let watcher = configured { snapshot }
        watcher.liveWindowCountProvider = { $0 == c.pid ? 1 : 0 }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [a]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 0, "The last window stays where it is")
        snapshot = [a, c]
        watcher.tick(at: now.addingTimeInterval(2))
        watcher.tick(at: now.addingTimeInterval(2.8))
        XCTAssertEqual(applies, 0, "Hidden stage returning is not a Dock restore")
    }

    func testRestoreMakesRoomEvenWhenSurvivorWasAlreadyFullscreen() {
        let gap = ReLaySettings.layoutPadding
        let a = AutoLayoutWatcher.Entry(id: 1, pid: 900001,
            axBounds: CGRect(x: 0, y: 0, width: 1800, height: 1200).insetBy(dx: gap / 2, dy: gap / 2))
        let b = entry(2, x: 900)
        var snapshot = [a, b]
        let watcher = configured { snapshot }
        watcher.liveWindowCountProvider = { _ in 0 }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [a]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 0)
        snapshot = [a, b]
        watcher.tick(at: now.addingTimeInterval(2))
        watcher.tick(at: now.addingTimeInterval(2.8))
        XCTAssertEqual(applies, 1)
    }
    private func configured(_ read: @escaping () -> [AutoLayoutWatcher.Entry]) -> AutoLayoutWatcher {
        let watcher = AutoLayoutWatcher()
        watcher.snapshotProvider = read
        watcher.eligibilityProvider = { _ in true }
        watcher.screenProvider = { _ in CGRect(x: 0, y: 0, width: 1800, height: 1200) }
        watcher.resolutionProvider = { entries, _ in
            .init(windows: entries.map { .init(entry: $0, window: AXUIElementCreateApplication($0.pid)) }, unresolvedIDs: [])
        }
        return watcher
    }

    private func entry(_ id: UInt32, x: CGFloat, y: CGFloat = 0) -> AutoLayoutWatcher.Entry {
        .init(id: id, pid: pid_t(900000 + id), axBounds: CGRect(x: x, y: y, width: 580, height: 580))
    }

    func testClosingWindowFillsSpaceWithoutSwappingSurvivors() {
        let left = entry(1, x: 0), middle = entry(2, x: 600), right = entry(3, x: 1200)
        var snapshot = [right, middle, left] // z-order must not become tile order
        let watcher = configured { snapshot }
        var result: [pid_t: CGRect] = [:]
        watcher.start { windows, frames, _ in
            for (window, frame) in zip(windows, frames) {
                var pid: pid_t = 0
                AXUIElementGetPid(window, &pid)
                result[pid] = frame
            }
        }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [left, right]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(result.count, 2)
        if let l = result[left.pid], let r = result[right.pid] {
            XCTAssertLessThan(l.midX, r.midX)
            XCTAssertGreaterThan(l.width, 800)
        }
    }

    func testClosingGridCornerKeepsTheOtherThreeInTheirRelativePositions() {
        let tl = entry(1, x: 0, y: 0), tr = entry(2, x: 900, y: 0)
        let bl = entry(3, x: 0, y: 600), br = entry(4, x: 900, y: 600)
        var snapshot = [br, tl, bl, tr]
        let watcher = configured { snapshot }
        var result: [pid_t: CGRect] = [:]
        watcher.start { windows, frames, _ in
            for (window, frame) in zip(windows, frames) {
                var pid: pid_t = 0; AXUIElementGetPid(window, &pid); result[pid] = frame
            }
        }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [bl, tr, tl]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(result.count, 3)
        if let a = result[tl.pid], let b = result[tr.pid], let c = result[bl.pid] {
            XCTAssertLessThan(a.midX, b.midX)
            XCTAssertLessThan(c.midX, b.midX)
            XCTAssertLessThan(a.midY, c.midY, "Left column must stay top/bottom, not become thirds")
            XCTAssertGreaterThan(b.height, 1100)
        }
    }

    func testStageGroupReplacementAndReturnDoNotRetile() {
        let first = [entry(1, x: 0), entry(2, x: 900)]
        var snapshot = first
        let watcher = configured { snapshot }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [entry(3, x: 0), entry(4, x: 900)]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        snapshot = first
        watcher.tick(at: now.addingTimeInterval(2))
        watcher.tick(at: now.addingTimeInterval(2.8))
        XCTAssertEqual(applies, 0, "Changing stages must not rearrange either stage")
    }

    func testHiddenButStillExistingWindowDoesNotExpandSurvivor() {
        var snapshot = [entry(1, x: 0), entry(2, x: 900)]
        let watcher = configured { snapshot }
        watcher.liveWindowCountProvider = { _ in 1 } // absent window still exists in AX
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot.removeLast()
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 0)
    }

    func testRestoringMinimizedWindowMakesRoomAgain() {
        let pair = [entry(1, x: 0), entry(2, x: 900)]
        var snapshot = pair
        let watcher = configured { snapshot }
        watcher.liveWindowCountProvider = { _ in 0 } // minimized windows are excluded from this count
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot.removeLast()
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 0, "Minimizing down to one window does not fullscreen the survivor")
        snapshot = pair
        watcher.tick(at: now.addingTimeInterval(2))
        watcher.tick(at: now.addingTimeInterval(2.8))
        XCTAssertEqual(applies, 1, "Restore from Dock must make space, unlike a hidden stage returning")
    }

    func testSingleWindowArrivalDoesNotFillTheScreen() {
        var snapshot: [AutoLayoutWatcher.Entry] = []
        let watcher = configured { snapshot }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [entry(1, x: 100)]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(applies, 0)
    }

    func testLayoutWaitsForStageGeometryToStopMoving() {
        var snapshot = [entry(1, x: 0)]
        let watcher = configured { snapshot }
        var applies = 0
        watcher.start { _, _, _ in applies += 1 }
        defer { watcher.stop() }
        let now = Date()
        snapshot.append(entry(2, x: 500))
        watcher.tick(at: now)
        snapshot[1] = entry(2, x: 800)
        watcher.tick(at: now.addingTimeInterval(0.4))
        XCTAssertEqual(applies, 0, "Do not tile halfway through a Stage Manager transition")
        watcher.tick(at: now.addingTimeInterval(0.9))
        XCTAssertEqual(applies, 1)
    }

    func testNewWindowDoesNotSwapExistingLeftAndRightWindows() {
        let left = entry(1, x: 0), right = entry(2, x: 1200)
        var snapshot = [left, right]
        let watcher = configured { snapshot }
        var result: [pid_t: CGRect] = [:]
        watcher.start { windows, frames, _ in
            for (window, frame) in zip(windows, frames) {
                var pid: pid_t = 0
                AXUIElementGetPid(window, &pid)
                result[pid] = frame
            }
        }
        defer { watcher.stop() }
        let now = Date()
        snapshot = [entry(3, x: 600), left, right]
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(result.count, 3)
        if let l = result[left.pid], let r = result[right.pid] { XCTAssertLessThan(l.midX, r.midX) }
    }

    func testAddingThirdWindowPreservesAnExistingVerticalArrangement() {
        let top = entry(1, x: 0, y: 0), bottom = entry(2, x: 0, y: 600)
        var snapshot = [bottom, top]
        let watcher = configured { snapshot }
        var result: [pid_t: CGRect] = [:]
        watcher.start { windows, frames, _ in
            for (window, frame) in zip(windows, frames) {
                var pid: pid_t = 0; AXUIElementGetPid(window, &pid); result[pid] = frame
            }
        }
        defer { watcher.stop() }
        let now = Date()
        snapshot.append(entry(3, x: 900, y: 300))
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.8))
        XCTAssertEqual(result.count, 3)
        if let a = result[top.pid], let b = result[bottom.pid] { XCTAssertLessThan(a.midY, b.midY) }
    }
    func testFourthWindowWaitsForAllAXWindowsThenAppliesGrid() {
        let watcher = AutoLayoutWatcher()
        let screen = CGRect(x: 0, y: 25, width: 1920, height: 1160)
        let entries = (1...4).map {
            AutoLayoutWatcher.Entry(id: CGWindowID($0), pid: pid_t($0),
                                    axBounds: CGRect(x: $0 * 30, y: 40, width: 700, height: 600))
        }
        var snapshot = Array(entries.prefix(3))
        var axReady = false
        watcher.snapshotProvider = { snapshot }
        watcher.eligibilityProvider = { _ in true }
        watcher.screenProvider = { _ in screen }
        watcher.resolutionProvider = { entries, _ in
            AutoLayoutWatcher.Resolution(
                windows: entries.filter { axReady || $0.id != 2 }.map {
                    AutoLayoutWatcher.Resolved(entry: $0, window: AXUIElementCreateApplication($0.pid))
                },
                unresolvedIDs: axReady ? [] : [2]
            )
        }
        var batches: [[CGRect]] = []
        watcher.start(onApply: { _, frames, _ in batches.append(frames) })
        defer { watcher.stop() }
        let now = Date()
        snapshot = entries
        watcher.tick(at: now)
        watcher.tick(at: now.addingTimeInterval(0.4))
        XCTAssertTrue(batches.isEmpty, "Do not tile only three when four CG windows are present")
        axReady = true
        watcher.tick(at: now.addingTimeInterval(0.6))
        XCTAssertEqual(batches.count, 1, "Retry AX resolution without requiring another window to open")
        XCTAssertEqual(batches.first?.count, 4)
    }
    func testUnresolvableWindowTimesOutWithoutApplyingPartialLayout() {
        let watcher = AutoLayoutWatcher()
        let screen = CGRect(x: 0, y: 25, width: 1920, height: 1160)
        let entry = AutoLayoutWatcher.Entry(id: 1, pid: 1, axBounds: screen)
        var snapshot: [AutoLayoutWatcher.Entry] = []
        var resolutions = 0
        var applies = 0
        watcher.snapshotProvider = { snapshot }
        watcher.eligibilityProvider = { _ in true }
        watcher.screenProvider = { _ in screen }
        watcher.resolutionProvider = { _, _ in
            resolutions += 1
            return AutoLayoutWatcher.Resolution(windows: [], unresolvedIDs: [1])
        }
        watcher.start(onApply: { _, _, _ in applies += 1 })
        defer { watcher.stop() }
        let now = Date()
        snapshot = [entry]
        watcher.tick(at: now)
        for offset in [0.4, 1.0, 2.6, 3.0, 4.0] {
            watcher.tick(at: now.addingTimeInterval(offset))
        }
        XCTAssertEqual(applies, 0)
        XCTAssertEqual(resolutions, 3, "Stop retrying after the bounded readiness period")
    }

    func testGestureRestorationDoesNotTriggerDelayedAutoGrid() {
        let watcher = AutoLayoutWatcher()
        let screen = CGRect(x: 0, y: 25, width: 1920, height: 1160)
        var snapshot: [AutoLayoutWatcher.Entry] = []
        var applies = 0
        watcher.snapshotProvider = { snapshot }
        watcher.eligibilityProvider = { _ in true }
        watcher.screenProvider = { _ in screen }
        watcher.resolutionProvider = { entries, _ in
            AutoLayoutWatcher.Resolution(windows: entries.map {
                AutoLayoutWatcher.Resolved(entry: $0, window: AXUIElementCreateApplication($0.pid))
            }, unresolvedIDs: [])
        }
        watcher.start(onApply: { _, _, _ in applies += 1 })
        defer { watcher.stop() }
        let now = Date()
        watcher.suspend(for: 1.0, discardNewWindows: true)
        snapshot = (1...4).map { AutoLayoutWatcher.Entry(id: CGWindowID($0), pid: pid_t($0), axBounds: screen) }
        watcher.tick(at: now.addingTimeInterval(0.2))
        watcher.tick(at: now.addingTimeInterval(1.5))
        watcher.tick(at: now.addingTimeInterval(2.0))
        XCTAssertEqual(applies, 0)
    }

}
