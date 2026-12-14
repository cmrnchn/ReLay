import Cocoa
import ApplicationServices

/// Usable geometry is a snapshot for one gesture, not a per-scroll query.
struct GestureScreenCache {
    private var cached: CGRect?

    mutating func screen(for phase: WindowIntent.Phase, startFrame: CGRect,
                         resolve: (CGRect) -> CGRect) -> CGRect {
        if phase == .began {
            cached = startFrame == .zero ? .zero : resolve(startFrame)
        }
        return cached ?? .zero
    }

    mutating func reset() { cached = nil }
}

// MARK: - Window Runtime
// Orchestrator: receive intent → resolve window → ask policy → call AX.
// No AX logic. No heuristics. No persistence. No singleton.

public final class WindowRuntime: EventTapCaptureDelegate {

    private let capture: EventTapCapture
    private var state:          State  = State()
    private var activeBundleID: String = ""
    private var gestureScreen = GestureScreenCache()
    private var config:         Config

    private var snapTargetOverlay: NSWindow?
    private let edgeResize = EdgeResizeCoordinator()
    private var edgeResizeActive = false
    private let dividers = DividerSliderController()
    private let autoLayout = AutoLayoutWatcher()
    private let floatingReflow = FloatingReflowWatcher()

    /// Peer stashed when entering fullscreen — frame is the pre-minimize geometry.
    private struct StashedPeer {
        let window: AXUIElement
        let frame: CGRect
    }

    /// Windows we minimized when entering fullscreen — restored on the way back down.
    private var minimizedForFullscreen: [StashedPeer] = []

    public init(config: Config = .load()) {
        self.config  = config
        self.capture = EventTapCapture()
        setupPreview()
        capture.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadConfig),
            name: ReLaySettings.settingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLayoutLibraryApplied),
            name: .relayLayoutApplied,
            object: nil
        )
    }

    @objc private func reloadConfig() {
        config = Config.load()
        syncAutoLayout()
    }

    @objc private func handleLayoutLibraryApplied() {
        // Long enough that Stage Manager / panel dismiss flicker can't undo Apply.
        autoLayout.suspend(for: 3.0)
    }

    public func start() throws {
        dividers.hideAll()
        try capture.start()
        syncAutoLayout()
    }

    public func stop() {
        gestureScreen.reset()
        LayoutMotion.cancelAnimations()
        capture.stop()
        autoLayout.stop()
        floatingReflow.stop()
        dividers.hideAll()
    }

    private func syncAutoLayout() {
        autoLayout.stop()
        floatingReflow.stop()
        guard ReLaySettings.autoLayoutEnabled else {
            Logger.log("auto-layout watcher off", subsystem: "layout")
            return
        }
        autoLayout.start(
            onApply: { [weak self] windows, frames, screen in
                self?.applyAutoLayout(windows: windows, frames: frames, screen: screen)
            },
            onSolo: { [weak self] window, screen in
                self?.expandToFullscreen(window, on: screen)
            }
        )
        floatingReflow.start()
        Logger.log("auto-layout watcher on", subsystem: "layout")
    }

    // MARK: - Capture → Reduce → Policy → Execute

    func didReceive(_ intent: WindowIntent) {
        let window: AXUIElement?
        if intent.phase == .began {
            // Freeze old motion before acquiring this gesture's starting geometry.
            LayoutMotion.cancelAnimations()
            autoLayout.suspendBriefly()
            let ts = ProcessInfo.processInfo.systemUptime
            let hitTestWindow = TitleBarHitTest.windowForGesture(at: intent.location)
            // A failed title-bar hit is not permission to snap a different,
            // focused document behind a floating panel.
            window = hitTestWindow
            let windowTitle = window.flatMap { AXWindowOps.title($0) } ?? "nil"
            let source = hitTestWindow != nil ? "hitTest" : "none"
            Logger.log("gesture began: got window from \(source), title=\(windowTitle) ts=\(String(format: "%.3f", ts))", subsystem: "input")
        } else {
            window = state.activeWindow
            if intent.phase == .changed { autoLayout.suspendBriefly() }
        }
        let startFrame: CGRect
        if intent.phase == .began, let window {
            startFrame = AXWindowOps.frame(window) ?? .zero
        } else {
            startFrame = state.startFrame
        }
        // Stage Manager geometry is resolved once and stays stable until reset.
        let screen = gestureScreen.screen(for: intent.phase, startFrame: startFrame,
                                          resolve: Self.usableScreen)
        defer {
            if intent.phase == .ended || intent.phase == .cancelled {
                gestureScreen.reset()
            }
        }

        // Read the layout off the screen instead of remembering what we last
        // did: the window may have been moved by hand, resized by its app, or
        // placed by us as somebody else's companion.
        if intent.phase == .began, let window {
            activeBundleID = AXWindowOps.bundleID(for: window)
            state.layout = LayoutFrameResolver.layout(
                matching: startFrame, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)
            )
        }
        let allowCenter = intent.phase == .began
            ? Self.visibleWindowCount(on: screen) <= 1
            : state.allowCenter
        let input  = Input(dx: intent.dx, dy: intent.dy,
                           phase: intent.phase, window: window,
                           screenFrame: screen, startFrame: startFrame,
                           allowCenter: allowCenter, centerX: Self.tileCenterX(for: screen))
        let prev = state
        state    = reduce(state, input, config: config)
        apply(prev: prev, curr: state)
    }

    @discardableResult
    func didReceiveEdgeResize(_ event: EdgeResizeEvent) -> Bool {
        switch event {
        case .began(let location):
            LayoutMotion.cancelAnimations()
            edgeResizeActive = edgeResize.begin(at: location)
            if edgeResizeActive {
                // Keep auto-layout from retile-fighting while the user is dragging.
                autoLayout.suspendBriefly()
            }
            return edgeResizeActive
        case .changed:
            guard edgeResizeActive else { return false }
            edgeResize.update()
            autoLayout.suspendBriefly()
            return true
        case .ended:
            guard edgeResizeActive else { return false }
            edgeResizeActive = false
            edgeResize.end()
            autoLayout.suspendBriefly()
            return false
        }
    }

    // MARK: - Apply

    private func apply(prev: State, curr: State) {
        if curr.hasCommitted && !prev.hasCommitted {
            // No window left to act on — drop the gesture rather than keeping a
            // committed state that the next gesture would inherit.
            guard let window = curr.activeWindow else {
                dismissPreview(animated: false)
                resetGestureState(preservingLayout: prev.layout, floatingFrame: curr.floatingFrame)
                return
            }

            // Minimize path — send window to dock, never close the app
            if curr.shouldMinimize {
                dismissPreview(animated: false)
                if WindowMutabilityPolicy.decision(for: activeBundleID) == .allow {
                    let screen = gestureScreen.screen(for: .changed, startFrame: curr.startFrame,
                                                      resolve: Self.usableScreen)
                    // Capture peers before minimize so CG still lists them.
                    let peers = screen == .zero ? [] : otherWindows(excluding: window, on: screen)
                    AXWindowOps.minimize(window)
                    performSnapHaptic()
                    autoLayout.suspendBriefly()
                    dividers.hideAll()
                    if peers.count == 1 {
                        expandToFullscreen(peers[0], on: screen)
                    }
                }
                resetGestureState(preservingLayout: .floating, floatingFrame: curr.floatingFrame)
                return
            }

            commitPreview(to: curr.targetFrame)
            // Only record the new layout if the window was actually moved.
            var committedLayout = prev.layout
            if WindowMutabilityPolicy.decision(for: activeBundleID) == .allow {
                rememberSnappedWindow(window)
                let screen = gestureScreen.screen(for: .changed, startFrame: curr.startFrame,
                                                  resolve: Self.usableScreen)
                // Snapshot companions before the primary grows — CG/AX matching
                // is more reliable against the pre-fullscreen geometry.
                let peers = otherWindows(excluding: window, on: screen)
                let companionRegion = LayoutFrameResolver.companionFrames(
                    for: curr.layout, count: 1, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)
                )
                var arrangedPeers = false
                if (1...3).contains(peers.count), !companionRegion.isEmpty,
                   !Self.shouldRestoreMinimized(from: prev.layout, to: curr.layout) {
                    let group = [window] + peers
                    let plan = WindowLayoutPlanner.Plan.companions(curr.layout)
                    guard let targets = WindowLayoutPlanner.frames(plan: plan,
                        minimumSizes: group.map { AXWindowOps.minimumSize(for: $0) },
                        maximumSizes: group.map { AXWindowOps.maximumSize(for: $0) },
                        fallbackFrames: group.compactMap { AXWindowOps.frame($0) },
                        in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)),
                        LayoutMotion.apply(windows: group, frames: targets,
                            duration: config.snapDuration, animated: ReLaySettings.snapAnimateEnabled,
                            screenHeight: NSScreen.screens.first?.frame.height ?? 0,
                            plan: plan, screen: screen)
                    else {
                        dismissPreview(animated: false)
                        resetGestureState(preservingLayout: prev.layout, floatingFrame: curr.floatingFrame)
                        return
                    }
                    arrangedPeers = true
                } else {
                    guard LayoutMotion.apply(windows: [window], frames: [curr.targetFrame], duration: config.snapDuration,
                        animated: ReLaySettings.snapAnimateEnabled,
                        screenHeight: NSScreen.screens.first?.frame.height ?? 0, screen: screen) else {
                        AXWindowOps.setFrame(window, curr.startFrame)
                        dismissPreview(animated: false)
                        resetGestureState(preservingLayout: prev.layout, floatingFrame: curr.floatingFrame)
                        return
                    }
                }
                committedLayout = curr.layout
                performSnapHaptic()
                autoLayout.suspendBriefly()

                if Self.shouldMinimizeOthers(from: prev.layout, to: curr.layout) {
                    dividers.hideAll()
                    minimizedForFullscreen = peers.map { peer in
                        StashedPeer(window: peer, frame: AXWindowOps.frame(peer) ?? .zero)
                    }
                    for peer in peers {
                        let ok = AXWindowOps.minimize(peer)
                        if !ok {
                            Logger.log("minimize peer failed", subsystem: "layout")
                        }
                    }
                    Logger.log(
                        "fullscreen clear: minimized \(peers.count) peer(s) from \(prev.layout)",
                        subsystem: "layout"
                    )
                } else if Self.shouldRestoreMinimized(from: prev.layout, to: curr.layout) {
                    restoreMinimizedCompanions(primary: window, layout: curr.layout, screen: screen)
                } else if !arrangedPeers {
                    applyCompanionLayouts(primary: window, layout: curr.layout, screen: screen, peers: peers)
                }
            }
            resetGestureState(preservingLayout: committedLayout, floatingFrame: curr.floatingFrame)
            return
        }

        if curr.shouldRevert {
            // The gesture never moved the real window — only the overlay — so a
            // revert is a no-op unless something else moved it meanwhile.
            if let window = curr.activeWindow,
               !curr.startFrame.isEmpty,
               WindowMutabilityPolicy.decision(for: activeBundleID) == .allow,
               let live = AXWindowOps.frame(window), live != curr.startFrame {
                AXWindowOps.setFrame(window, curr.startFrame)
            }
            dismissPreview(animated: true)
            resetGestureState(preservingLayout: curr.layout, floatingFrame: curr.floatingFrame)
            return
        }

        guard curr.activeWindow != nil else { return }

        if curr.progress > 0 {
            updatePreview(from: curr.startFrame, to: curr.targetFrame, progress: curr.progress)
        }
    }

    private func performSnapHaptic() {
        guard ReLaySettings.hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// After a snap, fit all peers on desks of up to four windows into the leftover region.
    private func applyCompanionLayouts(primary: AXUIElement, layout: WindowLayoutState, screen: CGRect,
                                       peers capturedPeers: [AXUIElement]? = nil) {
        guard screen != .zero else { return }
        let peers = capturedPeers ?? otherWindows(excluding: primary, on: screen)
        let companions = peers.count <= 3 ? peers : Array(peers.prefix(1))
        let frames = LayoutFrameResolver.companionFrames(
            for: layout, count: companions.count, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)
        )
        guard !frames.isEmpty, frames.count == companions.count else { return }
        let height = NSScreen.screens.first?.frame.height ?? 0
        LayoutMotion.apply(
            windows: companions,
            frames: frames,
            duration: config.snapDuration * 0.85,
            animated: ReLaySettings.snapAnimateEnabled,
            screenHeight: height
        )
        let delay = ReLaySettings.snapAnimateEnabled ? max(0.1, config.snapDuration * 0.5) : 0.04
        dividers.showLater(between: primary, and: companions[0], after: delay)
    }

    /// Any swipe that fills the screen should clear the rest of the desk.
    static func shouldMinimizeOthers(from previous: WindowLayoutState, to next: WindowLayoutState) -> Bool {
        next == .fullscreen && previous != .fullscreen
    }

    /// Leaving fill-screen restores the windows we stashed for that enlarge.
    /// First down step is two-thirds, which leaves a ⅓ slot for the companion.
    static func shouldRestoreMinimized(from previous: WindowLayoutState, to next: WindowLayoutState) -> Bool {
        previous == .fullscreen && next != .fullscreen
    }

    /// Unminimize stashed peers. The frontmost fills the leftover slot (if any);
    /// everyone else returns to their pre-minimize frame. Never N-way stack into
    /// a half — that was crushing windows to ~180pt tall.
    private func restoreMinimizedCompanions(
        primary: AXUIElement,
        layout: WindowLayoutState,
        screen: CGRect
    ) {
        let peers = minimizedForFullscreen
        minimizedForFullscreen = []
        guard !peers.isEmpty else {
            applyCompanionLayouts(primary: primary, layout: layout, screen: screen)
            return
        }

        if peers.count <= 3,
           !LayoutFrameResolver.companionFrames(for: layout, count: 1, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)).isEmpty {
            for peer in peers { AXWindowOps.unminimize(peer.window) }
            let group = [primary] + peers.map(\.window)
            let plan = WindowLayoutPlanner.Plan.companions(layout)
            if let targets = WindowLayoutPlanner.frames(plan: plan,
                minimumSizes: group.map { AXWindowOps.minimumSize(for: $0) },
                        maximumSizes: group.map { AXWindowOps.maximumSize(for: $0) },
                        fallbackFrames: group.compactMap { AXWindowOps.frame($0) },
                in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)) {
                LayoutMotion.apply(windows: group, frames: targets, duration: config.snapDuration,
                    animated: ReLaySettings.snapAnimateEnabled, screenHeight: NSScreen.screens.first?.frame.height ?? 0,
                    plan: plan, screen: screen)
            }
            // Restored peers are part of this explicit gesture, not new windows to auto-grid.
            autoLayout.suspend(for: 1.0, discardNewWindows: true)
            return
        }

        let leftover = LayoutFrameResolver.companionFrames(
            for: layout, count: 1, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)
        ).first
        var restored: [AXUIElement] = []
        var restoredFrames: [CGRect] = []

        for (index, peer) in peers.enumerated() {
            let ok = AXWindowOps.unminimize(peer.window)
            if !ok {
                Logger.log("unminimize peer failed", subsystem: "layout")
            }
            let target: CGRect?
            if index == 0, let leftover, AXWindowOps.isWritableFrame(leftover) {
                target = leftover
            } else if AXWindowOps.isWritableFrame(peer.frame) {
                target = peer.frame
            } else {
                target = nil
            }
            if let target {
                restored.append(peer.window)
                restoredFrames.append(target)
            }
        }

        if !restored.isEmpty {
            let height = NSScreen.screens.first?.frame.height ?? 0
            LayoutMotion.apply(
                windows: restored,
                frames: restoredFrames,
                duration: config.snapDuration,
                animated: ReLaySettings.snapAnimateEnabled,
                screenHeight: height
            )
            let placed = restored[0]
            let delay = ReLaySettings.snapAnimateEnabled ? max(0.12, config.snapDuration * 0.55) : 0.05
            dividers.showLater(between: primary, and: placed, after: delay)
        }
        Logger.log(
            "restored \(peers.count) peer(s) after leaving fullscreen → \(layout) (no micro-stack)",
            subsystem: "layout"
        )
    }

    /// Send every other eligible window on `screen` to the Dock / Stage Manager.
    private func minimizeOtherWindows(excluding primary: AXUIElement, on screen: CGRect) {
        for window in otherWindows(excluding: primary, on: screen) {
            AXWindowOps.minimize(window)
        }
    }

    /// Remember the window-server id from an explicit snap so later layouts
    /// reserve its real footprint after Accessibility drifts.
    private func rememberSnappedWindow(_ window: AXUIElement) {
        guard let id = AXWindowOps.serverWindowID(for: window) else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return }
        let bounds = WindowServerList.entry(id: id)?.bounds ?? AXWindowOps.frame(window) ?? .zero
        guard WindowServerList.isPanelFrame(bounds) else { return }
        SnappedWindows.remember(id: id, pid: pid)
    }

    /// All eligible companions on the current Space (front-to-back), excluding `primary`.
    private func otherWindows(excluding primary: AXUIElement, on screen: CGRect) -> [AXUIElement] {
        var primaryPID: pid_t = 0
        AXUIElementGetPid(primary, &primaryPID)
        let primaryFrame = AXWindowOps.frame(primary)
        let excluded = Bundle.main.bundleIdentifier.map { Set([$0]) } ?? []
        let order = WindowServerList.onScreenOrder(normalLayerOnly: false)
        var result: [AXUIElement] = []

        func appendUnique(_ win: AXUIElement) {
            if result.contains(where: { CFEqual($0, win) }) { return }
            result.append(win)
        }

        for (z, entry) in order.enumerated() {
            if let primaryFrame,
               entry.pid == primaryPID,
               WindowServerList.framesShareIdentity(entry.bounds, primaryFrame, tolerance: 24) {
                continue
            }
            let bundleID = NSRunningApplication(processIdentifier: entry.pid)?.bundleIdentifier ?? ""
            if entry.layer == 0 {
                guard WindowEligibility.isTileableCGEntry(
                    pid: entry.pid, bounds: entry.bounds, on: screen
                ) else { continue }
                let candidate = CompanionSelector.Candidate(
                    id: z, frame: entry.bounds, bundleID: bundleID, zOrder: z
                )
                guard CompanionSelector.isEligible(candidate, on: screen, excludingBundleIDs: excluded)
                else { continue }
            } else {
                guard WindowEligibility.isTileableApp(pid: entry.pid),
                      WindowEligibility.occupiesLayout(layer: entry.layer, bounds: entry.bounds, on: screen),
                      WindowEligibility.isMutableApp(bundleID: bundleID),
                      !excluded.contains(bundleID)
                else { continue }
            }
            if let win = AXWindowOps.window(pid: entry.pid, matching: entry.bounds)
                    ?? AXWindowOps.window(pid: entry.pid, matching: entry.bounds, tolerance: 24),
               !CFEqual(win, primary) {
                if let native = AXWindowOps.frame(win),
                   !WindowServerList.framesMatch(native, entry.bounds, tolerance: WindowServerList.serverFrameTolerance) {
                    continue
                }
                if entry.layer == 0 {
                    guard WindowEligibility.isTileableWindow(win, on: screen) else { continue }
                } else {
                    guard AXWindowOps.isGestureWindow(win) else { continue }
                }
                appendUnique(win)
            }
        }

        // Fallback: AX enumeration when CG→AX matching misses Electron / mismatched frames.
        if result.isEmpty {
            for win in AXWindowOps.allVisible() where !CFEqual(win, primary) {
                guard WindowEligibility.isTileableWindow(win, on: screen) else { continue }
                guard let frame = AXWindowOps.frame(win) else { continue }
                var pid: pid_t = 0
                AXUIElementGetPid(win, &pid)
                guard let server = WindowServerList.bestEntry(matching: frame, pid: pid, in: order, tolerance: 24)?.bounds
                else { continue }
                let occupied = WindowServerList.occupancyFrame(accessibility: frame, server: server)
                guard WindowServerList.framesMatch(frame, server, tolerance: WindowServerList.serverFrameTolerance)
                else { continue }
                let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
                let candidate = CompanionSelector.Candidate(
                    id: result.count, frame: occupied, bundleID: bundleID, zOrder: result.count
                )
                guard CompanionSelector.isEligible(candidate, on: screen, excludingBundleIDs: excluded)
                else { continue }
                appendUnique(win)
            }
        }
        return result
    }

    /// Frontmost other window on the current Space.
    /// Walks CGWindowList front-to-back and resolves AX only for the winner.
    private func bestCompanion(excluding primary: AXUIElement, on screen: CGRect) -> AXUIElement? {
        otherWindows(excluding: primary, on: screen).first
    }

    /// Dock / Stage Manager: tile 2 windows into halves, 3 into thirds.
    private func applyAutoLayout(windows: [AXUIElement], frames: [CGRect], screen: CGRect) {
        guard windows.count == frames.count else { return }
        dividers.hideAll()

        let height = NSScreen.screens.first?.frame.height ?? 0
        let duration = config.snapDuration
        LayoutMotion.apply(
            windows: windows,
            frames: frames,
            duration: duration,
            animated: ReLaySettings.snapAnimateEnabled,
            screenHeight: height,
            plan: .spatial(frames),
            screen: screen
        )

        if windows.count >= 2 {
            // Show the divider after the shared settle so it doesn't pop mid-chaos.
            let delay = ReLaySettings.snapAnimateEnabled ? duration * 0.55 : 0.05
            dividers.showLater(between: windows[0], and: windows[1], after: delay)
        }
        _ = screen
    }

    private func expandToFullscreen(_ window: AXUIElement, on screen: CGRect) {
        guard screen != .zero else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        guard WindowMutabilityPolicy.decision(for: bid) == .allow else { return }
        let frame = LayoutFrameResolver.frame(
            for: .fullscreen, in: screen, gap: ReLaySettings.layoutPadding, centerX: Self.tileCenterX(for: screen)
        )
        dividers.hideAll()
        let height = NSScreen.screens.first?.frame.height ?? 0
        LayoutMotion.apply(
            windows: [window],
            frames: [frame],
            duration: config.snapDuration,
            animated: ReLaySettings.snapAnimateEnabled,
            screenHeight: height
        )
        Logger.log("expanded solo window to fullscreen", subsystem: "layout")
    }

    private func resetGestureState(preservingLayout layout: WindowLayoutState, floatingFrame: CGRect) {
        gestureScreen.reset()
        state = State()
        state.layout = layout
        state.floatingFrame = floatingFrame
    }

    // MARK: - Screen resolution (NSScreen — not AX)
    // Static so LayoutLibrary can call the single canonical implementation.

    static func tileCenterX(for usable: CGRect) -> CGFloat? {
        guard ReLaySettings.physicalScreenCenter, !usable.isEmpty,
              let primary = NSScreen.screens.first else { return nil }
        let target = NSScreen.screens.max { a, b in
            let ar = CGRect(x: a.frame.minX, y: primary.frame.height - a.frame.maxY, width: a.frame.width, height: a.frame.height)
            let br = CGRect(x: b.frame.minX, y: primary.frame.height - b.frame.maxY, width: b.frame.width, height: b.frame.height)
            return ar.intersection(usable).area < br.intersection(usable).area
        }
        return target?.frame.midX
    }

    static func usableScreen(containing frame: CGRect) -> CGRect {
        guard let primary = NSScreen.screens.first else { return .zero }
        if frame.isEmpty || frame == .zero {
            return mainUsableScreen()
        }
        let toAX: (NSScreen) -> CGRect = { s in
            CGRect(x: s.frame.minX, y: primary.frame.height - s.frame.minY - s.frame.height,
                   width: s.frame.width, height: s.frame.height)
        }
        let target = NSScreen.screens.max(by: {
            toAX($0).intersection(frame).area < toAX($1).intersection(frame).area
        }) ?? (NSScreen.main ?? primary)
        return UsableScreenGeometry.frame(for: target, primaryHeight: primary.frame.height)
    }

    /// Visible frame of the main screen in AX (top-left) coordinates.
    static func mainUsableScreen() -> CGRect {
        guard let primary = NSScreen.screens.first else { return .zero }
        let target = NSScreen.main ?? primary
        return UsableScreenGeometry.frame(for: target, primaryHeight: primary.frame.height)
    }

    /// Tileable document windows substantially overlapping `screen` (current Space).
    /// Used to decide whether `.center` is offered as a swipe target.
    /// Menu-bar / popup overlays are ignored so they don't block solo-window center.
    static func visibleWindowCount(on screen: CGRect) -> Int {
        guard !screen.isEmpty else { return 0 }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return WindowServerList.onScreenOrder().filter { entry in
            guard entry.pid != ownPID else { return false }
            return WindowEligibility.isTileableCGEntry(
                pid: entry.pid, bounds: entry.bounds, on: screen
            )
        }.count
    }

    // MARK: - Preview (AppKit only — no AX)
    // A thin outline sits on the landing rect during a swipe. It does not travel
    // with the window, and it is not a second blurred window.

    private func setupPreview() {
        snapTargetOverlay = makeOverlay()
    }

    /// A hairline at the landing rect. No blurred fill — that read as a second window and cost a composite on every swipe update.
    private func makeOverlay() -> NSWindow {
        let win = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.level = .popUpMenu
        win.backgroundColor = .clear
        win.isOpaque = false
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllApplications, .fullScreenAuxiliary]

        let stroke = NSView()
        stroke.wantsLayer = true
        stroke.layer?.backgroundColor = NSColor.clear.cgColor
        stroke.layer?.cornerRadius = 12
        stroke.layer?.borderWidth = 1.75
        stroke.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
        stroke.layer?.shadowColor = NSColor.controlAccentColor.cgColor
        stroke.layer?.shadowOpacity = 0.45
        stroke.layer?.shadowRadius = 10
        stroke.layer?.shadowOffset = .zero
        win.contentView = stroke
        return win
    }

    private func updatePreview(from current: CGRect, to target: CGRect, progress: CGFloat) {
        _ = current
        guard ReLaySettings.snapPreviewEnabled else {
            if snapTargetOverlay?.isVisible == true {
                dismissPreview(animated: false)
            }
            return
        }
        guard progress > 0, let snap = snapTargetOverlay else { return }

        let tgt = axToAppKit(target)
        let alpha = min(0.95, 0.55 + progress * 0.4)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !ReLaySettings.snapAnimateEnabled {
            snap.setFrame(tgt, display: false)
            snap.alphaValue = min(0.75, alpha)
            if !snap.isVisible { snap.orderFront(nil) }
            return
        }

        let appearing = !snap.isVisible
        snap.setFrame(tgt, display: true)
        if appearing {
            snap.alphaValue = 0
            snap.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                snap.animator().alphaValue = alpha
            }
        } else {
            snap.alphaValue = alpha
        }
    }

    private func commitPreview(to frame: CGRect) {
        guard let snap = snapTargetOverlay else { return }

        if !ReLaySettings.snapPreviewEnabled || !ReLaySettings.snapAnimateEnabled
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dismissPreview(animated: false)
            return
        }

        let tgt = axToAppKit(frame)
        if !snap.isVisible {
            snap.setFrame(tgt, display: true)
            snap.alphaValue = 0.12
            snap.orderFront(nil)
        } else {
            snap.setFrame(tgt, display: true)
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = min(0.2, max(0.08, config.snapDuration * 0.7))
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1.0)
            snap.animator().alphaValue = 0
        }, completionHandler: {
            snap.orderOut(nil)
            snap.alphaValue = 0
        })
    }

    private func dismissPreview(animated: Bool) {
        guard let snap = snapTargetOverlay, snap.isVisible || snap.alphaValue > 0 else { return }
        if animated && ReLaySettings.snapAnimateEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let dismissDuration = max(0.1, config.snapDuration * 0.5)
            NSAnimationContext.runAnimationGroup(
                { ctx in
                    ctx.duration = dismissDuration
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)
                    snap.animator().alphaValue = 0
                },
                completionHandler: {
                    snap.orderOut(nil)
                }
            )
        } else {
            snap.alphaValue = 0
            snap.orderOut(nil)
        }
    }

    // Coordinate flip: AX origin (top-left) → AppKit origin (bottom-left)
    private func axToAppKit(_ r: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.origin.x, y: h - r.origin.y - r.height, width: r.width, height: r.height)
    }
}

private extension CGRect {
    var area: CGFloat { width * height }
}
// NOTE: WindowLayoutState merged into WindowRuntime
import CoreGraphics

// MARK: - Gesture Direction

enum GestureDirection: Hashable {
    case left, right, up, down

    init?(effectiveX: CGFloat, effectiveY: CGFloat) {
        guard effectiveX != 0 || effectiveY != 0 else { return nil }
        if abs(effectiveX) > abs(effectiveY) {
            self = effectiveX > 0 ? .right : .left
        } else {
            // Trackpad scroll deltas: positive Y = fingers moved down → shrink / minimize
            self = effectiveY > 0 ? .down : .up
        }
    }
}

// MARK: - Semantic Layout State

enum WindowLayoutState: Hashable, CaseIterable {
    // Unmanaged — frame does not match any known state
    case floating

    // Full-screen states
    case fullscreen     // 100% width, 100% height
    case center         // ~72% width, centered, full height

    // Left column
    case leftHalf           // 50% left
    case leftTwoThirds      // 67% left — between half and fullscreen
    case leftThird          // 33% left, full height
    case leftTopSixth       // 33% left, top 50%
    case leftBottomSixth    // 33% left, bottom 50%

    // Right column
    case rightHalf          // 50% right
    case rightTwoThirds     // 67% right — between half and fullscreen
    case rightThird         // 33% right, full height
    case rightTopSixth      // 33% right, top 50%
    case rightBottomSixth   // 33% right, bottom 50%
}

// MARK: - Transition Graph

private struct TransitionKey: Hashable {
    let state: WindowLayoutState
    let direction: GestureDirection
}

/// Declarative lookup table: (WindowLayoutState × GestureDirection) → WindowLayoutState.
/// All entries cover 2-finger gestures only. Multi-finger operations are
/// handled as special cases in the reducer.
class LayoutTransitionGraph {

    private var table: [TransitionKey: WindowLayoutState] = [:]

    init() { buildTable() }

    /// - Parameter allowCenter: When false (other windows share the screen),
    ///   swipe targets never land on `.center` — floating/fullscreen jump
    ///   straight between each other. Center remains reachable only for a
    ///   solo window, and exits from an existing center layout still work.
    func nextState(
        from state: WindowLayoutState,
        moving direction: GestureDirection,
        allowCenter: Bool = true
    ) -> WindowLayoutState? {
        let next = table[TransitionKey(state: state, direction: direction)]
        guard !allowCenter, next == .center else { return next }
        // Skip center when tiling with neighbors.
        switch (state, direction) {
        case (.floating, .up):
            return .fullscreen
        default:
            return nil
        }
    }

    private func buildTable() {
        func add(_ from: WindowLayoutState, _ dir: GestureDirection, _ to: WindowLayoutState) {
            table[TransitionKey(state: from, direction: dir)] = to
        }

        // MARK: Horizontal — navigate columns
        for state in [WindowLayoutState.floating, .fullscreen] {
            add(state, .left,  .leftHalf)
            add(state, .right, .rightHalf)
        }
        // Center navigates out to halves in either mode
        add(.center, .left,  .leftHalf)
        add(.center, .right, .rightHalf)
        // Half → third (push further) or cross-side jump (pull back)
        add(.leftHalf,  .left,  .leftThird)
        add(.leftHalf,  .right, .rightHalf)
        add(.rightHalf, .right, .rightThird)
        add(.rightHalf, .left,  .leftHalf)
        // Third → half (pull back; edge resist in other direction)
        add(.leftThird,  .right, .leftHalf)
        add(.rightThird, .left,  .rightHalf)
        // Two-thirds ↔ half / cross
        add(.leftTwoThirds,  .left,  .leftHalf)
        add(.leftTwoThirds,  .right, .rightHalf)
        add(.rightTwoThirds, .right, .rightHalf)
        add(.rightTwoThirds, .left,  .leftHalf)
        // Cross-column: jump sixths across the screen
        add(.leftTopSixth,    .right, .rightTopSixth)
        add(.leftBottomSixth, .right, .rightBottomSixth)
        add(.rightTopSixth,   .left,  .leftTopSixth)
        add(.rightBottomSixth,.left,  .leftBottomSixth)

        // Vertical — floating → center → fullscreen (and wrap)
        // (never enters native macOS fullscreen; fullscreen here = fills usable screen area)
        add(.floating,    .up, .center)
        add(.center,      .up, .fullscreen)
        add(.fullscreen,  .up, .center)
        // Half grows to two-thirds, then to fullscreen
        add(.leftHalf,       .up, .leftTwoThirds)
        add(.rightHalf,      .up, .rightTwoThirds)
        add(.leftTwoThirds,  .up, .fullscreen)
        add(.rightTwoThirds, .up, .fullscreen)
        // Other column/sixth states still jump to fullscreen
        for state in [WindowLayoutState.leftThird, .rightThird,
                      .leftTopSixth, .leftBottomSixth,
                      .rightTopSixth, .rightBottomSixth] {
            add(state, .up, .fullscreen)
        }

        // Vertical — swipe down only ever shrinks, never grows
        // fullscreen → two-thirds → half → third → minimize
        add(.fullscreen,     .down, .leftTwoThirds)
        add(.leftTwoThirds,  .down, .leftHalf)
        add(.rightTwoThirds, .down, .rightHalf)
        add(.center,         .down, .floating)
        add(.leftHalf,       .down, .leftThird)
        add(.rightHalf,      .down, .rightThird)
        // leftThird/rightThird → minimize (handled in reducer, no table entry needed)
        // Sixths collapse to floating
        for state in [WindowLayoutState.leftTopSixth, .leftBottomSixth,
                      .rightTopSixth, .rightBottomSixth] {
            add(state, .down, .floating)
        }
    }
}
