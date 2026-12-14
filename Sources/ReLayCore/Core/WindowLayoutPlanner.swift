import CoreGraphics

/// Plans complete layouts against the minimum sizes observed from actual AX writes.
enum WindowLayoutPlanner {
    enum Plan { case grid; case companions(WindowLayoutState); case spatial([CGRect]) }
    private indirect enum Tree {
        case leaf(Int)
        case split(Bool, Tree, Tree, CGFloat) // true: left/right; false: top/bottom
        func minimum(_ sizes: [CGSize], gap: CGFloat) -> CGSize {
            switch self {
            case .leaf(let i): return sizes[i]
            case .split(let vertical, let a, let b, _):
                let x = a.minimum(sizes, gap: gap), y = b.minimum(sizes, gap: gap)
                return vertical ? CGSize(width: x.width + gap + y.width, height: max(x.height, y.height))
                                : CGSize(width: max(x.width, y.width), height: x.height + gap + y.height)
            }
        }
        func maximum(_ sizes: [CGSize], gap: CGFloat) -> CGSize {
            switch self {
            case .leaf(let i): return sizes[i]
            case .split(let vertical, let a, let b, _):
                let x = a.maximum(sizes, gap: gap), y = b.maximum(sizes, gap: gap)
                // A capped child may occupy less of the cross-axis than its
                // neighbour. It must not cap the neighbour's usable region.
                return vertical ? CGSize(width: x.width + gap + y.width, height: max(x.height, y.height))
                                : CGSize(width: max(x.width, y.width), height: x.height + gap + y.height)
            }
        }
        func place(in rect: CGRect, sizes: [CGSize], maximums: [CGSize], gap: CGFloat, output: inout [Int: CGRect]) {
            let capacity = maximum(maximums, gap: gap)
            let rect = CGRect(origin: rect.origin, size: CGSize(width: min(rect.width, capacity.width),
                                                              height: min(rect.height, capacity.height)))
            switch self {
            case .leaf(let i): output[i] = rect
            case .split(let vertical, let a, let b, let fraction):
                let am = a.minimum(sizes, gap: gap), bm = b.minimum(sizes, gap: gap)
                let ax = a.maximum(maximums, gap: gap), bx = b.maximum(maximums, gap: gap)
                let total = (vertical ? rect.width : rect.height) - gap
                let lower = max(vertical ? am.width : am.height, total - (vertical ? bx.width : bx.height))
                let upper = min(vertical ? ax.width : ax.height, total - (vertical ? bm.width : bm.height))
                let first = max(lower, min((total * fraction).rounded(), upper))
                let ar = vertical ? CGRect(x: rect.minX, y: rect.minY, width: first, height: rect.height)
                                  : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: first)
                let br = vertical ? CGRect(x: ar.maxX + gap, y: rect.minY, width: total - first, height: rect.height)
                                  : CGRect(x: rect.minX, y: ar.maxY + gap, width: rect.width, height: total - first)
                a.place(in: ar, sizes: sizes, maximums: maximums, gap: gap, output: &output)
                b.place(in: br, sizes: sizes, maximums: maximums, gap: gap, output: &output)
            }
        }
    }

    /// Collapse vacant cells while retaining the surviving spatial hierarchy.
    private static func spatialTree(_ frames: [CGRect], indices: [Int], screen: CGRect) -> Tree {
        guard indices.count > 1 else { return .leaf(indices[0]) }
        var bestGap: CGFloat = -1
        var vertical = true, cut = 1, order = indices.sorted()
        for axis in [true, false] {
            let sorted = indices.sorted {
                let a = axis ? frames[$0].midX : frames[$0].midY
                let b = axis ? frames[$1].midX : frames[$1].midY
                return a == b ? $0 < $1 : a < b
            }
            for i in 1..<sorted.count {
                let a = frames[sorted[i - 1]], b = frames[sorted[i]]
                let gap = axis ? (b.midX - a.midX) / max(1, screen.width)
                               : (b.midY - a.midY) / max(1, screen.height)
                if gap > bestGap + 0.0001 { bestGap = gap; vertical = axis; cut = i; order = sorted }
            }
        }
        let first = Array(order.prefix(cut)), second = Array(order.dropFirst(cut))
        let a = first.map { frames[$0] }.reduce(CGRect.null) { $0.union($1) }
        let b = second.map { frames[$0] }.reduce(CGRect.null) { $0.union($1) }
        let union = a.union(b)
        let boundary = vertical ? (a.maxX + b.minX) / 2 : (a.maxY + b.minY) / 2
        let fraction = vertical ? (boundary - union.minX) / max(1, union.width)
                                : (boundary - union.minY) / max(1, union.height)
        return .split(vertical,
            spatialTree(frames, indices: first, screen: screen),
            spatialTree(frames, indices: second, screen: screen),
            max(0.15, min(0.85, fraction)))
    }
    static func frames(plan: Plan, minimumSizes: [CGSize], maximumSizes: [CGSize]? = nil, fallbackFrames: [CGRect]? = nil, in screen: CGRect, gap: CGFloat, centerX: CGFloat? = nil) -> [CGRect]? {
        guard !screen.isEmpty, !minimumSizes.isEmpty else { return nil }
        let rect = screen.insetBy(dx: gap / 2, dy: gap / 2)
        let halfFraction = max(0, min(1, ((centerX ?? screen.midX) - rect.minX - gap / 2) / max(1, rect.width - gap)))
        let sizes = minimumSizes
        let maximums = maximumSizes ?? Array(repeating: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), count: sizes.count)
        guard maximums.count == sizes.count, zip(sizes, maximums).allSatisfy({
            $0.0.width <= $0.1.width && $0.0.height <= $0.1.height
        }) else { return nil }
        if case .grid = plan, sizes.count == 4 {
            let width = rect.width - gap, height = rect.height - gap
            let leftMin = max(sizes[0].width, sizes[2].width), rightMin = max(sizes[1].width, sizes[3].width)
            let topMin = max(sizes[0].height, sizes[1].height), bottomMin = max(sizes[2].height, sizes[3].height)
            let leftMax = min(maximums[0].width, maximums[2].width), rightMax = min(maximums[1].width, maximums[3].width)
            let topMax = min(maximums[0].height, maximums[1].height), bottomMax = min(maximums[2].height, maximums[3].height)
            if leftMin <= leftMax, rightMin <= rightMax, topMin <= topMax, bottomMin <= bottomMax,
               leftMin + rightMin <= width, topMin + bottomMin <= height,
               leftMax + rightMax >= width, topMax + bottomMax >= height {
                let left = max(leftMin, width - rightMax, min((width * halfFraction).rounded(), leftMax, width - rightMin))
                let top = max(topMin, height - bottomMax, min((height / 2).rounded(), topMax, height - bottomMin))
                return [CGRect(x: rect.minX, y: rect.minY, width: left, height: top),
                        CGRect(x: rect.minX + left + gap, y: rect.minY, width: width - left, height: top),
                        CGRect(x: rect.minX, y: rect.minY + top + gap, width: left, height: height - top),
                        CGRect(x: rect.minX + left + gap, y: rect.minY + top + gap, width: width - left, height: height - top)]
            }
        }
        var trees: [Tree] = []
        switch plan {
        case .spatial(let current):
            guard current.count == sizes.count else { return nil }
            trees = [spatialTree(current, indices: Array(current.indices), screen: screen)]
        case .grid:
            if sizes.count == 4 {
                trees = [.split(false, .split(true, .leaf(0), .leaf(1), halfFraction),
                                      .split(true, .leaf(2), .leaf(3), halfFraction), 0.5),
                         .split(true, .split(false, .leaf(0), .leaf(2), 0.5),
                                     .split(false, .leaf(1), .leaf(3), 0.5), halfFraction)]
            }
            if sizes.count == 2 { trees = [.split(true, .leaf(0), .leaf(1), halfFraction)] }
            if sizes.count == 3 { trees = [.split(true, .leaf(0), .split(true, .leaf(1), .leaf(2), 0.5), 1.0 / 3)] }
        case .companions(let layout):
            guard (2...4).contains(sizes.count) else { return nil }
            let left: Bool, fraction: CGFloat
            switch layout {
            case .leftHalf: left = true; fraction = halfFraction
            case .rightHalf: left = false; fraction = 1 - halfFraction
            case .leftThird: left = true; fraction = 1.0 / 3
            case .rightThird: left = false; fraction = 1.0 / 3
            case .leftTwoThirds: left = true; fraction = 2.0 / 3
            case .rightTwoThirds: left = false; fraction = 2.0 / 3
            default: return nil
            }
            var peers: [Tree] = []
            if sizes.count == 2 { peers = [.leaf(1)] }
            if sizes.count == 3 { peers = [.split(false, .leaf(1), .leaf(2), 0.5)] }
            if sizes.count == 4 {
                peers = [.split(false, .leaf(1), .split(false, .leaf(2), .leaf(3), 0.5), 1.0 / 3)]
                // Prefer the tallest peer as the full-width cell when three rows cannot fit.
                for big in (1...3).sorted(by: { sizes[$0].height > sizes[$1].height }) {
                    let small = (1...3).filter { $0 != big }
                    peers.append(.split(false, .leaf(big), .split(true, .leaf(small[0]), .leaf(small[1]), 0.5), 0.5))
                }
            }
            trees = peers.map { left ? .split(true, .leaf(0), $0, fraction)
                                    : .split(true, $0, .leaf(0), 1 - fraction) }
        }
        for tree in trees {
            let minimum = tree.minimum(sizes, gap: gap)
            let maximum = tree.maximum(maximums, gap: gap)
            guard minimum.width <= rect.width, minimum.height <= rect.height,
                  minimum.width <= maximum.width, minimum.height <= maximum.height else { continue }
            var output: [Int: CGRect] = [:]
            tree.place(in: rect, sizes: sizes, maximums: maximums, gap: gap, output: &output)
            return (0..<sizes.count).compactMap { output[$0] }
        }
        if case .companions = plan, let fallbackFrames, fallbackFrames.count == sizes.count {
            return frames(plan: .spatial(fallbackFrames), minimumSizes: sizes, maximumSizes: maximums, in: screen, gap: gap)
        }
        return nil
    }
}
