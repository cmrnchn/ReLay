import CoreGraphics

/// Reading comfort is separate from an app's hard native size limits.
enum WindowSizingPolicy {
    static let readableWebWidth: CGFloat = 800
    static func minimum(bundleID: String, observed: CGSize, webContentInset: CGFloat? = nil) -> CGSize {
        let browsers: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
            "org.chromium.Chromium", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
            "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "company.thebrowser.Browser", "com.kagi.kagimacOS"]
        guard browsers.contains(bundleID) || webContentInset != nil else { return observed }
        return CGSize(width: max(observed.width, readableWebWidth + max(0, webContentInset ?? 0)), height: observed.height)
    }
}
