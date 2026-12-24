import WebKit
import AppKit

// A local, non-persistent WKWebView, with no browser window on the user's desktop.
@main enum WebKitCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Offscreen WebKit suspends frame callbacks. Simulate scheduling for transport tests only.
        config.userContentController.addUserScript(WKUserScript(source: "Object.defineProperty(document,'hidden',{get:function(){return false;}});window.requestAnimationFrame=function(f){return setTimeout(function(){f(performance.now());},16)};window.cancelAnimationFrame=clearTimeout;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: config)
        let port = Int(CommandLine.arguments[1])!
        precondition((10001...65535).contains(port))
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        var phase = 0, busy = false
        let expected = ["live:1280", "offline:", "live:1536"]
        view.load(URLRequest(url: url))
        var expiry = Date().addingTimeInterval(15)
        var last = ""
        while phase < expected.count && Date() < expiry {
            if !busy {
                busy = true
                view.evaluateJavaScript("document.body.getAttribute('data-state')+':'+(document.images[0].naturalWidth || document.getElementById('surface').width)") { result, error in
                    defer { busy = false }
                    if let state = result as? String, state != last {
                        last = state
                        if phase < expected.count && state.hasPrefix(expected[phase]) {
                            print("WebKit \(state)"); fflush(stdout)
                            phase += 1
                            expiry = Date().addingTimeInterval(15)
                        }
                    }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        if phase != expected.count { print("WebKit check timed out, last state \(last)"); exit(1) }
        view.stopLoading()
    }
}
