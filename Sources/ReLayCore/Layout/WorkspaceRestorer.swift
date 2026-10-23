import Foundation

enum WorkspaceRestoreError: LocalizedError {
    case noAssignments, windowsUnavailable([String]), cannotFit
    var errorDescription: String? {
        switch self {
        case .noAssignments: return "Assign at least one app before restoring this workspace."
        case .windowsUnavailable(let apps): return "Waiting for app windows timed out: \(apps.joined(separator: ", ")). Open the required windows, then try again. No layout was applied."
        case .cannotFit: return "This workspace cannot fit the current display and app size limits. No layout was applied."
        }
    }
}

/// Launch and window-readiness are separate: a running process is not a ready window.
@MainActor final class WorkspaceRestorer<Window> {
    private let windows: (String) -> [Window]
    private let launch: (String) async throws -> Void
    private let pause: () async throws -> Void
    private let attempts: Int
    init(windows: @escaping (String) -> [Window], launch: @escaping (String) async throws -> Void,
         pause: @escaping () async throws -> Void = { try await Task.sleep(nanoseconds: 100_000_000) }, attempts: Int = 150) {
        self.windows = windows; self.launch = launch; self.pause = pause; self.attempts = attempts
    }
    func restore(assignments: [Int: String], apply: ([Int: Window]) throws -> Bool) async throws {
        guard !assignments.isEmpty else { throw WorkspaceRestoreError.noAssignments }
        let apps = Set(assignments.values).sorted()
        for app in apps {
            try Task.checkCancellation()
            if windows(app).isEmpty { try await launch(app) }
        }
        for attempt in 0...attempts {
            try Task.checkCancellation()
            if let resolved = WorkspaceSelection.resolve(assignments: assignments, windows: windows) {
                guard try apply(resolved) else { throw WorkspaceRestoreError.cannotFit }
                return
            }
            if attempt < attempts { try await pause() }
        }
        throw WorkspaceRestoreError.windowsUnavailable(apps)
    }
}
