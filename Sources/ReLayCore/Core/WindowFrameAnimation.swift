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
    private var lastWritten: [CGRect] = []
    private(set) var isFinished = false

    init(originals: [CGRect], targets: [CGRect], duration: TimeInterval, startedAt: TimeInterval,
         write: @escaping ([CGRect]) -> Bool, complete: @escaping () -> Void) {
        self.originals = originals; self.targets = targets
        self.duration = max(0.01, duration); self.startedAt = startedAt
        self.write = write; self.complete = complete
    }
    /// Ease-out with a short settle past the target (about 4%), then back.
    /// Size uses the clamped value so a snap never requests a size outside the two frames.
    static func easedProgress(_ progress: CGFloat) -> CGFloat {
        let t = max(0, min(1, progress))
        if t == 0 || t == 1 { return t }
        let c1: CGFloat = 1.15
        let c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
    static func frames(from starts: [CGRect], to ends: [CGRect], progress: CGFloat) -> [CGRect] {
        guard starts.count == ends.count else { return [] }
        let raw = easedProgress(progress)
        if raw == 0 { return starts }
        if raw == 1 { return ends }
        let sizeProgress = min(1, max(0, raw))
        return zip(starts, ends).map { a, b in
            let x = a.minX + (b.minX - a.minX) * raw
            let y = a.minY + (b.minY - a.minY) * raw
            let width = a.width + (b.width - a.width) * sizeProgress
            let height = a.height + (b.height - a.height) * sizeProgress
            return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
        }
    }
    func advance(at time: TimeInterval) {
        guard !isFinished else { return }
        let progress = CGFloat(max(0, min(1, (time - startedAt) / duration)))
        let next = Self.frames(from: originals, to: targets, progress: progress)
        if next != lastWritten {
            lastWritten = next
            if !write(next) {
                isFinished = true
                complete()
                return
            }
        }
        if progress >= 1 {
            isFinished = true
            complete()
        }
    }
    /// A superseding gesture keeps the actual current geometry; no stale timer may write later.
    func cancel() { isFinished = true }
}
