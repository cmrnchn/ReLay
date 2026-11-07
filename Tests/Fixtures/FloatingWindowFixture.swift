import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let document = NSWindow(contentRect: NSRect(x: 180, y: 150, width: 900, height: 700),
    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
document.title = "ReLay floating fixture document"
document.minSize = CGSize(width: 320, height: 280)
if ProcessInfo.processInfo.environment["RELAY_FIXTURE_HIDDEN_MIN"] == "1" {
    document.setContentSize(CGSize(width: 1500, height: 1000))
    document.minSize = CGSize(width: 1300, height: 900)
}
document.isReleasedWhenClosed = false
document.orderFront(nil)
let panel = NSPanel(contentRect: NSRect(x: 320, y: 300, width: 600, height: 400),
    styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
panel.title = "ReLay floating fixture panel"
panel.isFloatingPanel = true
panel.level = .floating
panel.hidesOnDeactivate = false
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
panel.minSize = CGSize(width: 320, height: 280)
if ProcessInfo.processInfo.environment["RELAY_FIXTURE_NARROW_PANEL"] == "1" {
    panel.minSize = CGSize(width: 300, height: 60)
    panel.setFrame(NSRect(x: 320, y: 500, width: 300, height: 60), display: false)
}
panel.isReleasedWhenClosed = false
panel.orderFront(nil)
app.run()
