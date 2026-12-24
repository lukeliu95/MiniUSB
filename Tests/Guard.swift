import AppKit

// This target has no bundled HTML or helper, even if previous-display detection changes.
@main enum GuardCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let screens = NSScreen.screens.count
        precondition(Bundle.main.url(forAuxiliaryExecutable: "vfb") == nil)
        precondition(Bundle.main.url(forResource: "index", withExtension: "html") == nil)
        guard existingScreen() else { print("No previous screen to test"); return }
        let controller = Controller()
        controller.open()
        controller.start()
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        precondition(controller.phase == .protected && controller.url.isEmpty && !controller.enabled)
        controller.close()
        precondition(NSScreen.screens.count == screens && existingScreen())
        print("PASS protected start + second attempt + timer + exit. Original display count \(screens) unchanged")
    }
}
