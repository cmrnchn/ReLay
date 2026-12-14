import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - Window Eligibility
// Single gate for "is this a real, tileable document window?"
// Menu-bar extras, popups, HUDs, and floating inspectors must not inflate
// tile counts or get forced into full tile frames.

enum WindowEligibility {

    static func isGestureWindow(role: String?, subrole: String?, minimized: Bool?) -> Bool {
        role == "AXWindow" && minimized != true
            && (subrole == "AXStandardWindow" || subrole == "AXFloatingWindow")
    }

    /// Accessibility labels alone are insufficient: some utility panels use
    /// AXStandardWindow even while the window server keeps them above documents.
    static func isDocumentWindow(role: String?, subrole: String?, minimized: Bool?, layer: Int?) -> Bool {
        role == "AXWindow" && subrole == "AXStandardWindow" && minimized != true
            && (layer == nil || layer == 0)
    }

    /// Absolute floor (matches AX write floor).
    static let minWidth: CGFloat = AXWindowOps.minWritableWidth
    static let minHeight: CGFloat = AXWindowOps.minWritableHeight

    /// Must cover at least this fraction of the usable screen — kills compact
    /// dropdown panels that still clear the absolute floor.
    static let minAreaFraction: CGFloat = 0.15

    /// Alternate path for tall/narrow or wide/short document windows (thirds,
    /// 2×2 cells) that may sit just under the area cut when gaps are large.
    static let minWidthFraction: CGFloat = 0.32
    static let minHeightFraction: CGFloat = 0.40

    // MARK: - Geometry (pure)

    /// Whether `frame` is large enough on `screen` to be treated as a tileable
    /// document window — not a palette, menu-bar dropdown, or toast.
    static func isSubstantialFrame(_ frame: CGRect, on screen: CGRect) -> Bool {
        guard !frame.isEmpty, !screen.isEmpty else { return false }
        guard frame.width >= minWidth, frame.height >= minHeight else { return false }

        let overlap = frame.intersection(screen)
        guard overlap.width >= minWidth * 0.9,
              overlap.height >= minHeight * 0.9
        else { return false }

        let screenArea = screen.width * screen.height
        guard screenArea > 0 else { return false }
        let areaFraction = (overlap.width * overlap.height) / screenArea
        if areaFraction >= minAreaFraction { return true }

        let widthFraction = overlap.width / screen.width
        let heightFraction = overlap.height / screen.height
        return widthFraction >= minWidthFraction && heightFraction >= minHeightFraction
    }

    // MARK: - App

    /// Menu-bar extras and background agents are `.accessory` / `.prohibited`.
    static func isRegularApp(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.activationPolicy == .regular
    }

    static func isMutableApp(bundleID: String) -> Bool {
        WindowMutabilityPolicy.decision(for: bundleID) == .allow
    }

    /// ChatGPT is not pulled into automatic tiling. An explicit title-bar snap or
    /// edge resize still moves it. Both desktop bundle IDs are the same app.
    private static let floatingBundleIDs: Set<String> = [
        "com.openai.codex",
        "com.openai.chat",
    ]

    static func staysFloating(bundleID: String) -> Bool {
        floatingBundleIDs.contains(bundleID)
    }

    /// Explicit move and resize. Every regular mutable app, including ChatGPT.
    static func isMovableApp(pid: pid_t, bundleID: String? = nil) -> Bool {
        guard isRegularApp(pid: pid) else { return false }
        let bid = bundleID
            ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            ?? ""
        return isMutableApp(bundleID: bid)
    }

    static func isTileableApp(pid: pid_t, bundleID: String? = nil) -> Bool {
        guard isMovableApp(pid: pid, bundleID: bundleID) else { return false }
        let bid = bundleID
            ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            ?? ""
        return !staysFloating(bundleID: bid)
    }

    /// A compact card floating inside the screen: passkey prompt, quick chat.
    /// A docked half, third, or quarter shares a screen edge. A normal document
    /// that merely sits away from the edges is wider than this.
    static func isInsetOverlay(_ frame: CGRect, on screen: CGRect) -> Bool {
        guard !frame.isEmpty, !screen.isEmpty else { return false }
        let overlap = frame.intersection(screen)
        guard overlap.width > 0, overlap.height > 0 else { return false }
        let margin: CGFloat = 36
        let floatingInside = overlap.minX > screen.minX + margin
            && overlap.maxX < screen.maxX - margin
            && overlap.minY > screen.minY + margin
            && overlap.maxY < screen.maxY - margin
        guard floatingInside else { return false }
        let widthFraction = overlap.width / screen.width
        let heightFraction = overlap.height / screen.height
        let areaFraction = widthFraction * heightFraction
        return areaFraction < 0.20 || (widthFraction < 0.34 && heightFraction < 0.72)
    }

    // MARK: - AX window

    /// Full check before any auto-tile / companion / linked-resize write.
    static func isTileableWindow(_ window: AXUIElement, on screen: CGRect) -> Bool {
        guard AXWindowOps.isStandardWindow(window) else { return false }
        // Standard fixed-size app windows participate with their exact native size.
        guard let frame = AXWindowOps.frame(window),
              isSubstantialFrame(frame, on: screen),
              !isInsetOverlay(frame, on: screen)
        else { return false }

        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return isTileableApp(pid: pid)
    }

    /// CG-side prefilter (no AX). Used to ignore menu-bar / tiny overlays before
    /// settling a newcomer for auto-layout.
    static func isTileableCGEntry(pid: pid_t, bounds: CGRect, on screen: CGRect) -> Bool {
        guard isTileableApp(pid: pid), !isInsetOverlay(bounds, on: screen) else { return false }
        return isSubstantialFrame(bounds, on: screen)
    }

    /// Elevated regular-app window large enough to occupy a tile. Stage Manager
    /// thumbnails stay below the writable floor and are not panels.
    static func isServerPanel(bounds: CGRect, layer: Int) -> Bool {
        layer != 0 && WindowServerList.isPanelFrame(bounds)
    }

    /// Only a layer-0 document occupies a tile. Elevated panels, including
    /// passkey prompts and quick-chat windows, float on top and reserve nothing.
    static func occupiesLayout(layer: Int, bounds: CGRect, on screen: CGRect) -> Bool {
        guard layer == 0, !isInsetOverlay(bounds, on: screen) else { return false }
        return isSubstantialFrame(bounds, on: screen)
    }
}
