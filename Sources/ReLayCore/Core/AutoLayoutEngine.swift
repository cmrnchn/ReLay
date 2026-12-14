import CoreGraphics

// MARK: - Auto Layout Engine
// Pure: given how many standard windows are on a screen, produce the tile
// frames they should occupy. No AX. No NSScreen.
//
// Frame arrays are oldest → newest (caller reverses front-to-back CG order).
// Newest always lands in the last slot (right / right-third / bottom-right).

enum AutoLayoutEngine {

    /// Highest window count we will auto-tile. Beyond this, leave the desk alone
    /// so we never micro-stack five-plus windows into unusable strips.
    static let maxTileCount = 4

    /// Tile frames for `count` windows on `screen`. Returns nil when auto-layout
    /// should leave the desk alone.
    static func frames(
        for count: Int,
        in screen: CGRect,
        gap: CGFloat = 8, centerX: CGFloat? = nil
    ) -> [CGRect]? {
        guard !screen.isEmpty else { return nil }
        switch count {
        case 2:
            return [
                LayoutFrameResolver.frame(for: .leftHalf, in: screen, gap: gap, centerX: centerX),
                LayoutFrameResolver.frame(for: .rightHalf, in: screen, gap: gap, centerX: centerX)
            ]
        case 3:
            return [
                LayoutFrameResolver.frame(for: .leftThird, in: screen, gap: gap),
                middleThird(in: screen, gap: gap),
                LayoutFrameResolver.frame(for: .rightThird, in: screen, gap: gap)
            ]
        case 4:
            return grid2x2(in: screen, gap: gap, centerX: centerX)
        default:
            return nil
        }
    }

    /// Slot -> input index, independent of focus/z-order. At most 24 candidates.
    /// Keep existing windows close to their original positions; newcomers take
    /// the remaining space rather than displacing established neighbours.
    static func spatialOrder(current: [CGRect], targets: [CGRect], newcomers: Set<Int>) -> [Int] {
        guard current.count == targets.count, !current.isEmpty else { return [] }
        var best = Array(current.indices), bestCost = CGFloat.greatestFiniteMagnitude
        let width = max(1, targets.map(\.maxX).max()! - targets.map(\.minX).min()!)
        let height = max(1, targets.map(\.maxY).max()! - targets.map(\.minY).min()!)
        func visit(_ order: [Int], _ remaining: [Int]) {
            if !remaining.isEmpty {
                for index in remaining { visit(order + [index], remaining.filter { $0 != index }) }
                return
            }
            var cost: CGFloat = 0
            for (slot, index) in order.enumerated() {
                let dx = (current[index].midX - targets[slot].midX) / width
                let dy = (current[index].midY - targets[slot].midY) / height
                cost += (dx * dx + dy * dy) * (newcomers.contains(index) ? 0.01 : 1)
                for otherSlot in 0..<slot {
                    let other = order[otherSlot]
                    guard !newcomers.contains(index), !newcomers.contains(other) else { continue }
                    let oldX = current[index].midX - current[other].midX
                    let oldY = current[index].midY - current[other].midY
                    if abs(oldX) > 40 && oldX * (targets[slot].midX - targets[otherSlot].midX) < 0 { cost += 10 }
                    if abs(oldY) > 40 && oldY * (targets[slot].midY - targets[otherSlot].midY) < 0 { cost += 10 }
                }
            }
            if cost < bestCost { bestCost = cost; best = order }
        }
        visit([], Array(current.indices))
        return best
    }

    /// Which window gets which slot: frontmost (newest) lands in the last slot.
    static func assignmentOrder(windowCount: Int) -> [Int]? {
        guard (2...maxTileCount).contains(windowCount) else { return nil }
        return Array(0..<windowCount)
    }

    static func middleThird(in screen: CGRect, gap: CGFloat = 8) -> CGRect {
        let left = LayoutFrameResolver.frame(for: .leftThird, in: screen, gap: gap)
        let right = LayoutFrameResolver.frame(for: .rightThird, in: screen, gap: gap)
        let x = left.maxX + gap
        return CGRect(
            x: x,
            y: left.minY,
            width: max(1, right.minX - gap - x),
            height: left.height
        )
    }

    /// 2×2 quarters: [top-left, top-right, bottom-left, bottom-right].
    static func grid2x2(in screen: CGRect, gap: CGFloat = 8, centerX: CGFloat? = nil) -> [CGRect]? {
        let left = LayoutFrameResolver.frame(for: .leftHalf, in: screen, gap: gap, centerX: centerX)
        let right = LayoutFrameResolver.frame(for: .rightHalf, in: screen, gap: gap, centerX: centerX)
        guard let (leftTop, leftBottom) = splitVertically(left, gap: gap),
              let (rightTop, rightBottom) = splitVertically(right, gap: gap)
        else { return nil }
        let frames = [leftTop, rightTop, leftBottom, rightBottom]
        guard frames.allSatisfy({ AXWindowOps.isWritableFrame($0) }) else { return nil }
        return frames
    }

    private static func splitVertically(_ region: CGRect, gap: CGFloat) -> (CGRect, CGRect)? {
        let innerH = region.height - gap
        guard innerH >= AXWindowOps.minWritableHeight * 2 else { return nil }
        let topH = (innerH / 2).rounded()
        let top = CGRect(x: region.minX, y: region.minY, width: region.width, height: topH)
        let bottomY = top.maxY + gap
        let bottom = CGRect(
            x: region.minX,
            y: bottomY,
            width: region.width,
            height: max(1, region.maxY - bottomY)
        )
        guard AXWindowOps.isWritableFrame(top), AXWindowOps.isWritableFrame(bottom) else { return nil }
        return (top, bottom)
    }
}
