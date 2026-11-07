import CoreGraphics

enum FloatingExclusionPlanner {
    static func frames(current: [CGRect], minimumSizes: [CGSize], maximumSizes: [CGSize],
                       obstacles: [CGRect], screen: CGRect, gap: CGFloat) -> [CGRect]? {
        guard (1...6).contains(current.count), minimumSizes.count == current.count,
              maximumSizes.count == current.count, valid(screen), current.allSatisfy(valid),
              gap.isFinite, gap >= 0, obstacles.allSatisfy(valid),
              zip(minimumSizes, maximumSizes).allSatisfy({ low, high in
                  low.width.isFinite && low.height.isFinite && low.width > 0 && low.height > 0
                      && !high.width.isNaN && !high.height.isNaN
                      && low.width <= high.width && low.height <= high.height
              }) else { return nil }
        let blocked = obstacles.filter { !$0.intersection(screen).isEmpty }
        guard !blocked.isEmpty else {
            return WindowLayoutPlanner.frames(plan: .spatial(current), minimumSizes: minimumSizes,
                maximumSizes: maximumSizes, in: screen, gap: gap)
        }

        // Two guillotine decompositions retain both useful L-shaped arrangements.
        // Rectangles within a partition are disjoint; only the documents move.
        var partitions = [[screen]]
        for obstacle in blocked {
            let exclusion = obstacle.insetBy(dx: -gap / 2, dy: -gap / 2)
            partitions = Array(partitions.flatMap { regions -> [[CGRect]] in
                [true, false].map { vertical in regions.flatMap { subtract(exclusion, from: $0, vertical: vertical) } }
            }.prefix(16))
        }
        let area = screen.width * screen.height
        var best: [CGRect]?, bestCost = CGFloat.infinity
        for partition in partitions {
            let regions = partition.filter { region in
                minimumSizes.contains { $0.width + gap <= region.width && $0.height + gap <= region.height }
            }.sorted { a, b in a.width * a.height > b.width * b.height }
            guard !regions.isEmpty else { continue }
            var groups = Array(repeating: [Int](), count: regions.count)
            var cache: [String: [CGRect]] = [:], failed = Set<String>()

            func solve(_ region: Int, _ indices: [Int]) -> [CGRect]? {
                if indices.isEmpty { return [] }
                let key = "\(region):" + indices.map(String.init).joined(separator: ",")
                if let saved = cache[key] { return saved }
                if failed.contains(key) { return nil }
                let starts = indices.map { current[$0] }
                let mins = indices.map { minimumSizes[$0] }, maxs = indices.map { maximumSizes[$0] }
                let frames = WindowLayoutPlanner.frames(plan: .spatial(starts), minimumSizes: mins,
                    maximumSizes: maxs, in: regions[region], gap: gap)
                    ?? WindowLayoutPlanner.frames(plan: .grid, minimumSizes: mins,
                        maximumSizes: maxs, in: regions[region], gap: gap)
                guard let frames, frames.count == indices.count,
                      safe(frames, minima: mins, maxima: maxs, obstacles: blocked, screen: screen, gap: gap)
                else { failed.insert(key); return nil }
                cache[key] = frames
                return frames
            }

            func visit(_ index: Int) {
                if index < current.count {
                    // At most four candidate regions per document bounds the search
                    // even with several floaters, without a polling-time explosion.
                    let candidates = regions.indices.filter {
                        minimumSizes[index].width + gap <= regions[$0].width
                            && minimumSizes[index].height + gap <= regions[$0].height
                    }.sorted {
                        distance(current[index], regions[$0], screen) < distance(current[index], regions[$1], screen)
                    }.prefix(4)
                    for region in candidates {
                        groups[region].append(index)
                        if solve(region, groups[region]) != nil { visit(index + 1) }
                        groups[region].removeLast()
                    }
                    return
                }
                var output = Array(repeating: CGRect.zero, count: current.count)
                for region in regions.indices {
                    guard let frames = solve(region, groups[region]) else { return }
                    for (index, frame) in zip(groups[region], frames) { output[index] = frame }
                }
                var cost = -output.reduce(CGFloat(0)) { $0 + $1.width * $1.height } / area
                for i in output.indices {
                    cost += distance(current[i], output[i], screen) * 0.25
                    for j in 0..<i {
                        let dx = current[i].midX - current[j].midX, dy = current[i].midY - current[j].midY
                        if abs(dx) > 40 && dx * (output[i].midX - output[j].midX) < 0 { return }
                        if abs(dy) > 40 && dy * (output[i].midY - output[j].midY) < 0 { return }
                    }
                }
                if cost < bestCost { best = output; bestCost = cost }
            }
            visit(0)
        }
        return best
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite && !rect.isEmpty
    }
    private static func distance(_ a: CGRect, _ b: CGRect, _ screen: CGRect) -> CGFloat {
        let dx = (a.midX - b.midX) / screen.width, dy = (a.midY - b.midY) / screen.height
        return dx * dx + dy * dy
    }
    private static func subtract(_ obstacle: CGRect, from rect: CGRect, vertical: Bool) -> [CGRect] {
        let b = obstacle.intersection(rect)
        guard !b.isEmpty else { return [rect] }
        let left = CGRect(x: rect.minX, y: vertical ? rect.minY : b.minY,
                          width: b.minX - rect.minX, height: vertical ? rect.height : b.height)
        let right = CGRect(x: b.maxX, y: vertical ? rect.minY : b.minY,
                           width: rect.maxX - b.maxX, height: vertical ? rect.height : b.height)
        let top = CGRect(x: vertical ? b.minX : rect.minX, y: rect.minY,
                         width: vertical ? b.width : rect.width, height: b.minY - rect.minY)
        let bottom = CGRect(x: vertical ? b.minX : rect.minX, y: b.maxY,
                            width: vertical ? b.width : rect.width, height: rect.maxY - b.maxY)
        return [left, right, top, bottom].filter { !$0.isEmpty }
    }
    private static func safe(_ frames: [CGRect], minima: [CGSize], maxima: [CGSize],
                             obstacles: [CGRect], screen: CGRect, gap: CGFloat) -> Bool {
        for (i, frame) in frames.enumerated() {
            guard valid(frame), screen.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                  frame.width + 0.5 >= minima[i].width, frame.height + 0.5 >= minima[i].height,
                  frame.width <= maxima[i].width + 0.5, frame.height <= maxima[i].height + 0.5,
                  obstacles.allSatisfy({ frame.intersection($0.insetBy(dx: -max(0, gap - 1), dy: -max(0, gap - 1))).isEmpty }),
                  frames.prefix(i).allSatisfy({ frame.intersection($0).isEmpty }) else { return false }
        }
        return true
    }
}
