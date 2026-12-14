import Cocoa
import ApplicationServices
import Accessibility

// MARK: - AXWindowOps
// Raw AX read/write primitives only.
// No system queries (NSScreen). No UI logic. No animation. No decisions.

enum AXWindowOps {

    // MARK: - Read

    static func frame(_ window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute     as CFString, &sizeRef) == .success
        else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(posRef  as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeRef as! AXValue, .cgSize,  &size)
        else { return nil }
        return CGRect(origin: pos, size: size)
    }

    static func title(_ window: AXUIElement) -> String {
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &ref) == .success,
           let t = ref as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return t
        }
        return "Window"
    }

    static func frontmost() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &ref) == .success {
            let window = (ref as! AXUIElement)
            let title = Self.title(window)
            Logger.log("frontmost() via focusedWindow: \(title)", subsystem: "input")
            return window
        }
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
           let list = ref as? [AXUIElement], let first = list.first {
            let title = Self.title(first)
            Logger.log("frontmost() via firstWindow: \(title)", subsystem: "input")
            return first
        }
        Logger.log("frontmost() returned nil", subsystem: "input")
        return nil
    }

    /// Topmost *standard* AX window under a global point (Quartz / AX top-left).
    /// Dialogs / floating panels are skipped so gestures and edge-resize never
    /// latch onto menu-bar dropdowns or popups.
    static func window(at point: CGPoint, forGesture: Bool = false) -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            systemWide,
            Float(point.x),
            Float(point.y),
            &element
        ) == .success,
        let start = element
        else { return nil }
        let hit = enclosingWindow(startingAt: start)
        if forGesture { return hit.flatMap { isGestureWindow($0) ? $0 : nil } }
        if let hit, isStandardWindow(hit) { return hit }
        // Hit landed on a sheet/popover — prefer the app's front standard window.
        if let hit { return standardWindowNear(hit) }
        return nil
    }

    /// Resolve an AX window for a window-server entry (pid + bounds).
    /// Cheaper than `allVisible()` when you already know which window you want.
    static func window(pid: pid_t, matching bounds: CGRect, tolerance: CGFloat = 4, forGesture: Bool = false,
                       includeUnmanaged: Bool = false) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
              let list = ref as? [AXUIElement]
        else { return nil }
        let candidates = list.filter { includeUnmanaged || (forGesture ? isGestureWindow($0) : isStandardWindow($0)) }
        if let strict = candidates.first(where: { win in
            guard let frame = frame(win) else { return false }
            return WindowServerList.framesMatch(frame, bounds, tolerance: tolerance)
        }) {
            return strict
        }
        return candidates
            .filter { win in
                guard let frame = frame(win) else { return false }
                return WindowServerList.framesShareIdentity(frame, bounds, tolerance: max(tolerance, 24))
            }
            .max { lhs, rhs in
                let left = frame(lhs).map { $0.intersection(bounds) } ?? .zero
                let right = frame(rhs).map { $0.intersection(bounds) } ?? .zero
                return left.width * left.height < right.width * right.height
            }
    }

    /// Window-server id for this Accessibility window, including other Spaces.
    static func serverWindowID(for window: AXUIElement) -> CGWindowID? {
        guard let frame = frame(window) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return nil }
        return WindowServerList.bestEntry(
            matching: frame, pid: pid, in: WindowServerList.windows(onScreenOnly: false)
        )?.id
    }

    static func bundleID(for window: AXUIElement) -> String {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
    }

    static func allVisible() -> [AXUIElement] {
        var result: [AXUIElement] = []
        let order = WindowServerList.onScreenOrder(normalLayerOnly: false)
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
                  let list = ref as? [AXUIElement] else { continue }
            result.append(contentsOf: list.filter { isStandardWindow($0, order: order) })
        }
        return result
    }

    private static func enclosingWindow(startingAt start: AXUIElement) -> AXUIElement? {
        var current = start
        for _ in 0..<32 {
            if string(current, kAXRoleAttribute) == (kAXWindowRole as String) {
                return current
            }
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentRef
            else { return nil }
            current = (parentRef as! AXUIElement)
        }
        return nil
    }

    /// `kAXWindows` also returns things that are not user-movable windows —
    /// most notably Finder's desktop, which is an `AXScrollArea` the size of
    /// the whole display and therefore beats every real window on area.
    static func isStandardWindow(_ window: AXUIElement) -> Bool {
        isStandardWindow(window, order: WindowServerList.onScreenOrder(normalLayerOnly: false))
    }

    /// Explicit title-bar swipes may opt a floating panel into a snap. This is
    /// deliberately separate from the automatic/companion eligibility gate.
    static func isGestureWindow(_ window: AXUIElement) -> Bool {
        WindowEligibility.isGestureWindow(role: string(window, kAXRoleAttribute),
            subrole: string(window, kAXSubroleAttribute), minimized: bool(window, kAXMinimizedAttribute))
    }

    static func isFloatingWindow(_ window: AXUIElement, layer: Int) -> Bool {
        let role = string(window, kAXRoleAttribute), subrole = string(window, kAXSubroleAttribute)
        let minimized = bool(window, kAXMinimizedAttribute)
        return WindowEligibility.isGestureWindow(role: role, subrole: subrole, minimized: minimized)
            && !WindowEligibility.isDocumentWindow(role: role, subrole: subrole, minimized: minimized, layer: layer)
    }

    private static func isStandardWindow(_ window: AXUIElement, order: [WindowServerList.Entry]) -> Bool {
        guard string(window, kAXRoleAttribute) == (kAXWindowRole as String) else { return false }
        let subrole = string(window, kAXSubroleAttribute)
        // Explicitly reject dialogs / floating panels even if some apps mislabel.
        if subrole == (kAXDialogSubrole as String)
            || subrole == (kAXFloatingWindowSubrole as String)
            || subrole == "AXSystemDialog" {
            return false
        }
        guard subrole == (kAXStandardWindowSubrole as String) else { return false }
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let layer = frame(window).flatMap { bounds in
            WindowServerList.zOrder(of: bounds, pid: pid, in: order).map { order[$0].layer }
        }
        return WindowEligibility.isDocumentWindow(role: kAXWindowRole as String, subrole: subrole,
            minimized: bool(window, kAXMinimizedAttribute), layer: layer)
    }

    /// `nil` when AX does not expose the attribute (treat as unknown / allow).
    static func isResizable(_ window: AXUIElement) -> Bool? {
        bool(window, "AXResizable")
    }

    private static func standardWindowNear(_ window: AXUIElement) -> AXUIElement? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
              let list = ref as? [AXUIElement]
        else { return nil }
        return list.first(where: isStandardWindow)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success
        else { return nil }
        return ref as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success
        else { return nil }
        return ref as? Bool
    }

    // MARK: - Write

    /// Absolute floor for any AX size write. Stacking many companions into one
    /// half previously produced ~180pt strips — refuse anything that small.
    static let minWritableWidth: CGFloat = 320
    static let minWritableHeight: CGFloat = 280

    private struct WindowKey: Hashable {
        let element: AXUIElement
        static func == (lhs: WindowKey, rhs: WindowKey) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }
    private static var observedMinimumSizes: [WindowKey: CGSize] = [:]

    private static var observedMaximumSizes: [WindowKey: CGSize] = [:]

    private static func fixedSize(_ window: AXUIElement) -> CGSize? {
        var settable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable)
        if isResizable(window) == false || (status == .success && !settable.boolValue) {
            return frame(window)?.size
        }
        return nil
    }

    /// Inspect roles and geometry only; never read webpage text, URLs, or input values.
    private static func webContentInset(_ window: AXUIElement) -> CGFloat? {
        guard let bounds = frame(window) else { return nil }
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var inspected = 0
        while !queue.isEmpty && inspected < 80 {
            let (element, depth) = queue.removeFirst()
            inspected += 1
            if string(element, kAXRoleAttribute) == "AXWebArea", let content = frame(element), content.width > 0 {
                return max(0, bounds.width - min(bounds.width, content.width))
            }
            guard depth < 8 else { continue }
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success,
               let children = ref as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(80 - inspected).map { ($0, depth + 1) })
            }
        }
        return nil
    }

    static func minimumSize(for window: AXUIElement) -> CGSize {
        if let fixed = fixedSize(window) { return fixed }
        let observed = observedMinimumSizes[WindowKey(element: window)]
            ?? CGSize(width: minWritableWidth, height: minWritableHeight)
        return WindowSizingPolicy.minimum(bundleID: bundleID(for: window), observed: observed,
                                         webContentInset: webContentInset(window))
    }

    static func maximumSize(for window: AXUIElement) -> CGSize {
        if let fixed = fixedSize(window) { return fixed }
        return observedMaximumSizes[WindowKey(element: window)]
            ?? CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    }

    static func isWritableFrame(_ rect: CGRect) -> Bool {
        rect.width >= minWritableWidth && rect.height >= minWritableHeight
    }

    /// - Parameter prepareApp: When false, skips the EUI disable probe — caller
    ///   must have already called `disableEnhancedUserInterface` for this app
    ///   (e.g. once at the start of a linked-resize session).
    /// - Parameter knownBefore: A fresh frame read immediately before this call;
    ///   skips the pre-write read.
    /// - Parameter verify: When false, skip the read-back. Intermediate animation
    ///   frames use this so a one-frame mismatch does not abort the settle.
    ///   The final write still verifies.
    @discardableResult
    static func setFrame(_ window: AXUIElement, _ rect: CGRect, prepareApp: Bool = true,
                         knownBefore: CGRect? = nil, verify: Bool = true) -> Bool {
        guard isWritableFrame(rect) else {
            Logger.log(
                "refusing undersized frame \(Int(rect.width))x\(Int(rect.height))",
                subsystem: "layout"
            )
            return false
        }

        // AXEnhancedUserInterface makes the window server *animate* AX frame
        // writes. The size/position/size sequence below then races its own
        // animation and the window lands somewhere else. Every window manager
        // turns it off before writing; so do we.
        if prepareApp { disableEnhancedUserInterface(owning: window) }

        var pos = rect.origin, size = rect.size
        guard let posV  = AXValueCreate(.cgPoint, &pos),
              let sizeV = AXValueCreate(.cgSize,  &size) else { return false }
        let before = knownBefore ?? frame(window)
        let needsSize = before?.size != rect.size
        let needsPosition = before?.origin != rect.origin
        if !needsSize && !needsPosition { return true }
        if needsSize { _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeV) }
        let r2 = needsPosition ? AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posV) : .success
        let r3 = needsSize ? AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeV) : .success
        guard r2 == .success, r3 == .success else { return false }
        guard verify else { return true }
        guard let actual = frame(window) else { return false }
        if r2 == .success && r3 == .success,
           abs(actual.minX - rect.minX) < 4, abs(actual.minY - rect.minY) < 4 {
            let key = WindowKey(element: window)
            var minimum = observedMinimumSizes[key] ?? CGSize(width: minWritableWidth, height: minWritableHeight)
            var maximum = observedMaximumSizes[key] ?? CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
            // An ignored write reads back the old size. That is not a minimum.
            // Record a clamp only when the window actually changed size and stopped short.
            let sizeMoved = before.map {
                abs($0.width - actual.width) > 4 || abs($0.height - actual.height) > 4
            } ?? true
            if sizeMoved {
                if actual.width > rect.width + 4 { minimum.width = max(minimum.width, actual.width) }
                if actual.height > rect.height + 4 { minimum.height = max(minimum.height, actual.height) }
                if actual.width < rect.width - 4 { maximum.width = min(maximum.width, actual.width) }
                if actual.height < rect.height - 4 { maximum.height = min(maximum.height, actual.height) }
            }
            if observedMinimumSizes.count > 256 { observedMinimumSizes.removeAll(); observedMaximumSizes.removeAll() }
            observedMinimumSizes[key] = minimum
            observedMaximumSizes[key] = maximum
        }
        return r2 == .success && r3 == .success
            && WindowServerList.framesMatch(actual, rect, tolerance: 4)
    }

    static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"

    static func disableEnhancedUserInterface(owning window: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return }
        let axApp = AXUIElementCreateApplication(pid)
        guard bool(axApp, enhancedUserInterfaceAttribute) == true else { return }
        AXUIElementSetAttributeValue(
            axApp,
            enhancedUserInterfaceAttribute as CFString,
            false as CFTypeRef
        )
    }

    @discardableResult
    static func setSize(_ window: AXUIElement, _ size: CGSize) -> Bool {
        var s = size
        guard let sizeV = AXValueCreate(.cgSize, &s) else { return false }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeV) == .success
    }

    @discardableResult
    static func minimize(_ window: AXUIElement) -> Bool {
        return AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, true as CFTypeRef) == .success
    }

    @discardableResult
    static func unminimize(_ window: AXUIElement) -> Bool {
        return AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, false as CFTypeRef) == .success
    }
}
