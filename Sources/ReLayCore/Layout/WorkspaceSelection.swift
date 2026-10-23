import Foundation

enum WorkspaceSelection {
    enum Offer: Equatable {
        case fits, needsWindows, doesNotFit
        var isOffered: Bool { self != .doesNotFit }
    }
    static func offer(assignments: [Int: String], available: [String: Int], fits: Bool) -> Offer {
        guard !assignments.isEmpty else { return .doesNotFit }
        if !shortages(assignments: assignments, available: available).isEmpty { return .needsWindows }
        return fits ? .fits : .doesNotFit
    }
    static func shortages(assignments: [Int: String], available: [String: Int]) -> [String: Int] {
        let required = assignments.values.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return required.reduce(into: [:]) { result, pair in
            let shortage = pair.value - available[pair.key, default: 0]
            if shortage > 0 { result[pair.key] = shortage }
        }
    }
    static func resolve<Window>(assignments: [Int: String], windows: (String) -> [Window]) -> [Int: Window]? {
        var available = Dictionary(uniqueKeysWithValues: Set(assignments.values).map { ($0, windows($0)) })
        var resolved: [Int: Window] = [:]
        for slot in assignments.keys.sorted() {
            let app = assignments[slot]!
            guard var list = available[app], !list.isEmpty else { return nil }
            resolved[slot] = list.removeFirst(); available[app] = list
        }
        return resolved
    }
}

/// An old cancelled operation cannot clear or update a newer restore.
struct WorkspaceOperationGate {
    private(set) var current: UUID?
    mutating func begin() -> UUID { let id = UUID(); current = id; return id }
    mutating func cancel() { current = nil }
    func owns(_ id: UUID) -> Bool { current == id }
    @discardableResult mutating func finish(_ id: UUID) -> Bool {
        guard owns(id) else { return false }
        current = nil; return true
    }
}
