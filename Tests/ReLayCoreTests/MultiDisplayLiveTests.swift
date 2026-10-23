import XCTest
import AppKit
import ApplicationServices
@testable import ReLayCore

final class MultiDisplayLiveTests: XCTestCase {
    func testCrossDisplayPositionWriteSettlesOnDestination() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_MULTI_DISPLAY_LIVE"] == "1", "Opt-in extended-display fixture test")
        try XCTSkipUnless(NSScreen.screens.count >= 2, "Connect an extended display")
        let primaryHeight = NSScreen.screens[0].frame.height
        let destinationScreen = NSScreen.screens[1]
        let destination = destinationScreen.frame
        try withLayoutFixture { windows in
            let window = windows[0]
            let original = try XCTUnwrap(AXWindowOps.frame(window))
            var point = CGPoint(x: destination.minX + 250, y: primaryHeight - destination.maxY + 200)
            let requested = point
            let value = try XCTUnwrap(AXValueCreate(.cgPoint, &point))
            let result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
            print("CROSS_DISPLAY_WRITE status=\(result.rawValue) before=\(original) immediate=\(String(describing: AXWindowOps.frame(window))) requested=\(requested)")
            let deadline = Date().addingTimeInterval(3)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                if let frame = AXWindowOps.frame(window), abs(frame.minX - requested.x) < 4 { break }
            } while Date() < deadline
            let settled = try XCTUnwrap(AXWindowOps.frame(window))
            print("CROSS_DISPLAY_SETTLED frame=\(settled)")
            XCTAssertEqual(settled.minX, requested.x, accuracy: 4)
            let usable = UsableScreenGeometry.frame(for: destinationScreen, primaryHeight: primaryHeight)
            let edgeTarget = CGRect(x: usable.minX + 4, y: usable.minY + 4,
                                    width: 800, height: usable.height - 8)
            let edgeSuccess = AXWindowOps.setFrame(window, edgeTarget)
            print("CROSS_DISPLAY_EDGE success=\(edgeSuccess) target=\(edgeTarget) actual=\(String(describing: AXWindowOps.frame(window)))")
            XCTAssertTrue(edgeSuccess, "The corrected native inset must be accepted without clamping")
            XCTAssertTrue(WindowServerList.framesMatch(try XCTUnwrap(AXWindowOps.frame(window)), edgeTarget, tolerance: 3))
        }
    }
    func testLayoutsFitAndLandOnEveryConnectedDisplay() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RELAY_MULTI_DISPLAY_LIVE"] == "1", "Opt-in extended-display fixture test")
        try XCTSkipUnless(NSScreen.screens.count >= 2, "Connect an extended display")
        let primaryHeight = try XCTUnwrap(NSScreen.screens.first).frame.height
        for display in NSScreen.screens {
            print("SCREEN_METRICS name=\(display.localizedName) visible=\(display.visibleFrame) safeTop=\(display.safeAreaInsets.top) nativeTop=\(UsableScreenGeometry.nativeTopInset(for: display))")
        }
        try withLayoutFixture { windows in
            for (index, display) in NSScreen.screens.enumerated() {
                let native = display.frame
                let quartz = CGRect(x: native.minX, y: primaryHeight - native.maxY, width: native.width, height: native.height)
                let usable = UsableScreenGeometry.frame(for: display, primaryHeight: primaryHeight)
                XCTAssertTrue(quartz.contains(usable), "Usable geometry escaped display \(index)")
                let probe = CGRect(x: quartz.midX - 50, y: quartz.midY - 50, width: 100, height: 100)
                let resolved = WindowRuntime.usableScreen(containing: probe)
                XCTAssertTrue(quartz.contains(resolved), "Screen resolution selected the wrong monitor")
                XCTAssertGreaterThan(resolved.width, 0)

                var offered: [String] = []
                for template in LayoutTemplate.all {
                    let selected = Array(windows.prefix(template.slots.count))
                    let ids = Array(template.slots.prefix(selected.count)).map { $0.id }
                    guard let frames = LayoutFitPolicy.frames(template: template, slotIDs: ids,
                        minimums: selected.map { AXWindowOps.minimumSize(for: $0) },
                        maximums: selected.map { AXWindowOps.maximumSize(for: $0) }, screen: usable, gap: ReLaySettings.layoutPadding)
                    else { continue }
                    offered.append(template.id)
                    XCTAssertTrue(LayoutMotion.apply(windows: selected, frames: frames, duration: 0.24,
                        animated: false, screenHeight: primaryHeight, screen: usable))
                    for (window, target) in zip(selected, frames) {
                        let actual = try XCTUnwrap(AXWindowOps.frame(window))
                        XCTAssertTrue(WindowServerList.framesMatch(actual, target, tolerance: 3),
                                      "Display \(index), \(template.id): actual \(actual), target \(target)")
                        XCTAssertTrue(usable.insetBy(dx: -1, dy: -1).contains(actual))
                    }
                    for i in frames.indices {
                        for j in frames.indices where j > i { XCTAssertTrue(frames[i].intersection(frames[j]).isEmpty) }
                    }
                }
                XCTAssertFalse(offered.isEmpty, "No fixture layout fits display \(index)")
                let split = LayoutTemplate.all.first { $0.id == "split" }!
                let web = CGSize(width: 800, height: 280), maximum = CGSize(width: 10000, height: 10000)
                let readableSplit = LayoutFitPolicy.frames(template: split, slotIDs: [0, 1], minimums: [web, web],
                    maximums: [maximum, maximum], screen: usable, gap: ReLaySettings.layoutPadding) != nil
                print("DISPLAY_VALIDATED index=\(index) name=\(display.localizedName) scale=\(display.backingScaleFactor) frame=\(quartz) usable=\(usable) layouts=\(offered.joined(separator: ",")) twoReadableBrowsersFit=\(readableSplit)")
            }
        }
    }
}
