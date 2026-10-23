import AppKit
import ApplicationServices

/// NSScreen.visibleFrame supplies Dock/menu-bar exclusions; the recent-app strip is additional.
enum UsableScreenGeometry {
    // Deferred and never ordered on-screen: ask AppKit about document-window
    // constraints without moving or resizing any user's window.
    private static let constraintWindow = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.titled, .resizable], backing: .buffered, defer: true)

    static func nativeTopInset(for screen: NSScreen) -> CGFloat {
        // AppKit windows must be created and queried on the main thread, including
        // the first lazy initialization when a background caller requests geometry.
        if !Thread.isMainThread {
            return DispatchQueue.main.sync { nativeTopInset(for: screen) }
        }
        let constrained = constraintWindow.constrainFrameRect(screen.frame, to: screen)
        return max(screen.safeAreaInsets.top, screen.frame.maxY - constrained.maxY, 0)
    }
    static func measuredStripWidth(display: CGRect, strip: CGRect, onRight: Bool) -> CGFloat {
        let overlap = display.intersection(strip)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return 0 }
        return min(display.width * 0.3, (onRight ? display.maxX - overlap.minX : overlap.maxX - display.minX) + 4)
    }
    static func frame(display: CGRect, visible: CGRect, stageEnabled: Bool, recentAppsVisible: Bool,
                      stripOnRight: Bool, stripWidth: CGFloat = 160, topInset: CGFloat = 0) -> CGRect {
        let top = min(visible.maxY, max(visible.minY, display.minY + ceil(max(0, topInset))))
        let visible = CGRect(x: visible.minX, y: top, width: visible.width, height: max(0, visible.maxY - top))
        guard stageEnabled && recentAppsVisible else { return visible }
        if stripOnRight {
            let right = min(visible.maxX, display.maxX - stripWidth)
            return CGRect(x: visible.minX, y: visible.minY, width: max(0, right - visible.minX), height: visible.height)
        }
        let left = max(visible.minX, display.minX + stripWidth)
        return CGRect(x: left, y: visible.minY, width: max(0, visible.maxX - left), height: visible.height)
    }
    static func frame(for screen: NSScreen, primaryHeight: CGFloat) -> CGRect {
        let topInset = nativeTopInset(for: screen)
        func ax(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        let manager = UserDefaults(suiteName: "com.apple.WindowManager")
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let enabled = manager?.bool(forKey: "GloballyEnabled") ?? false
        let show = !(manager?.bool(forKey: "AutoHide") ?? false)
        let orientation = dock?.string(forKey: "orientation") ?? "bottom"
        let rtl = Locale.current.language.characterDirection == .rightToLeft
        let right = orientation == "left" || (orientation == "bottom" && rtl)
        var width: CGFloat = 160
        if enabled && show,
           let managerApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.WindowManager" }) {
            // AX lists include unrendered perspective/tracking space. WindowServer
            // bounds describe the actual thumbnails and grouped-window stacks.
            let display = ax(screen.frame)
            let rendered = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                as? [[String: Any]] ?? []).compactMap { entry -> CGFloat? in
                guard (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == managerApp.processIdentifier,
                      (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: dictionary),
                      bounds.width > 0, bounds.height > 20,
                      bounds.width < display.width * 0.3,
                      right ? bounds.minX > display.maxX - display.width * 0.3
                            : bounds.maxX < display.minX + display.width * 0.3
                else { return nil }
                let measured = measuredStripWidth(display: display, strip: bounds, onRight: right)
                return measured > 0 ? measured : nil
            }
            if let measured = rendered.max() {
                return frame(display: display, visible: ax(screen.visibleFrame), stageEnabled: enabled,
                             recentAppsVisible: show, stripOnRight: right, stripWidth: measured, topInset: topInset)
            }
            var children: CFTypeRef?
            let app = AXUIElementCreateApplication(managerApp.processIdentifier)
            if AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
               let groups = children as? [AXUIElement] {
                let display = ax(screen.frame)
                func inspect(_ elements: [AXUIElement], depth: Int) {
                    guard depth < 4 else { return }
                    for element in elements {
                        var role: CFTypeRef?
                        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                        if role as? String == kAXListRole as String,
                           let bounds = AXWindowOps.frame(element), !bounds.isEmpty,
                           bounds.width < display.width * 0.3,
                           bounds.maxY > display.minY, bounds.minY < display.maxY {
                            let distance = right ? abs(display.maxX - bounds.maxX) : abs(bounds.minX - display.minX)
                            // Lists can sit just outside the display when hidden.
                            if distance < 240 {
                                width = measuredStripWidth(display: display, strip: bounds, onRight: right)
                                return
                            }
                        }
                        var value: CFTypeRef?
                        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
                           let children = value as? [AXUIElement] { inspect(children, depth: depth + 1) }
                    }
                }
                inspect(groups, depth: 0)
            }
        }
        // Read preferences afresh so changes apply to the next layout operation.
        return frame(display: ax(screen.frame), visible: ax(screen.visibleFrame), stageEnabled: enabled,
                     recentAppsVisible: show, stripOnRight: right, stripWidth: width, topInset: topInset)
    }
}
