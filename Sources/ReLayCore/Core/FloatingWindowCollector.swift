import AppKit
import ApplicationServices

/// Metadata only: never changes a floating window's frame, level, or Space.
enum FloatingWindowCollector {
    static func representsDocument(serverBounds: CGRect, nativeBounds: CGRect?) -> Bool {
        AXWindowOps.isWritableFrame(serverBounds)
            && (nativeBounds.map { WindowServerList.framesShareIdentity(serverBounds, $0) } ?? false)
    }

    /// A large window that did not classify is asked again. A classified window,
    /// and a small menu that resolved, stay cached.
    static func retryAfterClassification(floating: Bool, document: Bool, serverBounds: CGRect, now: TimeInterval) -> TimeInterval? {
        if floating || document { return nil }
        return WindowServerList.isPanelFrame(serverBounds) ? now + 0.5 : nil
    }
    static func needsRefresh(cachedLayer: Int, layer: Int, retryAfter: TimeInterval?, now: TimeInterval) -> Bool {
        cachedLayer != layer || (retryAfter.map { now >= $0 } ?? false)
    }
    struct Obstacle {
        let window: AXUIElement
        let frame: CGRect
        var id: CGWindowID? = nil
    }
    struct Snapshot {
        let obstacles: [Obstacle]
        let documents: [WindowServerList.Entry]
        var unboundPanels: [(id: CGWindowID?, frame: CGRect)] = []

        func reservedFrames() -> [CGRect] {
            obstacles.map(\.frame) + unboundPanels.map(\.frame)
        }
    }
    private struct Cached {
        let layer: Int
        let retryAfter: TimeInterval?
        let floating: AXUIElement?
        let document: Bool
        let documentWindow: AXUIElement?
        let bounds: CGRect
        let visibleDocument: Bool
    }
    private static var cache: [CGWindowID: Cached] = [:]

    static func snapshot() -> Snapshot {
        let now = ProcessInfo.processInfo.systemUptime
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let order = WindowServerList.onScreenOrder(normalLayerOnly: false)
        let liveIDs = Set(order.compactMap(\.id))
        cache = cache.filter { liveIDs.contains($0.key) }
        let obstacles: [Obstacle] = []
        var documents: [WindowServerList.Entry] = []
        var unboundPanels: [(id: CGWindowID?, frame: CGRect)] = []
        var allowedOwners: [pid_t: Bool] = [:]
        for entry in order {
            guard entry.pid != ownPID, !entry.bounds.isEmpty else { continue }
            let allowed = allowedOwners[entry.pid] ?? WindowEligibility.isTileableApp(pid: entry.pid)
            allowedOwners[entry.pid] = allowed
            guard allowed else { continue }
            // Elevated panels and inset cards (passkey, quick chat) float on top.
            // They are not peers and they do not carve a hole in the desk.
            let screen = WindowRuntime.usableScreen(containing: entry.bounds)
            if entry.layer != 0 || WindowEligibility.isInsetOverlay(entry.bounds, on: screen) {
                continue
            }
            var floating: AXUIElement?
            var resolved: AXUIElement?
            var document = false
            if let id = entry.id, let saved = cache[id],
               !needsRefresh(cachedLayer: saved.layer, layer: entry.layer, retryAfter: saved.retryAfter, now: now) {
                floating = saved.floating
                resolved = saved.documentWindow ?? saved.floating
                document = saved.visibleDocument
                if saved.document, let window = saved.documentWindow,
                   !WindowServerList.framesMatch(saved.bounds, entry.bounds, tolerance: 2) {
                    document = representsDocument(serverBounds: entry.bounds, nativeBounds: AXWindowOps.frame(window))
                    cache[id] = Cached(layer: saved.layer, retryAfter: document ? nil : now + 0.5, floating: saved.floating,
                        document: true, documentWindow: window, bounds: entry.bounds, visibleDocument: document)
                }
            } else if let window = AXWindowOps.window(pid: entry.pid, matching: entry.bounds, includeUnmanaged: true) {
                resolved = window
                if AXWindowOps.isFloatingWindow(window, layer: entry.layer)
                    || WindowEligibility.isServerPanel(bounds: entry.bounds, layer: entry.layer) {
                    floating = window
                } else {
                    document = entry.layer == 0 && AXWindowOps.isGestureWindow(window)
                }
                if let id = entry.id {
                    cache[id] = Cached(
                        layer: entry.layer,
                        retryAfter: retryAfterClassification(floating: floating != nil, document: document,
                            serverBounds: entry.bounds, now: now),
                        floating: floating, document: document,
                        documentWindow: document ? window : nil, bounds: entry.bounds, visibleDocument: document)
                }
            } else if let id = entry.id {
                cache[id] = Cached(layer: entry.layer, retryAfter: now + 0.5, floating: nil, document: false,
                    documentWindow: nil, bounds: entry.bounds, visibleDocument: false)
            }
            if floating != nil {
                // AX floating panel on layer 0. Leave it where the app put it.
            } else if document && AXWindowOps.isWritableFrame(entry.bounds) {
                // Stage Manager's miniature representations are not live documents,
                // even if the same ID was classified while its stage was active.
                // A document is not also an obstacle: reserving its own server rect
                // makes the next layout chase the window it just moved.
                documents.append(entry)
            } else if resolved == nil, entry.layer == 0, WindowServerList.isPanelFrame(entry.bounds) {
                // On-screen layer-0 panel with no Accessibility window yet.
                // Thumbnails stay below the floor. Elevated panels are skipped above.
                unboundPanels.append((entry.id, entry.bounds))
            }
        }
        return Snapshot(obstacles: obstacles, documents: documents, unboundPanels: unboundPanels)
    }

    static func frames(on screen: CGRect, excluding windows: [AXUIElement]) -> [CGRect] {
        let moving = Set(windows.compactMap { AXWindowOps.serverWindowID(for: $0) })
        let snapshot = snapshot()
        var frames: [CGRect] = []
        func accept(_ frame: CGRect, id: CGWindowID?) -> Bool {
            guard !frame.intersection(screen).isEmpty else { return false }
            if let id, moving.contains(id) { return false }
            return !frames.contains { WindowServerList.framesMatch($0, frame, tolerance: 4) }
        }
        for obstacle in snapshot.obstacles {
            if windows.contains(where: { CFEqual($0, obstacle.window) }) { continue }
            if accept(obstacle.frame, id: obstacle.id) { frames.append(obstacle.frame) }
        }
        for panel in snapshot.unboundPanels where accept(panel.frame, id: panel.id) {
            frames.append(panel.frame)
        }
        return frames
    }
}
