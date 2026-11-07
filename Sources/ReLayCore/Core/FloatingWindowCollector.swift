import AppKit
import ApplicationServices

/// Metadata only: never changes a floating window's frame, level, or Space.
enum FloatingWindowCollector {
    static func representsDocument(serverBounds: CGRect, nativeBounds: CGRect?) -> Bool {
        AXWindowOps.isWritableFrame(serverBounds)
            && (nativeBounds.map { WindowServerList.framesMatch(serverBounds, $0) } ?? false)
    }
    static func needsRefresh(cachedLayer: Int, layer: Int, retryAfter: TimeInterval?, now: TimeInterval) -> Bool {
        cachedLayer != layer || (retryAfter.map { now >= $0 } ?? false)
    }
    struct Obstacle {
        let window: AXUIElement
        let frame: CGRect
    }
    struct Snapshot {
        let obstacles: [Obstacle]
        let documents: [WindowServerList.Entry]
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
        var obstacles: [Obstacle] = [], documents: [WindowServerList.Entry] = []
        var allowedOwners: [pid_t: Bool] = [:]
        for entry in order {
            guard entry.pid != ownPID, !entry.bounds.isEmpty else { continue }
            let allowed = allowedOwners[entry.pid] ?? WindowEligibility.isTileableApp(pid: entry.pid)
            allowedOwners[entry.pid] = allowed
            guard allowed else { continue }
            var floating: AXUIElement?
            var document = false
            if let id = entry.id, let saved = cache[id],
               !needsRefresh(cachedLayer: saved.layer, layer: entry.layer, retryAfter: saved.retryAfter, now: now) {
                floating = saved.floating
                document = saved.visibleDocument
                if saved.document, let window = saved.documentWindow,
                   !WindowServerList.framesMatch(saved.bounds, entry.bounds, tolerance: 2) {
                    document = representsDocument(serverBounds: entry.bounds, nativeBounds: AXWindowOps.frame(window))
                    cache[id] = Cached(layer: saved.layer, retryAfter: document ? nil : now + 0.5, floating: saved.floating,
                        document: true, documentWindow: window, bounds: entry.bounds, visibleDocument: document)
                }
            } else {
                if let window = AXWindowOps.window(pid: entry.pid, matching: entry.bounds, includeUnmanaged: true) {
                    if AXWindowOps.isFloatingWindow(window, layer: entry.layer) { floating = window }
                    else { document = entry.layer == 0 && AXWindowOps.isGestureWindow(window) }
                    if let id = entry.id {
                        cache[id] = Cached(layer: entry.layer, retryAfter: nil, floating: floating, document: document,
                            documentWindow: document ? window : nil, bounds: entry.bounds, visibleDocument: document)
                    }
                } else if let id = entry.id {
                    cache[id] = Cached(layer: entry.layer, retryAfter: now + 0.5, floating: nil, document: false,
                        documentWindow: nil, bounds: entry.bounds, visibleDocument: false)
                }
            }
            if let floating { obstacles.append(Obstacle(window: floating, frame: entry.bounds)) }
            // Stage Manager's miniature representations are not live documents,
            // even if the same ID was classified while its stage was active.
            else if document && AXWindowOps.isWritableFrame(entry.bounds) { documents.append(entry) }
        }
        return Snapshot(obstacles: obstacles, documents: documents)
    }

    static func frames(on screen: CGRect, excluding windows: [AXUIElement]) -> [CGRect] {
        snapshot().obstacles.filter { obstacle in
            !obstacle.frame.intersection(screen).isEmpty
                && !windows.contains { CFEqual($0, obstacle.window) }
        }.map(\.frame)
    }
}
