import AppKit
import ApplicationServices

/// Watches only current on-screen documents. Floating windows are read-only obstacles.
final class FloatingReflowWatcher {
    private var timer: Timer?
    private var gate = FloatingReflowGate()
    private var affected: [CGRect] = []
    private var previous: [CGRect] = []
    private var deskDigest: Int?
    private var cachedSnapshot: FloatingWindowCollector.Snapshot?

    func start() {
        stop()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func stop() {
        timer?.invalidate(); timer = nil
        gate = FloatingReflowGate(); affected = []; previous = []
        deskDigest = nil
        cachedSnapshot = nil
    }
    deinit { timer?.invalidate() }

    private func tick() {
        // Our own settle is moving windows. Don't walk Accessibility until it lands.
        if LayoutMotion.isAnimating { return }
        let digest = WindowServerList.onScreenDigest()
        let snapshot: FloatingWindowCollector.Snapshot
        if digest == deskDigest, let cachedSnapshot {
            snapshot = cachedSnapshot
        } else {
            deskDigest = digest
            let fresh = FloatingWindowCollector.snapshot()
            cachedSnapshot = fresh
            snapshot = fresh
        }
        let obstacles = snapshot.reservedFrames()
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
        var processed: [CGRect] = []
        for entry in snapshot.documents {
            let screen = WindowRuntime.usableScreen(containing: entry.bounds)
            guard !screen.isEmpty, !processed.contains(screen),
                  changedAreas.contains(where: { !$0.intersection(screen).isEmpty }) else { continue }
            processed.append(screen)
            let entries = snapshot.documents.filter {
                screen.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY))
            }
            let moving = Set(entries.compactMap(\.id))
            let reserved = (snapshot.obstacles.map(\.frame) + snapshot.unboundPanels.compactMap { panel in
                panel.id.map { moving.contains($0) } == true ? nil : panel.frame
            }).filter { !$0.intersection(screen).isEmpty }
            guard FloatingReflowGate.shouldReflow(documentCount: entries.count, obstacleCount: reserved.count)
            else { continue }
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
            guard windows.count <= 6,
                  let targets = FloatingExclusionPlanner.frames(current: starts,
                    minimumSizes: windows.map { AXWindowOps.minimumSize(for: $0) },
                    maximumSizes: windows.map { AXWindowOps.maximumSize(for: $0) },
                    obstacles: reserved, screen: screen, gap: ReLaySettings.layoutPadding)
            else {
                Logger.log("floating reservation refused — not enough space; floater unchanged", subsystem: "layout")
                LayoutNotice.notEnoughSpace(on: screen); continue
            }
            guard FloatingReflowGate.changesFrames(starts, to: targets) else { continue }
            Logger.log("floating reservation: documents=\(windows.count) obstacles=\(reserved.count)", subsystem: "layout")
            LayoutMotion.apply(windows: windows, frames: targets, duration: ReLaySettings.snapDuration,
                animated: ReLaySettings.snapAnimateEnabled, screenHeight: 0,
                screen: screen, avoiding: reserved)
        }
    }
}
