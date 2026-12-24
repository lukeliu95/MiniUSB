import AppKit
import Darwin
import IOKit

enum Profile: Int, CaseIterable {
    case motion, balanced, text
    var title: String { ["流畅", "均衡", "精细"][rawValue] }
    var width: Int { [1280, 1536, 2048][rawValue] }
    var height: Int { width * 3 / 4 }
    var fps: Int { [60, 40, 30][rawValue] }
    var quality: Double { [0.82, 0.86, 0.92][rawValue] }
    var dimensions: String { "\(width) × \(height)" }
}

struct USBLink: Equatable {
    let name: String
    let address: String
    var index: UInt32 { if_nametoindex(name) }
    static let loopback = USBLink(name: "lo0", address: "127.0.0.1")

    static func address(of iface: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let c = cursor {
            let v = c.pointee
            cursor = v.ifa_next
            guard String(cString: v.ifa_name) == iface,
                  v.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let a = v.ifa_addr, a.pointee.sa_family == AF_INET else { continue }
            var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }

    static func devices() -> [USBLink] {
        var ports: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOEthernetInterface"), &ports) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(ports) }
        var result: [USBLink] = []
        func prop(_ node: io_registry_entry_t, _ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        func isTablet(_ node: io_registry_entry_t) -> Bool {
            var n = node
            IOObjectRetain(n)
            defer { IOObjectRelease(n) }
            var ncm = false
            for _ in 0..<12 {
                if IOObjectConformsTo(n, "AppleUSBNCMData") != 0 { ncm = true }
                if ncm, prop(n, "USB Product Name") as? String == "iPad",
                   (prop(n, "idVendor") as? NSNumber)?.intValue == 1452 { return true }
                var parent: io_registry_entry_t = 0
                guard IORegistryEntryGetParentEntry(n, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
                IOObjectRelease(n)
                n = parent
            }
            return false
        }
        while true {
            let p = IOIteratorNext(ports)
            guard p != 0 else { break }
            defer { IOObjectRelease(p) }
            guard let name = prop(p, "BSD Name") as? String, isTablet(p),
                  let ip = address(of: name), ip.hasPrefix("169.254.") else { continue }
            result.append(USBLink(name: name, address: ip))
        }
        return result
    }
}

func existingScreen() -> Bool {
    NSScreen.screens.contains {
        let name = $0.localizedName.replacingOccurrences(of: " ", with: "").lowercased()
        return name.hasPrefix("miniusb")
    }
}

enum MiniError: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case let .message(s): return s } }
}

// vfb owns the display. Closing this pipe stops just our instance.
final class ScreenOwner {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var timeout: DispatchWorkItem?
    private var started = false
    private(set) var id: CGDirectDisplayID?
    var onReady: ((CGDirectDisplayID) -> Void)?
    var onExit: ((String) -> Void)?
    func start() throws {
        guard let url = Bundle.main.url(forAuxiliaryExecutable: "vfb") else {
            throw MiniError.message("找不到随附的 vfb，请重新安装工具。")
        }
        process.executableURL = url
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.arguments = ["-screen", "0", "1024x768x24", "-name", "MiniUSB Retina", "-refresh", "60", "-scale", "2", "-gamut", "srgb", "-eofexit", "-displayfd", "1"]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.onExit?("副屏进程已退出。") }
        }
        try process.run()
        started = true
        let work = DispatchWorkItem { [weak self] in
            if let self, self.id == nil { self.onExit?("创建副屏超时。") }
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 18, execute: work)
        let file = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = file.availableData
            let id = UInt32(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            DispatchQueue.main.async {
                guard let self, self.started, self.process.isRunning, let id, id != 0 else { return }
                self.timeout?.cancel()
                self.id = id
                self.onReady?(id)
            }
        }
    }
    func owns(_ target: CGDirectDisplayID) -> Bool {
        started && process.isRunning && id == target &&
        CGDisplayIsOnline(target) != 0 && CGDisplayIsBuiltin(target) == 0 &&
        CGDisplayIsInMirrorSet(target) == 0 && target != CGMainDisplayID() &&
        CGDisplayBounds(target).width == 1024 && CGDisplayBounds(target).height == 768 &&
        CGDisplayCopyDisplayMode(target)?.pixelWidth == 2048
    }
    func stop() {
        guard started else { return }
        started = false
        timeout?.cancel()
        process.terminationHandler = nil
        onReady = nil; onExit = nil
        try? input.fileHandleForWriting.close()
        let child = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if child.isRunning { child.terminate() }
        }
    }
    deinit { stop() }
}
