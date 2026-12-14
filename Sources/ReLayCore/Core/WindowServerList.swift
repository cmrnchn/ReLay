import CoreGraphics

// MARK: - Window Server List
// CGWindowList reads. Separate from AXWindowOps because this is the window
// server's view, not Accessibility's: it is ordered front-to-back and only
// includes windows on the *current* Space, which AX cannot tell us.
//
// Bounds use Quartz / AX top-left space (same as CGEvent.location and
// AXUIElement frames). Do not flip — kCGWindowBounds origin is upper-left.

enum WindowServerList {

    static func linkedResizeTarget(at point: CGPoint, in order: [Entry], slack: CGFloat,
                                   ownerAllowed: (pid_t) -> Bool = { _ in true }) -> Entry? {
        // An overlay occludes the document beneath it, even when we cannot resize
        // the overlay. Never reach through it to start a linked resize.
        guard let hit = topmost(at: point, in: order.filter { ownerAllowed($0.pid) }, expandBy: slack),
              hit.layer == 0 else { return nil }
        return hit
    }

    struct Entry {
        let pid: pid_t
        /// Quartz / AX top-left global coordinates.
        let bounds: CGRect
        /// Window server layer. Normal app windows are `0`.
        let layer: Int
        let alpha: CGFloat
        let id: CGWindowID?

        init(pid: pid_t, bounds: CGRect, layer: Int, alpha: CGFloat, id: CGWindowID? = nil) {
            self.pid = pid; self.bounds = bounds; self.layer = layer; self.alpha = alpha; self.id = id
        }
    }

    /// Accessibility and the window server disagree by more than this on a real
    /// window (Electron shadow, fractional points). Hundreds of points is a miss.
    static let serverFrameTolerance: CGFloat = 24

    /// A Stage Manager thumbnail is below this. A snapped panel is not.
    static func isPanelFrame(_ rect: CGRect) -> Bool {
        rect.width >= AXWindowOps.minWritableWidth && rect.height >= AXWindowOps.minWritableHeight
    }

    /// Front-to-back. `onScreenOnly` is the current Space; otherwise every Space.
    static func windows(onScreenOnly: Bool) -> [Entry] {
        var options: CGWindowListOption = [.excludeDesktopElements]
        if onScreenOnly { options.insert(.optionOnScreenOnly) }
        let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let b = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"]
            else { return nil }
            let alpha = entry[kCGWindowAlpha as String] as? CGFloat ?? 1
            if alpha < 0.05 { return nil }
            return Entry(
                pid: pid,
                bounds: CGRect(x: x, y: y, width: w, height: h),
                layer: entry[kCGWindowLayer as String] as? Int ?? 0,
                alpha: alpha,
                id: entry[kCGWindowNumber as String] as? CGWindowID
            )
        }
    }

    /// Same value while on-screen windows keep their id, layer, and 1-point bounds.
    /// Used to skip Accessibility work when the desk has not moved.
    static func onScreenDigest() -> Int {
        var hasher = Hasher()
        for entry in windows(onScreenOnly: true) {
            hasher.combine(entry.id ?? 0)
            hasher.combine(entry.layer)
            hasher.combine(Int(entry.bounds.origin.x.rounded()))
            hasher.combine(Int(entry.bounds.origin.y.rounded()))
            hasher.combine(Int(entry.bounds.size.width.rounded()))
            hasher.combine(Int(entry.bounds.size.height.rounded()))
        }
        return hasher.finalize()
    }

    static func entry(id: CGWindowID, onScreenOnly: Bool = false) -> Entry? {
        windows(onScreenOnly: onScreenOnly).first { $0.id == id }
    }

    /// Front-to-back, current Space only, desktop elements excluded.
    /// - Parameter normalLayerOnly: When true (default), skip non-zero layers
    ///   (menus, status items, HUDs that sit above the desktop).
    static func onScreenOrder(normalLayerOnly: Bool = true) -> [Entry] {
        windows(onScreenOnly: true).filter { !normalLayerOnly || $0.layer == 0 }
    }

    /// Frontmost on-screen window whose bounds (optionally expanded) contain `point`.
    /// Skips tiny layers (menus, tooltips) that sit above real windows in the list.
    static func topmost(
        at point: CGPoint,
        in order: [Entry],
        expandBy slack: CGFloat = 0,
        minSize: CGFloat = 80
    ) -> Entry? {
        order.first { entry in
            guard entry.bounds.width >= minSize, entry.bounds.height >= minSize else { return false }
            return entry.bounds.insetBy(dx: -slack, dy: -slack).contains(point)
        }
    }

    /// Whether two frames describe the same window within `tolerance`.
    static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 4) -> Bool {
        abs(a.minX - b.minX) < tolerance
            && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance
            && abs(a.height - b.height) < tolerance
    }

    /// Same side of both rectangles, not two windows touching at a seam.
    /// One rectangle may be a wider Accessibility report of the same window.
    static func framesShareCorrespondingEdge(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let sameX = abs(a.minX - b.minX) < tolerance || abs(a.maxX - b.maxX) < tolerance
        let sameY = abs(a.minY - b.minY) < tolerance || abs(a.maxY - b.maxY) < tolerance
        guard sameX, sameY else { return false }
        let overlap = a.intersection(b)
        guard overlap.width > 0, overlap.height > 0 else { return false }
        let small = min(a.width * a.height, b.width * b.height)
        guard small > 0 else { return false }
        return (overlap.width * overlap.height) / small >= 0.5
    }

    /// Strict match, or the same window reported at two sizes. A thumbnail must
    /// not bind to the full window it decorates.
    static func framesShareIdentity(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 24) -> Bool {
        if framesMatch(a, b, tolerance: tolerance) { return true }
        guard framesShareCorrespondingEdge(a, b, tolerance: tolerance) else { return false }
        let small = (a.width * a.height) <= (b.width * b.height) ? a : b
        let large = small.equalTo(a) ? b : a
        if !isPanelFrame(small), isPanelFrame(large) { return false }
        return true
    }

    /// Window-server bounds win when the two reports disagree.
    static func occupancyFrame(accessibility: CGRect, server: CGRect?) -> CGRect {
        guard let server, !framesMatch(accessibility, server, tolerance: serverFrameTolerance) else {
            return accessibility
        }
        return server
    }

    /// Final AX write is real only when the window server landed on the same rect.
    /// `server == nil` means this process could not see a window-server window.
    static func serverWriteLanded(requested: CGRect, accessibility: CGRect, server: CGRect?) -> Bool {
        guard framesMatch(accessibility, requested, tolerance: 4) else { return false }
        guard let server else { return true }
        if framesMatch(server, requested, tolerance: serverFrameTolerance) { return true }
        // Electron windows often report a shadow or title-bar inset. Same size
        // with a small origin drift is a landed write. A different size is not.
        let sizeMatches = abs(server.width - requested.width) <= serverFrameTolerance
            && abs(server.height - requested.height) <= serverFrameTolerance
        let originClose = abs(server.minX - requested.minX) <= 64
            && abs(server.minY - requested.minY) <= 64
        return sizeMatches && originClose
    }

    static func bestEntry(matching frame: CGRect, pid: pid_t, in entries: [Entry], tolerance: CGFloat = 24) -> Entry? {
        let same = entries.filter { $0.pid == pid }
        if let strict = same.first(where: { framesMatch($0.bounds, frame, tolerance: tolerance) }) {
            return strict
        }
        return same
            .filter { framesShareIdentity($0.bounds, frame, tolerance: max(tolerance, serverFrameTolerance)) }
            .max { overlap($0.bounds, frame) < overlap($1.bounds, frame) }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let hit = a.intersection(b)
        guard hit.width > 0, hit.height > 0 else { return 0 }
        return hit.width * hit.height
    }

    /// Index of an AX window in the front-to-back order, or nil when the window
    /// server does not report it — which means it lives on another Space.
    static func zOrder(of frame: CGRect, pid: pid_t, in order: [Entry], tolerance: CGFloat = 4) -> Int? {
        if let strict = order.firstIndex(where: {
            $0.pid == pid && framesMatch($0.bounds, frame, tolerance: tolerance)
        }) {
            return strict
        }
        var best: (index: Int, area: CGFloat)?
        for (index, entry) in order.enumerated() where entry.pid == pid
            && framesShareIdentity(entry.bounds, frame, tolerance: max(tolerance, serverFrameTolerance)) {
            let area = overlap(entry.bounds, frame)
            if area > (best?.area ?? -1) { best = (index, area) }
        }
        return best?.index
    }
}
