import CoreGraphics
import Foundation

/// Pure settling policy; focus/z-order and our own frame animations are not layout events.
struct FloatingReflowGate {
    /// A lone document stays where the user put it. Reservation only restacks a group
    /// around floaters; one window plus a flickering panel must not resize itself.
    static func movesDocuments(count: Int) -> Bool {
        (2...6).contains(count)
    }

    /// A popup that floats on top is not a reason to restack the desk.
    /// Reflow only runs while a real obstacle is still on screen.
    static func shouldReflow(documentCount: Int, obstacleCount: Int) -> Bool {
        obstacleCount > 0 && movesDocuments(count: documentCount)
    }

    static func changesFrames(_ current: [CGRect], to targets: [CGRect], tolerance: CGFloat = 4) -> Bool {
        guard current.count == targets.count, movesDocuments(count: current.count) else { return false }
        return zip(current, targets).contains { !WindowServerList.framesMatch($0, $1, tolerance: tolerance) }
    }

    var settleDelay: TimeInterval = 0.35
    private var previousObstacles: [CGRect] = []
    private var previousDocuments: [UInt32] = []
    private var pendingSince: TimeInterval?
    mutating func observe(obstacles: [CGRect], documentIDs: [UInt32], at time: TimeInterval, mouseDown: Bool) -> Bool {
        let ordered = obstacles.sorted { a, b in
            if a.minX != b.minX { return a.minX < b.minX }
            if a.minY != b.minY { return a.minY < b.minY }
            if a.width != b.width { return a.width < b.width }
            return a.height < b.height
        }
        let ids = documentIDs.sorted()
        let sameGeometry = ordered.count == previousObstacles.count
            && zip(ordered, previousObstacles).allSatisfy { WindowServerList.framesMatch($0, $1, tolerance: 2) }
        if !sameGeometry || ids != previousDocuments {
            if !ordered.isEmpty || !previousObstacles.isEmpty { pendingSince = time }
            previousObstacles = ordered
            previousDocuments = ids
        }
        guard let since = pendingSince else { return false }
        if mouseDown { pendingSince = time; return false }
        guard time - since >= settleDelay else { return false }
        pendingSince = nil
        // The floater is gone. Leave the documents where they are instead of
        // opening another layout pass that the next popup will undo.
        return !ordered.isEmpty
    }
}
