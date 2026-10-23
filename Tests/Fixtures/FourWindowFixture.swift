import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
var windows: [NSWindow] = []
for index in 0..<4 {
    let window = NSWindow(contentRect: NSRect(x: 80 + index * 30, y: 100 + index * 30, width: 700, height: 500),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    if index == 2, ProcessInfo.processInfo.environment["RELAY_FIXTURE_FIXED_SIZE"] == "1" {
        window.setContentSize(CGSize(width: 668, height: 578))
        window.minSize = CGSize(width: 668, height: 600)
        window.maxSize = CGSize(width: 668, height: 600)
    } else if index == 3, let value = ProcessInfo.processInfo.environment["RELAY_FIXTURE_MIN_HEIGHT"], let height = Double(value) {
        window.minSize = CGSize(width: 640, height: height)
    } else { window.minSize = CGSize(width: 320, height: 280) }
    window.isReleasedWhenClosed = false
    window.title = "ReLay grid fixture \(index)"
    window.orderFront(nil)
    windows.append(window)
}
app.run()
