import AppKit
import ApplicationServices

// MARK: - Auto Layout Watcher
// Detects a *stable* new on-screen window (dock launch / Stage Manager) and
// tiles when that screen has 2–4 standard windows (halves → thirds → 2×2).
//
// Menu-bar dropdowns, floating panels, and popups are filtered out via
// WindowEligibility so they never inflate the tile count or get resized.
//
// Reflow after confirmed closure/minimize, never merely because CG hides a
// window during a Stage Manager/Space transition. Spatial assignment preserves
// the surviving windows' relative positions, independently of focus order.
//
// Only windows on the *same* usable screen as the newcomer are counted, so a
// second display does not inflate the tile count.

final class AutoLayoutWatcher {

    typealias ApplyHandler = (_ windows: [AXUIElement], _ frames: [CGRect], _ screen: CGRect) -> Void

    // Injectable reads let tests reproduce delayed AX registration without moving real windows.
    var snapshotProvider: (() -> [Entry])?
    var eligibilityProvider: ((Entry) -> Bool)?
    var resolutionProvider: (([Entry], CGRect) -> Resolution)?
    var screenProvider: ((CGRect) -> CGRect)?
    var liveWindowCountProvider: ((pid_t) -> Int?)?

    private var timer: Timer?
    private var knownWindowIDs: Set<CGWindowID> = []
    private var knownEntries: [Entry] = []
    private var seenWindowIDs: Set<CGWindowID> = []
    private var reflowOnReturnIDs: Set<CGWindowID> = []
    private var pendingRemoved: [Entry] = []
    private var isPrimed = false
    private var onApply: ApplyHandler?
    private var suspendedUntil: Date = .distantPast
    private var discardNewWindowsDuringSuspension = false

    /// Candidate new window IDs waiting to prove they are stable.
    private var pendingAdded: Set<CGWindowID> = []
    private var pendingAddedSince: Date?
    /// Same window set was just tiled. Ignore the echo of our own move.
    private var lastAppliedIDs: Set<CGWindowID> = []
    private var lastAppliedAt: Date = .distantPast

    /// Ignore auto-layout for this long after a gesture commit (avoids fighting
    /// the user mid-snap).
    var cooldown: TimeInterval = 1.0

    /// A newly seen window must stick around this long before we tile.
    /// Short enough to avoid a visible "thinking" pause; long enough to ignore
    /// CGWindowList flicker.
    var settleDelay: TimeInterval = 0.35

    func start(onApply: @escaping ApplyHandler, onSolo: ((AXUIElement, CGRect) -> Void)? = nil) {
        // onSolo kept in the signature for call-site compatibility; unused.
        _ = onSolo
        self.onApply = onApply
        knownEntries = currentEntries()
        knownWindowIDs = Set(knownEntries.map(\.id))
        seenWindowIDs = knownWindowIDs
        reflowOnReturnIDs = []
        pendingRemoved = []
        pendingAdded = []
        pendingAddedSince = nil
        lastAppliedIDs = []
        lastAppliedAt = .distantPast
        isPrimed = true
        timer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onApply = nil
        isPrimed = false
        knownWindowIDs = []
        knownEntries = []
        seenWindowIDs = []
        reflowOnReturnIDs = []
        pendingRemoved = []
        pendingAdded = []
        pendingAddedSince = nil
        lastAppliedIDs = []
        lastAppliedAt = .distantPast
    }

    func suspendBriefly() {
        suspend(for: cooldown)
    }

    func suspend(for duration: TimeInterval, discardNewWindows: Bool = false) {
        discardNewWindowsDuringSuspension = discardNewWindows
        suspendedUntil = Date().addingTimeInterval(duration)
        pendingAdded = []
        pendingRemoved = []
        pendingAddedSince = nil
    }

    // MARK: - Poll

    func tick(at now: Date = Date()) {
        guard isPrimed else { return }

        let snapshot = currentEntries()
        let ids = Set(snapshot.map(\.id))
        let added = ids.subtracting(knownWindowIDs)
        let removed = knownWindowIDs.subtracting(ids)
        let previous = knownEntries
        defer { knownEntries = snapshot; seenWindowIDs.formUnion(ids) }
        if now < suspendedUntil && discardNewWindowsDuringSuspension {
            knownWindowIDs = ids
            return
        }

        // Drop pending candidates that vanished; accept ones that stayed.
        if !pendingAdded.isEmpty {
            pendingAdded = pendingAdded.intersection(ids)
            if pendingAdded.isEmpty && pendingRemoved.isEmpty {
                pendingAddedSince = nil
            }
        }

        if !added.isEmpty {
            // Only care about added IDs that look like real tileable windows.
            let realAdds = Set(
                snapshot
                    .filter { added.contains($0.id)
                        && (!seenWindowIDs.contains($0.id) || reflowOnReturnIDs.contains($0.id))
                        && isTileableCG($0) }
                    .map(\.id)
            )
            if !realAdds.isEmpty {
                pendingAddedSince = now
                pendingAdded.formUnion(realAdds)
            }
        }

        // Entire groups leaving/reappearing are Stage/Space changes, not new
        // layouts. Only close gaps when at least one old window survives.
        if !removed.isEmpty && ids.isDisjoint(with: knownWindowIDs) {
            pendingAdded = []
            pendingRemoved = []
            pendingAddedSince = nil
        } else if !removed.isEmpty {
            let realRemovals = previous.filter { removed.contains($0.id) && isTileableCG($0) }
            if !realRemovals.isEmpty {
                pendingRemoved.append(contentsOf: realRemovals)
                pendingAddedSince = now
            }
        }
        pendingRemoved.removeAll { ids.contains($0.id) }

        // Remember membership separately from z-order. Focus alone is not a layout event.
        knownWindowIDs = ids

        // Only the newcomer's own motion delays the tile. Movement of windows
        // already on the desk used to reset this timer forever.
        if pendingAddedSince != nil, snapshot.contains(where: { current in
            guard pendingAdded.contains(current.id),
                  let old = previous.first(where: { $0.id == current.id }) else { return false }
            return !WindowServerList.framesMatch(old.axBounds, current.axBounds, tolerance: 12)
        }) {
            pendingAddedSince = now
        }

        guard now >= suspendedUntil else { return }

        guard let since = pendingAddedSince,
              now.timeIntervalSince(since) >= settleDelay,
              !pendingAdded.isEmpty || !pendingRemoved.isEmpty
        else { return }

        // Hidden Stage Manager windows still exist in AX. Do not expand their
        // neighbours just because the window server stopped displaying them.
        let confirmedRemovals = pendingRemoved.filter { entry in
            guard let count = liveWindowCount(entry.pid) else { return false }
            let remaining = snapshot.filter { $0.pid == entry.pid }.count
            return count <= remaining
        }
        // Record only individually verified removals, even when the survivors
        // already occupy their destination and no AX write will be necessary.
        reflowOnReturnIDs.formUnion(confirmedRemovals.map(\.id))
        if pendingAdded.isEmpty && !pendingRemoved.isEmpty {
            guard !confirmedRemovals.isEmpty else {
                if now.timeIntervalSince(since) >= 2.5 {
                    pendingRemoved = []; pendingAddedSince = nil
                }
                return
            }
            pendingRemoved = confirmedRemovals
        }

        // CG can report a restored window before AX exposes its handle. Keep
        // the event pending until every candidate resolves, but bound retries.
        let complete = tryTile(snapshot, requiringNewIDs: pendingAdded, at: now)
        if complete || now.timeIntervalSince(since) >= 2.5 {
            if !complete { Logger.log("auto-layout abandoned — AX windows not ready", subsystem: "layout") }
            pendingAdded = []
            pendingRemoved = []
            pendingAddedSince = nil
        }
    }

    private func liveWindowCount(_ pid: pid_t) -> Int? {
        if let liveWindowCountProvider { return liveWindowCountProvider(pid) }
        guard NSRunningApplication(processIdentifier: pid) != nil else { return 0 }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid),
            kAXWindowsAttribute as CFString, &value) == .success,
            let windows = value as? [AXUIElement] else { return nil }
        return windows.filter(AXWindowOps.isStandardWindow).count
    }

    private func tryTile(_ snapshot: [Entry], requiringNewIDs newIDs: Set<CGWindowID>, at now: Date) -> Bool {
        // Anchor the screen to a newly appeared window so we only retile that display.
        let removedScreen = pendingRemoved.first.map {
            screenProvider?($0.axBounds) ?? WindowRuntime.usableScreen(containing: $0.axBounds)
        }
        guard let newcomer = snapshot.first(where: { newIDs.contains($0.id) && isTileableCG($0) })
                ?? (newIDs.isEmpty ? snapshot.first(where: { entry in
                    guard isTileableCG(entry) else { return false }
                    let candidateScreen = screenProvider?(entry.axBounds) ?? WindowRuntime.usableScreen(containing: entry.axBounds)
                    return candidateScreen == removedScreen
                }) : nil)
        else { return true }

        let screen = screenProvider?(newcomer.axBounds) ?? WindowRuntime.usableScreen(containing: newcomer.axBounds)
        guard screen != .zero else { return true }

        // Resolve AX and drop popups / accessory apps / non-resizable floaters.
        let resolution = resolutionProvider?(snapshot, screen) ?? resolveTileable(from: snapshot, on: screen)
        guard resolution.unresolvedIDs.isEmpty else { return false }
        let resolved = resolution.windows.sorted { $0.entry.id < $1.entry.id }
        // One window stays where it is. Fullscreen of a lone survivor is only
        // the explicit minimize gesture, not a window-list flicker.
        guard (2...AutoLayoutEngine.maxTileCount).contains(resolved.count) else {
            if resolved.count == 1 {
                Logger.log("auto-layout skip — single window stays put", subsystem: "layout")
            }
            return true
        }

        // At least one settled new ID must still be among the tileable set.
        let resolvedIDs = Set(resolved.map(\.entry.id))
        guard newIDs.isEmpty || !newIDs.isDisjoint(with: resolvedIDs) else {
            Logger.log("auto-layout skip — newcomer not tileable", subsystem: "layout")
            return true
        }
        if resolvedIDs == lastAppliedIDs, now.timeIntervalSince(lastAppliedAt) < 2.5 {
            Logger.log("auto-layout skip — same windows just tiled", subsystem: "layout")
            return true
        }

        let gap = ReLaySettings.layoutPadding
        let currentFrames = resolved.map { $0.entry.axBounds }
        let established = resolved.filter { !newIDs.contains($0.entry.id) }.map { $0.entry.axBounds }
        let preserveVerticalPair = resolved.count == 3 && established.count == 2
            && abs(established[0].midY - established[1].midY) / max(1, screen.height)
                > abs(established[0].midX - established[1].midX) / max(1, screen.width)
        let spatial = newIDs.isEmpty || preserveVerticalPair
        let proposed = spatial
            ? WindowLayoutPlanner.frames(plan: .spatial(currentFrames),
                minimumSizes: resolved.map { AXWindowOps.minimumSize(for: $0.window) }, in: screen, gap: gap)
            : AutoLayoutEngine.frames(for: resolved.count, in: screen, gap: gap, centerX: WindowRuntime.tileCenterX(for: screen))
        guard let frames = proposed,
              frames.count == resolved.count
        else { return true }

        // Skip if the desk already matches the target tile (within tolerance).
        let order = spatial ? Array(resolved.indices)
            : AutoLayoutEngine.spatialOrder(current: currentFrames, targets: frames,
                newcomers: Set(resolved.indices.filter { newIDs.contains(resolved[$0].entry.id) }))
        let ordered = order.map { resolved[$0] }
        reflowOnReturnIDs.subtract(newIDs)
        if alreadyTiled(ordered.map(\.entry), frames: frames) {
            Logger.log("auto-layout skip — already tiled", subsystem: "layout")
            return true
        }

        // Geometry, not focus order, owns slot assignment.
        let windows = ordered.map(\.window)
        Logger.log("auto-layout tile count=\(windows.count)", subsystem: "layout")
        lastAppliedIDs = resolvedIDs
        lastAppliedAt = now
        onApply?(Array(windows), frames, screen)
        suspendBriefly()
        return true
    }

    private func alreadyTiled(_ entries: [Entry], frames: [CGRect], tolerance: CGFloat = 24) -> Bool {
        // Entries and frames are already in matching spatial order.
        let ordered = entries
        guard ordered.count == frames.count else { return false }
        for (entry, frame) in zip(ordered, frames) {
            if abs(entry.axBounds.minX - frame.minX) > tolerance
                || abs(entry.axBounds.minY - frame.minY) > tolerance
                || abs(entry.axBounds.width - frame.width) > tolerance
                || abs(entry.axBounds.height - frame.height) > tolerance {
                return false
            }
        }
        return true
    }

    private func isTileableCG(_ entry: Entry) -> Bool {
        if let eligibilityProvider { return eligibilityProvider(entry) }
        let screen = WindowRuntime.usableScreen(containing: entry.axBounds)
        guard screen != .zero else { return false }
        return WindowEligibility.isTileableCGEntry(
            pid: entry.pid, bounds: entry.axBounds, on: screen
        )
    }

    struct Resolved {
        let entry: Entry
        let window: AXUIElement
    }

    struct Resolution {
        let windows: [Resolved]
        let unresolvedIDs: Set<CGWindowID>
    }

    /// Front-to-back tileable windows on `screen`. Non-tileable overlays are
    /// skipped — they keep their original size and never take a tile slot.
    private func resolveTileable(from snapshot: [Entry], on screen: CGRect) -> Resolution {
        var result: [Resolved] = []
        var unresolvedIDs = Set<CGWindowID>()
        for entry in snapshot {
            guard WindowEligibility.isTileableCGEntry(
                pid: entry.pid, bounds: entry.axBounds, on: screen
            ) else { continue }

            guard let win = AXWindowOps.window(pid: entry.pid, matching: entry.axBounds)
                    ?? AXWindowOps.window(pid: entry.pid, matching: entry.axBounds, tolerance: 24)
            else { unresolvedIDs.insert(entry.id); continue }

            guard WindowEligibility.isTileableWindow(win, on: screen) else { continue }
            if result.contains(where: { CFEqual($0.window, win) }) { continue }
            result.append(Resolved(entry: entry, window: win))
            // Resolve one extra so five windows are not accidentally treated as four.
            if result.count > AutoLayoutEngine.maxTileCount { break }
        }
        return Resolution(windows: result, unresolvedIDs: unresolvedIDs)
    }

    // MARK: - CG snapshot

    struct Entry {
        let id: CGWindowID
        let pid: pid_t
        let axBounds: CGRect
    }

    private func currentWindowIDs() -> Set<CGWindowID> {
        Set(currentEntries().map(\.id))
    }

    private func currentEntries() -> [Entry] {
        if let snapshotProvider { return snapshotProvider() }
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []

        let ownPID = ProcessInfo.processInfo.processIdentifier

        return info.compactMap { dict in
            guard let id = dict[kCGWindowNumber as String] as? CGWindowID,
                  let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  let b = dict[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"],
                  w >= 80, h >= 80
            else { return nil }
            if let layer = dict[kCGWindowLayer as String] as? Int, layer != 0 {
                return nil
            }
            if let alpha = dict[kCGWindowAlpha as String] as? CGFloat, alpha < 0.05 {
                return nil
            }
            // Cheap early reject: accessory / menu-bar apps never tile.
            guard WindowEligibility.isRegularApp(pid: pid) else { return nil }
            return Entry(id: id, pid: pid, axBounds: CGRect(x: x, y: y, width: w, height: h))
        }
    }
}
