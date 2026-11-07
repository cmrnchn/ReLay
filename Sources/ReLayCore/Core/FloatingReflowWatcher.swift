import AppKit
import ApplicationServices

/// Watches only current on-screen documents. Floating windows are read-only obstacles.
final class FloatingReflowWatcher {
    private var timer: Timer?
    private var gate = FloatingReflowGate()
    private var affected: [CGRect] = []
    private var previous: [CGRect] = []

    func start() {
        stop()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func stop() {
        timer?.invalidate(); timer = nil
        gate = FloatingReflowGate(); affected = []; previous = []
    }
    deinit { timer?.invalidate() }

    private func tick() {
        let snapshot = FloatingWindowCollector.snapshot()
        let obstacles = snapshot.obstacles.map(\.frame)
        if obstacles != previous {
            if affected.isEmpty { affected = previous }
            previous = obstacles
        }
        guard gate.observe(obstacles: obstacles, documentIDs: snapshot.documents.compactMap(\.id),
            at: ProcessInfo.processInfo.systemUptime, mouseDown: NSEvent.pressedMouseButtons != 0) else { return }
        // During a stage change a still-visible floater must reserve its area
        // against the new group, not resurrect the previous group's AX windows.
        let changedAreas = affected + obstacles
        affected = []
        reflow(snapshot: snapshot, changedAreas: changedAreas)
    }

    func reflow(snapshot: FloatingWindowCollector.Snapshot, changedAreas: [CGRect]) {
        let obstacles = snapshot.obstacles.map(\.frame)
        var processed: [CGRect] = []
        for entry in snapshot.documents {
            let screen = WindowRuntime.usableScreen(containing: entry.bounds)
            guard !screen.isEmpty, !processed.contains(screen),
                  changedAreas.contains(where: { !$0.intersection(screen).isEmpty }) else { continue }
            processed.append(screen)
            let entries = snapshot.documents.filter {
                screen.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY))
            }
            var windows: [AXUIElement] = [], starts: [CGRect] = []
            for candidate in entries {
                guard let window = AXWindowOps.window(pid: candidate.pid, matching: candidate.bounds),
                      let frame = AXWindowOps.frame(window), AXWindowOps.isWritableFrame(frame),
                      !windows.contains(where: { CFEqual($0, window) }) else { continue }
                windows.append(window); starts.append(frame)
            }
            guard windows.count == entries.count else {
                Logger.log("floating reservation refused — unresolved current-stage document", subsystem: "layout")
                LayoutNotice.notEnoughSpace(on: screen)
                continue
            }
            guard !windows.isEmpty else { continue }
            let reserved = obstacles.filter { !$0.intersection(screen).isEmpty }
            guard windows.count <= 6,
                  let targets = FloatingExclusionPlanner.frames(current: starts,
                    minimumSizes: windows.map { AXWindowOps.minimumSize(for: $0) },
                    maximumSizes: windows.map { AXWindowOps.maximumSize(for: $0) },
                    obstacles: reserved, screen: screen, gap: ReLaySettings.layoutPadding)
            else {
                Logger.log("floating reservation refused — not enough space; floater unchanged", subsystem: "layout")
                LayoutNotice.notEnoughSpace(on: screen); continue
            }
            Logger.log("floating reservation: documents=\(windows.count) obstacles=\(reserved.count)", subsystem: "layout")
            LayoutMotion.apply(windows: windows, frames: targets, duration: 0.24,
                animated: ReLaySettings.snapAnimateEnabled, screenHeight: 0,
                screen: screen, avoiding: reserved)
        }
    }
}
