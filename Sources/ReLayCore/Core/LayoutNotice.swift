import AppKit

/// Nonactivating, short-lived feedback; no notification permission is needed.
enum LayoutNotice {
    private static var panel: NSPanel?
    private static var hideTask: DispatchWorkItem?
    private static var lastShown = -Double.infinity

    static func notEnoughSpace(on screen: CGRect) {
        show(title: "Not enough space", detail: "Windows left unchanged. Move or close an app.", on: screen)
    }
    static func restorationFailed(on screen: CGRect) {
        show(title: "Layout interrupted", detail: "Some windows could not be restored.", on: screen, force: true)
    }
    private static func show(title: String, detail: String, on screen: CGRect, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastShown > 1.5 else { return }
        lastShown = now
        if panel == nil {
            let view = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: 340, height: 64))
            view.material = .hudWindow; view.blendingMode = .behindWindow; view.state = .active
            view.wantsLayer = true; view.layer?.cornerRadius = 12
            let titleField = NSTextField(labelWithString: title)
            titleField.font = .boldSystemFont(ofSize: 14); titleField.tag = 1
            titleField.frame = CGRect(x: 18, y: 34, width: 310, height: 20)
            let detailField = NSTextField(labelWithString: detail)
            detailField.font = .systemFont(ofSize: 11); detailField.textColor = .secondaryLabelColor; detailField.tag = 2
            detailField.frame = CGRect(x: 18, y: 12, width: 310, height: 17)
            view.addSubview(titleField); view.addSubview(detailField)
            let window = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            window.contentView = view; window.level = .floating
            window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
            window.ignoresMouseEvents = true; window.hidesOnDeactivate = false
            panel = window
        }
        (panel?.contentView?.viewWithTag(1) as? NSTextField)?.stringValue = title
        (panel?.contentView?.viewWithTag(2) as? NSTextField)?.stringValue = detail
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.maxY
        panel?.setFrameOrigin(CGPoint(x: max(screen.minX, screen.midX - 170),
            y: primaryHeight - screen.minY - min(screen.height, 100)))
        panel?.orderFrontRegardless()
        hideTask?.cancel()
        let task = DispatchWorkItem { panel?.orderOut(nil) }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: task)
    }
}
