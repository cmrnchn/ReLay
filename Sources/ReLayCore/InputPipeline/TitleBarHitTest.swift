import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - Title bar hit test
// Scroll gestures count when the cursor is in a window's title bar —
// including inactive (background) windows under the cursor.
// Floating panels opt in only through an explicit title-bar swipe. Their
// content and ordinary mouse drags must not target documents underneath.

enum TitleBarHitTest {

    static func candidate(at point: CGPoint, in order: [WindowServerList.Entry],
                          ownerAllowed: (pid_t) -> Bool = { _ in true }) -> WindowServerList.Entry? {
        guard let hit = WindowServerList.topmost(at: point, in: order.filter { ownerAllowed($0.pid) }),
              titleBarRect(for: hit.bounds).contains(point) else { return nil }
        return hit
    }

    /// Draggable title strip height (unified toolbar / Electron title bars).
    static let height: CGFloat = 52

    /// Traffic-light inset — gestures in this left strip are ignored so close/minimize/zoom still work.
    static let trafficLightInset: CGFloat = 78

    static func isGestureAllowed(at point: CGPoint) -> Bool {
        windowForGesture(at: point) != nil
    }

    /// Window whose title bar contains `point`, preferring the topmost window under the cursor.
    static func windowForGesture(at point: CGPoint) -> AXUIElement? {
        // Check occlusion before AX hit testing: some panels expose no element
        // under the pointer and AX would otherwise return the document behind.
        let order = WindowServerList.onScreenOrder(normalLayerOnly: false)
        guard let entry = candidate(at: point, in: order,
            ownerAllowed: { WindowEligibility.isTileableApp(pid: $0) }) else { return nil }
        if let window = AXWindowOps.window(at: point, forGesture: true),
           isGestureTarget(window),
           let frame = AXWindowOps.frame(window),
           WindowServerList.framesMatch(frame, entry.bounds),
           titleBarRect(for: frame).contains(point) {
            var pid: pid_t = 0
            AXUIElementGetPid(window, &pid)
            if pid == entry.pid { return window }
        }

        // Fallback when element-at-position misses (Electron / metal views).
        // WindowServerList bounds are already in AX / top-left space.
        if let win = AXWindowOps.window(pid: entry.pid, matching: entry.bounds, forGesture: true),
               isGestureTarget(win),
               let frame = AXWindowOps.frame(win),
               titleBarRect(for: frame).contains(point) {
            return win
        }
        return nil
    }

    static func titleBarRect(for windowFrame: CGRect) -> CGRect {
        let barHeight = min(height, windowFrame.height)
        return CGRect(
            x: windowFrame.minX + trafficLightInset,
            y: windowFrame.minY,
            width: max(0, windowFrame.width - trafficLightInset),
            height: barHeight
        )
    }

    private static func isGestureTarget(_ window: AXUIElement) -> Bool {
        guard AXWindowOps.isGestureWindow(window) else { return false }
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return WindowEligibility.isTileableApp(pid: pid)
    }
}
