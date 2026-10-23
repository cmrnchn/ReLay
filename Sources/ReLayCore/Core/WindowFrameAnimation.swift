import CoreGraphics
import Foundation

/// A shared, monotonic timeline for real window frames. No content snapshots or overlay windows.
final class WindowFrameAnimation {
    let originals: [CGRect]
    let targets: [CGRect]
    let duration: TimeInterval
    let startedAt: TimeInterval
    private let write: ([CGRect]) -> Bool
    private let complete: () -> Void
    private(set) var isFinished = false

    init(originals: [CGRect], targets: [CGRect], duration: TimeInterval, startedAt: TimeInterval,
         write: @escaping ([CGRect]) -> Bool, complete: @escaping () -> Void) {
        self.originals = originals; self.targets = targets
        self.duration = max(0.01, duration); self.startedAt = startedAt
        self.write = write; self.complete = complete
    }
    static func easedProgress(_ progress: CGFloat) -> CGFloat {
        let t = max(0, min(1, progress))
        if t == 0 || t == 1 { return t }
        // Cubic Bezier (0.22, 1, 0.36, 1), solved in time rather than parameter space.
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<18 {
            let u = (lo + hi) / 2
            let x = 3 * (1-u) * (1-u) * u * 0.22 + 3 * (1-u) * u * u * 0.36 + u*u*u
            if x < t { lo = u } else { hi = u }
        }
        let u = (lo + hi) / 2
        return 1 - (1-u) * (1-u) * (1-u)
    }
    static func frames(from starts: [CGRect], to ends: [CGRect], progress: CGFloat) -> [CGRect] {
        guard starts.count == ends.count else { return [] }
        let p = easedProgress(progress)
        if p == 0 { return starts }
        if p == 1 { return ends }
        return zip(starts, ends).map { a, b in
            let x = a.minX + (b.minX - a.minX) * p
            let y = a.minY + (b.minY - a.minY) * p
            let right = a.maxX + (b.maxX - a.maxX) * p
            let bottom = a.maxY + (b.maxY - a.maxY) * p
            return CGRect(x: x.rounded(), y: y.rounded(), width: (right - x).rounded(), height: (bottom - y).rounded())
        }
    }
    func advance(at time: TimeInterval) {
        guard !isFinished else { return }
        let progress = CGFloat(max(0, min(1, (time - startedAt) / duration)))
        if !write(Self.frames(from: originals, to: targets, progress: progress)) || progress >= 1 {
            isFinished = true
            complete()
        }
    }
    /// A superseding gesture keeps the actual current geometry; no stale timer may write later.
    func cancel() { isFinished = true }
}
