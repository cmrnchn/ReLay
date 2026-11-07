import Foundation

/// A gap-aware slicing tree. Coordinates use a top-left origin; IDs survive edits.
public struct ConnectedLayout: Codable, Equatable {
    public enum Edge { case left, right, top, bottom }
    private enum Axis: String, Codable { case x, y }
    private indirect enum Node: Equatable, Codable {
        case leaf(Int)
        case split(Axis, CGFloat, Node, Node)

        private enum CodingKeys: String, CodingKey { case id, axis, ratio, first, second }
        init(from decoder: Decoder) throws {
            self = try Self.read(decoder, depth: 0)
        }
        private static func read(_ decoder: Decoder, depth: Int) throws -> Node {
            guard depth < 6 else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Tree too deep")) }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let id = try c.decodeIfPresent(Int.self, forKey: .id) {
                guard !c.contains(.axis), !c.contains(.first), !c.contains(.second), !c.contains(.ratio) else {
                    throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "Ambiguous node")
                }
                return .leaf(id)
            }
            let axis = try c.decode(Axis.self, forKey: .axis)
            let ratio = try c.decode(CGFloat.self, forKey: .ratio)
            guard ratio.isFinite, ratio > 0, ratio < 1 else {
                throw DecodingError.dataCorruptedError(forKey: .ratio, in: c, debugDescription: "Invalid ratio")
            }
            return .split(axis, ratio, try read(c.superDecoder(forKey: .first), depth: depth + 1), try read(c.superDecoder(forKey: .second), depth: depth + 1))
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .leaf(let id): try c.encode(id, forKey: .id)
            case let .split(axis, ratio, first, second):
                try c.encode(axis, forKey: .axis); try c.encode(ratio, forKey: .ratio)
                try c.encode(first, forKey: .first); try c.encode(second, forKey: .second)
            }
        }
        var ids: [Int] {
            switch self { case .leaf(let id): return [id]
            case let .split(_, _, a, b): return a.ids + b.ids }
        }
        func replacing(_ id: Int, with replacement: Node) -> Node {
            switch self {
            case .leaf(let value): return value == id ? replacement : self
            case let .split(axis, ratio, a, b): return .split(axis, ratio, a.replacing(id, with: replacement), b.replacing(id, with: replacement))
            }
        }
        func removing(_ id: Int) -> Node? {
            switch self {
            case .leaf(let value): return value == id ? nil : self
            case let .split(axis, ratio, a, b):
                let left = a.removing(id), right = b.removing(id)
                if let left, let right { return .split(axis, ratio, left, right) }
                return left ?? right
            }
        }
    }
    private var root: Node
    private var nextID: Int
    public var blockIDs: [Int] { root.ids }

    public init(count: Int = 2) {
        let count = min(6, max(1, count))
        func balanced(_ ids: [Int], _ axis: Axis) -> Node {
            guard ids.count > 1 else { return .leaf(ids[0]) }
            let cut = (ids.count + 1) / 2
            return .split(axis, CGFloat(cut) / CGFloat(ids.count), balanced(Array(ids.prefix(cut)), axis == .x ? .y : .x), balanced(Array(ids.dropFirst(cut)), axis == .x ? .y : .x))
        }
        root = balanced(Array(0..<count), .x)
        nextID = count
    }
    private init(root: Node, nextID: Int) { self.root = root; self.nextID = nextID }
    private enum CodingKeys: String, CodingKey { case root, nextID }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = try c.decode(Node.self, forKey: .root)
        nextID = try c.decode(Int.self, forKey: .nextID)
        let ids = root.ids
        guard (1...6).contains(ids.count), Set(ids).count == ids.count,
              let largest = ids.max(), largest < Int.max, nextID > largest else {
            throw DecodingError.dataCorruptedError(forKey: .root, in: c, debugDescription: "Invalid leaf IDs or count")
        }
    }

    private struct Limits {
        var minW: CGFloat = 0; var minH: CGFloat = 0
        var maxW: CGFloat = .infinity; var maxH: CGFloat = .infinity
        var valid: Bool { minW <= maxW && minH <= maxH }
    }
    private func limits(_ node: Node, _ mins: [Int: CGSize], _ maxs: [Int: CGSize], _ gap: CGFloat) -> Limits? {
        switch node {
        case .leaf(let id):
            let low = mins[id] ?? .zero
            let high = maxs[id] ?? CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
            guard low.width.isFinite, low.height.isFinite, low.width >= 0, low.height >= 0,
                  !high.width.isNaN, !high.height.isNaN, high.width > 0, high.height > 0 else { return nil }
            let result = Limits(minW: low.width, minH: low.height, maxW: high.width, maxH: high.height)
            return result.valid ? result : nil
        case let .split(axis, _, a, b):
            guard let a = limits(a, mins, maxs, gap), let b = limits(b, mins, maxs, gap) else { return nil }
            let result: Limits
            if axis == .x {
                result = Limits(minW: a.minW + b.minW + gap, minH: max(a.minH,b.minH), maxW: a.maxW + b.maxW + gap, maxH: max(a.maxH,b.maxH))
            } else {
                result = Limits(minW: max(a.minW,b.minW), minH: a.minH + b.minH + gap, maxW: max(a.maxW,b.maxW), maxH: a.maxH + b.maxH + gap)
            }
            return result.valid ? result : nil
        }
    }
    private func capped(_ rect: CGRect, by limit: Limits) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: min(rect.width, limit.maxW), height: min(rect.height, limit.maxH))
    }
    private func children(_ node: Node, in rect: CGRect, mins: [Int: CGSize], maxs: [Int: CGSize], gap: CGFloat) -> (CGRect, CGRect)? {
        guard case let .split(axis, ratio, a, b) = node,
              let limit = limits(node, mins, maxs, gap),
              let la = limits(a, mins, maxs, gap), let lb = limits(b, mins, maxs, gap) else { return nil }
        let rect = capped(rect, by: limit)
        let available = (axis == .x ? rect.width : rect.height) - gap
        let low = max(axis == .x ? la.minW : la.minH, available - (axis == .x ? lb.maxW : lb.maxH))
        let high = min(axis == .x ? la.maxW : la.maxH, available - (axis == .x ? lb.minW : lb.minH))
        guard available > 0, low <= high else { return nil }
        let extent = min(high, max(low, available * ratio))
        guard extent > 0, extent < available else { return nil }
        if axis == .x {
            return (CGRect(x: rect.minX,y: rect.minY,width: extent,height: rect.height), CGRect(x: rect.minX + extent + gap,y: rect.minY,width: available - extent,height: rect.height))
        }
        return (CGRect(x: rect.minX,y: rect.minY,width: rect.width,height: extent), CGRect(x: rect.minX,y: rect.minY + extent + gap,width: rect.width,height: available - extent))
    }
    public func frames(in bounds: CGRect, minimums: [Int: CGSize] = [:], maximums: [Int: CGSize] = [:], gap: CGFloat = 0) -> [Int: CGRect]? {
        guard Self.valid(bounds), gap.isFinite, gap >= 0,
              let limit = limits(root, minimums, maximums, gap),
              bounds.width >= limit.minW, bounds.height >= limit.minH else { return nil }
        var result: [Int: CGRect] = [:]
        func visit(_ node: Node, _ rect: CGRect) -> Bool {
            switch node {
            case .leaf(let id):
                guard let limit = limits(node, minimums, maximums, gap) else { return false }
                let frame = capped(rect, by: limit)
                guard frame.width >= limit.minW, frame.height >= limit.minH else { return false }
                result[id] = frame; return true
            case let .split(_, _, a, b):
                guard let (ra, rb) = children(node, in: rect, mins: minimums, maxs: maximums, gap: gap) else { return false }
                return visit(a, ra) && visit(b, rb)
            }
        }
        return visit(root, bounds) ? result : nil
    }
    @discardableResult public mutating func split(blockID: Int) -> Bool {
        guard blockIDs.count < 6, nextID < Int.max,
              let rect = frames(in: CGRect(x: 0,y: 0,width: 1,height: 1))?[blockID] else { return false }
        root = root.replacing(blockID, with: .split(rect.width >= rect.height ? .x : .y, 0.5, .leaf(blockID), .leaf(nextID)))
        nextID += 1
        return true
    }
    @discardableResult public mutating func remove(blockID: Int) -> Bool {
        guard blockIDs.count > 1, blockIDs.contains(blockID), let replacement = root.removing(blockID) else { return false }
        root = replacement; return true
    }
    public mutating func swap(_ first: Int, _ second: Int) {
        guard first != second, blockIDs.contains(first), blockIDs.contains(second) else { return }
        func visit(_ node: Node) -> Node {
            switch node {
            case .leaf(let id): return .leaf(id == first ? second : id == second ? first : id)
            case let .split(axis, ratio, a, b): return .split(axis, ratio, visit(a), visit(b))
            }
        }
        root = visit(root)
    }
    @discardableResult public mutating func resize(blockID: Int, edge: Edge, to point: CGPoint, in bounds: CGRect, minimums: [Int: CGSize] = [:], maximums: [Int: CGSize] = [:], gap: CGFloat = 0) -> Bool {
        guard point.x.isFinite, point.y.isFinite,
              let all = frames(in: bounds, minimums: minimums, maximums: maximums, gap: gap), let leaf = all[blockID] else { return false }
        let horizontal = edge == .left || edge == .right
        let trailing = edge == .right || edge == .bottom
        let leafEdge = horizontal ? (trailing ? leaf.maxX : leaf.minX) : (trailing ? leaf.maxY : leaf.minY)
        var handled = false
        func visit(_ node: Node, _ rect: CGRect) -> Node {
            guard case let .split(axis, ratio, a, b) = node,
                  let limit = limits(node, minimums, maximums, gap),
                  let (ra, rb) = children(node, in: rect, mins: minimums, maxs: maximums, gap: gap) else { return node }
            let rect = capped(rect, by: limit)
            let inA = a.ids.contains(blockID)
            let aa = inA ? visit(a, ra) : a
            let bb = inA ? b : visit(b, rb)
            if handled { return .split(axis, ratio, aa, bb) }
            let child = inA ? ra : rb
            let childEdge = horizontal ? (trailing ? child.maxX : child.minX) : (trailing ? child.maxY : child.minY)
            guard (axis == .x) == horizontal, inA == trailing, abs(childEdge - leafEdge) < 0.000001 else { return node }
            let available = (horizontal ? rect.width : rect.height) - gap
            let coordinate = horizontal ? point.x : point.y
            let origin = horizontal ? rect.minX : rect.minY
            let desired = coordinate - origin - (trailing ? 0 : gap)
            guard let la = limits(a, minimums, maximums, gap), let lb = limits(b, minimums, maximums, gap) else { return node }
            let low = max(horizontal ? la.minW : la.minH, available - (horizontal ? lb.maxW : lb.maxH))
            let high = min(horizontal ? la.maxW : la.maxH, available - (horizontal ? lb.minW : lb.minH))
            let extent = min(high, max(low, desired))
            let newRatio = extent / available
            guard newRatio > 0, newRatio < 1 else { return node }
            handled = true
            return .split(axis, newRatio, a, b)
        }
        let updated = visit(root, bounds)
        guard handled else { return false }
        root = updated; return true
    }
    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0 && rect.maxX.isFinite && rect.maxY.isFinite
    }
    /// Imports a complete, non-overlapping guillotine tiling (including normalized presets).
    public static func from(rectangles: [Int: CGRect]) -> ConnectedLayout? {
        guard (1...6).contains(rectangles.count), rectangles.values.allSatisfy(valid), let largest = rectangles.keys.max(), largest < Int.max else { return nil }
        let tolerance: CGFloat = 0.0000001
        func build(_ entries: [(key: Int, value: CGRect)], _ region: CGRect) -> Node? {
            if entries.count == 1 {
                let r = entries[0].value
                guard abs(r.minX-region.minX) <= tolerance, abs(r.minY-region.minY) <= tolerance, abs(r.maxX-region.maxX) <= tolerance, abs(r.maxY-region.maxY) <= tolerance else { return nil }
                return .leaf(entries[0].key)
            }
            for axis in [Axis.x, .y] {
                let cuts = Set(entries.map { axis == .x ? $0.value.maxX : $0.value.maxY }).sorted()
                for cut in cuts {
                    let start = axis == .x ? region.minX : region.minY
                    let end = axis == .x ? region.maxX : region.maxY
                    guard cut > start + tolerance, cut < end - tolerance else { continue }
                    let a = entries.filter { (axis == .x ? $0.value.maxX : $0.value.maxY) <= cut + tolerance }
                    let b = entries.filter { (axis == .x ? $0.value.minX : $0.value.minY) >= cut - tolerance }
                    guard !a.isEmpty, !b.isEmpty, a.count + b.count == entries.count else { continue }
                    let ra = axis == .x ? CGRect(x: region.minX,y: region.minY,width: cut-start,height: region.height) : CGRect(x: region.minX,y: region.minY,width: region.width,height: cut-start)
                    let rb = axis == .x ? CGRect(x: cut,y: region.minY,width: end-cut,height: region.height) : CGRect(x: region.minX,y: cut,width: region.width,height: end-cut)
                    if let left = build(a, ra), let right = build(b, rb) { return .split(axis, (cut-start)/(end-start), left, right) }
                }
            }
            return nil
        }
        let region = rectangles.values.reduce(CGRect.null) { $0.union($1) }
        guard valid(region), let root = build(rectangles.sorted { $0.key < $1.key }, region) else { return nil }
        return ConnectedLayout(root: root, nextID: largest + 1)
    }
}
