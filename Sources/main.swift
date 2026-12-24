import AppKit
import SwiftUI

@MainActor final class MiniApp: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?
    private var window: NSWindow?
    private let model = Controller()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let active = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if let other = active.first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate(options: [])
            NSApp.terminate(nil); return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = item?.button {
            b.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "MiniUSB 有线副屏")
            b.toolTip = "MiniUSB 有线副屏"
            b.target = self; b.action = #selector(toggle)
        }
        model.open()
        let host = NSHostingView(rootView: Panel(model: model))
        host.sizingOptions = [.minSize, .maxSize, .intrinsicContentSize]
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                         styleMask: [.titled,.closable,.fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.title = "MiniUSB"
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true; w.contentView = host
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window = w
        w.center()
        show()
    }
    private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func toggle() {
        if window?.isKeyWindow == true { window?.orderOut(nil) }
        else { show() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { model.close() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    if CommandLine.arguments.contains("--diagnose") {
        app.setActivationPolicy(.prohibited)
        let helper = Bundle.main.url(forAuxiliaryExecutable: "vfb")
        let page = Bundle.main.url(forResource: "index", withExtension: "html")
        let executable = helper.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
        print("readOnly=true vfb=\(executable) receiver=\(page != nil) protected=\(existingScreen()) usbLinks=\(USBLink.devices().count)")
        if !executable || page == nil { exit(1) }
    } else {
        app.setActivationPolicy(.accessory)
        let delegate = MiniApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
