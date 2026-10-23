import AppKit
import WebKit

final class Reporter: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let destination = ProcessInfo.processInfo.environment["RELAY_REFLOW_REPORT"],
              JSONSerialization.isValidJSONObject(message.body),
              let data = try? JSONSerialization.data(withJSONObject: message.body) else { return }
        try? data.write(to: URL(fileURLWithPath: destination), options: .atomic)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let reporter = Reporter()
let configuration = WKWebViewConfiguration()
configuration.userContentController.add(reporter, name: "report")
let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 678), configuration: configuration)
let window = NSWindow(contentRect: CGRect(x: 240, y: 180, width: 1100, height: 678),
                      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.title = "ReLay browser reflow fixture"
window.minSize = CGSize(width: 320, height: 280)
window.contentView = web
web.loadHTMLString("""
<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
<style>html{font:16px -apple-system}body{margin:20px}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(280px,100%),1fr));gap:20px}article{background:#edf1f7;padding:20px;border-radius:12px;box-sizing:border-box;min-width:0}h1{font-size:24px}p{overflow-wrap:anywhere}</style>
<h1>ReLay responsive content test</h1><main>
<article><h2>Research</h2><p>A responsive column with naturally wrapping content.</p></article>
<article><h2>Writing</h2><p>Real window resizing must trigger content layout.</p></article>
<article><h2>Notes</h2><p>No hidden horizontal overflow or browser zoom changes.</p></article>
</main><script>
let resizeCount=0;
function report(){window.webkit.messageHandlers.report.postMessage({width:innerWidth,scrollWidth:document.documentElement.scrollWidth,resizeCount:resizeCount})}
addEventListener('resize',()=>{resizeCount++;requestAnimationFrame(report)});
addEventListener('load',report);
</script>
""", baseURL: nil)
window.orderFront(nil)
app.run()
