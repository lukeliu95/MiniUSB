import SwiftUI
import AppKit
@main enum Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = Controller()
        // No Controller.open, real capture, bind, or launched helper in preview.
        model.set(.protected, "当前连接保持不变。结束原副屏后，再点「启动副屏」。")
        for name in ["protected", "live"] {
            if name == "live" { model.previewLive() }
            let view = NSHostingView(rootView: Panel(model: model))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = view
            w.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let out = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png")
            try rep.representation(using: .png, properties: [:])!.write(to: out)
            print("preview \(name) \(view.bounds.width)x\(view.bounds.height)")
        }
    }
}
