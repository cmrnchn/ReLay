import AppKit

@MainActor enum WorkspaceApplicationLauncher {
    static func launch(bundleID: String, applicationURL: URL? = nil) async throws {
        guard WindowMutabilityPolicy.decision(for: bundleID) == .allow,
              let url = applicationURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw NSError(domain: "ReLay", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "The app \(bundleID) is unavailable. Install it before restoring this workspace."])
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}
