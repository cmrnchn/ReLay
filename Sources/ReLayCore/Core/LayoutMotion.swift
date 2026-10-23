import AppKit
import ApplicationServices

/// Coordinated real-window motion; adaptive final writes retain native app constraints.
enum LayoutMotion {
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
    static func constrainedFrames(windows: [AXUIElement], requested: [CGRect], plan: WindowLayoutPlanner.Plan?, screen: CGRect) -> [CGRect]? {
        let minima = windows.map { AXWindowOps.minimumSize(for: $0) }
        let maxima = windows.map { AXWindowOps.maximumSize(for: $0) }
        if let plan {
            return WindowLayoutPlanner.frames(plan: plan, minimumSizes: minima, maximumSizes: maxima,
                fallbackFrames: windows.compactMap { AXWindowOps.frame($0) }, in: screen, gap: ReLaySettings.layoutPadding)
        }
        if zip(zip(requested, minima), maxima).allSatisfy({ pair, maximum in
            pair.0.width >= pair.1.width && pair.0.height >= pair.1.height
                && pair.0.width <= maximum.width && pair.0.height <= maximum.height
        }) { return requested }
        guard !screen.isEmpty, windows.count > 1 else { return nil }
        return WindowLayoutPlanner.frames(plan: .spatial(requested), minimumSizes: minima, maximumSizes: maxima,
                                           in: screen, gap: ReLaySettings.layoutPadding)
    }
    private static func write(_ windows: [AXUIElement], frames: [CGRect]) -> Bool {
        var matched = true
        for (window, target) in zip(windows, frames) {
            if let current = AXWindowOps.frame(window), WindowServerList.framesMatch(current, target, tolerance: 1) { continue }
            if !AXWindowOps.setFrame(window, target, prepareApp: false) { matched = false }
        }
        return matched
    }
    private static func finish(windows: [AXUIElement], targets: [CGRect], originals: [CGRect], plan: WindowLayoutPlanner.Plan?, screen: CGRect) -> Bool {
        var proposed = targets
        for _ in 0..<4 {
            if write(windows, frames: proposed) { return true }
            guard let adapted = constrainedFrames(windows: windows, requested: proposed, plan: plan, screen: screen) else { break }
            proposed = adapted
        }
        _ = write(windows, frames: originals)
        Logger.log("layout restored — app constraints prevented a safe fit", subsystem: "layout")
        return false
    }
    /// True means accepted; animated requests verify/adapt final geometry on completion.
    @discardableResult
    static func apply(windows: [AXUIElement], frames: [CGRect], duration: TimeInterval, animated: Bool,
                      screenHeight: CGFloat, plan: WindowLayoutPlanner.Plan? = nil, screen: CGRect = .zero) -> Bool {
        assert(Thread.isMainThread)
        guard windows.count == frames.count, !windows.isEmpty else { return false }
        cancelOverlapping(windows)
        let originals = windows.compactMap { AXWindowOps.frame($0) }
        guard originals.count == windows.count,
              let targets = constrainedFrames(windows: windows, requested: frames, plan: plan, screen: screen) else { return false }
        guard !changedIndices(originals: originals, targets: targets).isEmpty else { return true }
        var prepared = Set<pid_t>()
        for window in windows {
            var pid: pid_t = 0
            AXUIElementGetPid(window, &pid)
            if prepared.insert(pid).inserted { AXWindowOps.disableEnhancedUserInterface(owning: window) }
        }
        guard shouldAnimate(requested: animated, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else {
            return finish(windows: windows, targets: targets, originals: originals, plan: plan, screen: screen)
        }
        let id = UUID()
        let animation = WindowFrameAnimation(originals: originals, targets: targets,
            duration: min(0.35, max(0.10, duration)), startedAt: ProcessInfo.processInfo.systemUptime,
            write: { write(windows, frames: $0) }, complete: {
                sessions.removeValue(forKey: id)?.timer.invalidate()
                _ = finish(windows: windows, targets: targets, originals: originals, plan: plan, screen: screen)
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
