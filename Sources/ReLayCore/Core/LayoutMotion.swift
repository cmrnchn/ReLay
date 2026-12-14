import AppKit
import ApplicationServices

/// Coordinated real-window motion; adaptive final writes retain native app constraints.
enum LayoutMotion {
    static func restoreOriginalFrames(_ frames: [CGRect], write: (Int, CGRect) -> Bool,
                                      read: (Int) -> CGRect?) -> Bool {
        for (index, frame) in frames.enumerated() { _ = write(index, frame) }
        return frames.enumerated().allSatisfy { index, frame in
            read(index).map { WindowServerList.framesMatch($0, frame, tolerance: 4) } ?? false
        }
    }
    static func shouldAnimate(requested: Bool, reduceMotion: Bool) -> Bool { requested && !reduceMotion }
    static func changedIndices(originals: [CGRect], targets: [CGRect]) -> [Int] {
        guard originals.count == targets.count else { return [] }
        return originals.indices.filter { !WindowServerList.framesMatch(originals[$0], targets[$0], tolerance: 1) }
    }
    private struct Session {
        let windows: [AXUIElement]
        let animation: WindowFrameAnimation
        let timer: Timer
    }
    private static var sessions: [UUID: Session] = [:]

    static var isAnimating: Bool { !sessions.isEmpty }

    static func cancelAnimations() {
        for session in sessions.values { session.timer.invalidate(); session.animation.cancel() }
        sessions.removeAll()
    }
    private static func cancelOverlapping(_ windows: [AXUIElement]) {
        let ids = sessions.keys.filter { id in
            sessions[id]!.windows.contains { old in windows.contains { CFEqual(old, $0) } }
        }
        for id in ids {
            if let old = sessions.removeValue(forKey: id) { old.timer.invalidate(); old.animation.cancel() }
        }
    }
    static func constrainedFrames(windows: [AXUIElement], requested: [CGRect], plan: WindowLayoutPlanner.Plan?, screen: CGRect,
                                  avoiding obstacles: [CGRect] = []) -> [CGRect]? {
        let minima = windows.map { AXWindowOps.minimumSize(for: $0) }
        let maxima = windows.map { AXWindowOps.maximumSize(for: $0) }
        if !obstacles.isEmpty {
            let fits = requested.count == windows.count && requested.enumerated().allSatisfy { i, frame in
                screen.insetBy(dx: -0.5, dy: -0.5).contains(frame)
                    && frame.width >= minima[i].width && frame.height >= minima[i].height
                    && frame.width <= maxima[i].width && frame.height <= maxima[i].height
                    && obstacles.allSatisfy { frame.intersection($0.insetBy(dx: -ReLaySettings.layoutPadding,
                        dy: -ReLaySettings.layoutPadding)).isEmpty }
                    && requested.prefix(i).allSatisfy { frame.intersection($0).isEmpty }
            }
            if fits { return requested }
            return FloatingExclusionPlanner.frames(current: requested, minimumSizes: minima, maximumSizes: maxima,
                obstacles: obstacles, screen: screen, gap: ReLaySettings.layoutPadding)
        }
        if let plan {
            return WindowLayoutPlanner.frames(plan: plan, minimumSizes: minima, maximumSizes: maxima,
                fallbackFrames: windows.compactMap { AXWindowOps.frame($0) }, in: screen, gap: ReLaySettings.layoutPadding, centerX: WindowRuntime.tileCenterX(for: screen))
        }
        if zip(zip(requested, minima), maxima).allSatisfy({ pair, maximum in
            pair.0.width >= pair.1.width && pair.0.height >= pair.1.height
                && pair.0.width <= maximum.width && pair.0.height <= maximum.height
        }) { return requested }
        guard !screen.isEmpty, windows.count > 1 else { return nil }
        return WindowLayoutPlanner.frames(plan: .spatial(requested), minimumSizes: minima, maximumSizes: maxima,
                                           in: screen, gap: ReLaySettings.layoutPadding)
    }
    private static func write(_ windows: [AXUIElement], frames: [CGRect], confirmServer: Bool = false,
                              boundIDs: [CGWindowID?] = [], knownBefore: [CGRect] = [],
                              verify: Bool = true) -> Bool {
        for (index, pair) in zip(windows, frames).enumerated() {
            let window = pair.0
            let target = pair.1
            let hinted: CGRect? = index < knownBefore.count ? knownBefore[index] : nil
            let current = hinted ?? AXWindowOps.frame(window)
            let bound = index < boundIDs.count ? boundIDs[index] : nil
            if let current, WindowServerList.framesMatch(current, target, tolerance: 1) {
                if confirmServer, !serverConfirms(bound: bound, target: target, accessibility: current) { return false }
                continue
            }
            if !AXWindowOps.setFrame(window, target, prepareApp: false, knownBefore: current, verify: verify) {
                return false
            }
            if confirmServer, let actual = AXWindowOps.frame(window),
               !serverConfirms(bound: bound, target: target, accessibility: actual) { return false }
        }
        return true
    }

    /// `bound` is the window-server id captured before the snap, so a later
    /// Accessibility lie cannot hide a window that never moved.
    private static func serverConfirms(bound: CGWindowID?, target: CGRect, accessibility: CGRect) -> Bool {
        let server = bound.flatMap { WindowServerList.entry(id: $0)?.bounds }
        let landed = WindowServerList.serverWriteLanded(requested: target, accessibility: accessibility, server: server)
        if !landed, let server {
            Logger.log(
                "window server kept \(Int(server.width))×\(Int(server.height)) at (\(Int(server.minX)),\(Int(server.minY))) instead of \(Int(target.width))×\(Int(target.height)) at (\(Int(target.minX)),\(Int(target.minY)))",
                subsystem: "layout"
            )
        }
        return landed
    }
    private static func finish(windows: [AXUIElement], targets: [CGRect], originals: [CGRect], plan: WindowLayoutPlanner.Plan?, screen: CGRect,
                               obstacles: [CGRect], boundIDs: [CGWindowID?], reportFailure: () -> Void) -> Bool {
        var proposed = targets
        for _ in 0..<4 {
            if write(windows, frames: proposed, confirmServer: true, boundIDs: boundIDs) { return true }
            guard let adapted = constrainedFrames(windows: windows, requested: proposed, plan: plan, screen: screen,
                avoiding: obstacles) else { break }
            proposed = adapted
        }
        let restored = restoreOriginalFrames(originals, write: { index, frame in
            let before = AXWindowOps.frame(windows[index])
            if let before, WindowServerList.framesMatch(before, frame, tolerance: 1) { return true }
            return AXWindowOps.setFrame(windows[index], frame, prepareApp: false, knownBefore: before)
        }, read: { AXWindowOps.frame(windows[$0]) })
        if restored {
            reportFailure()
            Logger.log("layout restored — app constraints prevented a safe fit", subsystem: "layout")
        } else {
            LayoutNotice.restorationFailed(on: screen)
            Logger.log("layout interrupted — original geometry could not be fully restored", subsystem: "layout")
        }
        return false
    }
    /// True means accepted; animated requests verify/adapt final geometry on completion.
    @discardableResult
    static func apply(windows: [AXUIElement], frames: [CGRect], duration: TimeInterval, animated: Bool,
                      screenHeight: CGFloat, plan: WindowLayoutPlanner.Plan? = nil, screen: CGRect = .zero,
                      avoiding reserved: [CGRect]? = nil, onInsufficientSpace: (() -> Void)? = nil) -> Bool {
        assert(Thread.isMainThread)
        guard windows.count == frames.count, !windows.isEmpty else { return false }
        cancelOverlapping(windows)
        let originals = windows.compactMap { AXWindowOps.frame($0) }
        guard originals.count == windows.count else { return false }
        let usable = screen.isEmpty ? WindowRuntime.usableScreen(containing: originals[0]) : screen
        let boundIDs = windows.map { AXWindowOps.serverWindowID(for: $0) }
        let movingIDs = Set(boundIDs.compactMap { $0 })
        var obstacles = reserved ?? FloatingWindowCollector.frames(on: usable, excluding: windows)
        if reserved == nil {
            for frame in SnappedWindows.frames(on: usable, excluding: movingIDs)
            where !obstacles.contains(where: { WindowServerList.framesMatch($0, frame, tolerance: 4) }) {
                obstacles.append(frame)
            }
        }
        let reportFailure: () -> Void = {
            guard !obstacles.isEmpty else { return }
            if let onInsufficientSpace { onInsufficientSpace() }
            else { LayoutNotice.notEnoughSpace(on: usable) }
        }
        guard let targets = constrainedFrames(windows: windows, requested: frames, plan: plan, screen: usable,
            avoiding: obstacles) else { reportFailure(); return false }
        guard !changedIndices(originals: originals, targets: targets).isEmpty else {
            let agreed = zip(boundIDs, originals).enumerated().allSatisfy { index, pair in
                serverConfirms(bound: pair.0, target: targets[index], accessibility: pair.1)
            }
            if !agreed { reportFailure() }
            return agreed
        }
        var prepared = Set<pid_t>()
        for window in windows {
            var pid: pid_t = 0
            AXUIElementGetPid(window, &pid)
            if prepared.insert(pid).inserted { AXWindowOps.disableEnhancedUserInterface(owning: window) }
        }
        guard shouldAnimate(requested: animated, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else {
            return finish(windows: windows, targets: targets, originals: originals, plan: plan, screen: usable,
                obstacles: obstacles, boundIDs: boundIDs, reportFailure: reportFailure)
        }
        let id = UUID()
        var previous = originals
        let animation = WindowFrameAnimation(originals: originals, targets: targets,
            duration: min(0.45, max(0.08, duration)), startedAt: ProcessInfo.processInfo.systemUptime,
            write: { frames in
                let ok = write(windows, frames: frames, knownBefore: previous, verify: false)
                if ok { previous = frames }
                return ok
            }, complete: {
                sessions.removeValue(forKey: id)?.timer.invalidate()
                _ = finish(windows: windows, targets: targets, originals: originals, plan: plan, screen: usable,
                    obstacles: obstacles, boundIDs: boundIDs, reportFailure: reportFailure)
            })
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            animation.advance(at: ProcessInfo.processInfo.systemUptime)
        }
        sessions[id] = Session(windows: windows, animation: animation, timer: timer)
        RunLoop.main.add(timer, forMode: .common)
        _ = screenHeight // API retained for existing AppKit callers.
        return true
    }
}
