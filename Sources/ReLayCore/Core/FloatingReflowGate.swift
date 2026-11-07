import CoreGraphics
import Foundation

/// Pure settling policy; focus/z-order and our own frame animations are not layout events.
struct FloatingReflowGate {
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
        return true
    }
}
