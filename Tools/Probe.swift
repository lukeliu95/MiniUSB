import AppKit
@main enum Probe {
    static func main() {
        _ = NSApplication.shared
        print("previous=\(existingScreen()) displays=\(NSScreen.screens.count)")
        for l in USBLink.devices() { print("iPad USB interface \(l.name) link-local=\(l.address.hasPrefix("169.254."))") }
    }
}
