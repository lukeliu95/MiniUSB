import Foundation
import Darwin

struct VideoSample {
    let bytes: Data
    let sequence: UInt64
}

// One most recent frame, never a growing list. A slow receiver skips ahead.
final class Mailbox {
    private let mutex = NSCondition()
    private var current: VideoSample?
    private var seq: UInt64 = 0
    private var generation = 0
    private var peer: String?
    private var frameCount: UInt64 = 0
    private var byteCount: UInt64 = 0
    func counters() -> (UInt64, UInt64) {
        mutex.lock(); defer { mutex.unlock() }
        return (frameCount, byteCount)
    }
    private var samples: UInt64 = 0
    private var encoded: UInt64 = 0
    private var encodeMicros: UInt64 = 0
    private var writtenMicros: UInt64 = 0
    private var reportTime: TimeInterval = -100
    private var drawn: Int?
    private var requestedScale = false
    func captured() { mutex.lock(); samples &+= 1; mutex.unlock() }
    func encodedIn(_ seconds: Double) {
        mutex.lock(); defer { mutex.unlock() }
        encoded &+= 1; encodeMicros &+= UInt64(max(0, seconds * 1e6))
    }
    func measured(_ client: String, values: [Int]) -> [UInt64]? {
        mutex.lock(); defer { mutex.unlock() }
        guard peer == client, values.count == 12, values[0] >= 250 else { return nil }
        reportTime = ProcessInfo.processInfo.systemUptime
        drawn = min(120, Int(round(Double(values[4]) * 1000 / Double(values[0]))))
        requestedScale = values[10] == 1
        return [samples, encoded, encodeMicros, frameCount, byteCount, writtenMicros]
    }
    var latestDrawRate: Int? {
        mutex.lock(); defer { mutex.unlock() }
        return ProcessInfo.processInfo.systemUptime - reportTime < 3 ? drawn : nil
    }
    var compact: Bool {
        mutex.lock(); defer { mutex.unlock() }
        return requestedScale && ProcessInfo.processInfo.systemUptime - reportTime < 4
    }
    private var contact: TimeInterval = -100
    func latest(_ owner: Int) -> VideoSample? {
        mutex.lock(); defer { mutex.unlock() }
        return generation == owner ? current : nil
    }
    func keepAlive(_ owner: Int) { mutex.lock(); if generation == owner { contact = ProcessInfo.processInfo.systemUptime }; mutex.unlock() }
    private var times: [TimeInterval] = []
    var watching: Bool { mutex.lock(); defer { mutex.unlock() }; return peer != nil }
    func claim(_ client: String) -> Int {
        mutex.lock(); defer { mutex.unlock() }
        contact = -100; drawn = nil; requestedScale = false; generation += 1; peer = client; times.removeAll(keepingCapacity: true)
        mutex.broadcast()
        return generation
    }
    func active(_ ticket: Int) -> Bool { mutex.lock(); defer { mutex.unlock() }; return generation == ticket }
    func release(_ owner: Int? = nil) {
        mutex.lock(); defer { mutex.unlock() }
        guard owner == nil || owner == generation else { return }
        generation += 1; peer = nil; times.removeAll(keepingCapacity: true)
        mutex.broadcast()
    }
    func clear() { mutex.lock(); current = nil; mutex.unlock() }
    func update(_ data: Data) {
        mutex.lock(); defer { mutex.unlock() }
        seq &+= 1; current = VideoSample(bytes: data, sequence: seq); mutex.broadcast()
    }
    func next(_ prior: UInt64, owner: Int) -> VideoSample? {
        mutex.lock(); defer { mutex.unlock() }
        let until = Date().addingTimeInterval(1.4)
        while generation == owner && (current == nil || current?.sequence == prior) {
            if !mutex.wait(until: until) { break }
        }
        return generation == owner ? current : nil
    }
    func delivered(_ owner: Int, size: Int, seconds: Double = 0) {
        mutex.lock(); defer { mutex.unlock() }
        guard owner == generation else { return }
        let time = ProcessInfo.processInfo.systemUptime
        times.removeAll { time - $0 > 1 }
        times.append(time)
        frameCount &+= 1
        byteCount &+= UInt64(size)
        writtenMicros &+= UInt64(max(0, seconds*1e6))
    }
    func stats() -> (client: String?, fps: Int, live: Bool) {
        mutex.lock(); defer { mutex.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        return (peer, times.filter { now - $0 < 1 }.count, peer != nil && now - max(contact, times.last ?? -100) < 4.5)
    }
}

final class MJPEGServer {
    let link: USBLink
    let port: UInt16
    private let box: Mailbox
    private let page: Data
    private let lock = NSLock()
    private var meterUntil: TimeInterval = 0
    private var lastSample: TimeInterval = 0
    private var socket: Int32 = -1
    private var clients = Set<Int32>()
    private var stopped = false
    private let workers = DispatchQueue(label: "MiniUSB.requests", qos: .userInitiated, attributes: .concurrent)
    private let acceptor = DispatchQueue(label: "MiniUSB.accept")
    private var source: DispatchSourceRead?
    init(_ link: USBLink, port: UInt16, mailbox: Mailbox, page: Data) {
        self.link = link; self.port = port; self.box = mailbox; self.page = page
    }
    func start() throws {
        let test = link == .loopback
        guard socket == -1, !stopped, link.index > 0,
              test || (link.address.hasPrefix("169.254.") && USBLink.devices().contains(link)) else {
            throw MiniError.message("没有可用的 iPad 数据线连接。")
        }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MiniError.message("无法创建连接。") }
        var index = link.index, enable: Int32 = 1
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET); addr.sin_port = port.bigEndian
        let len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &enable, 4)
        guard inet_pton(AF_INET, link.address, &addr.sin_addr) == 1,
              setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, 4) == 0,
              withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }) == 0,
              listen(fd, 6) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            let cause = errno
            Darwin.close(fd)
            throw MiniError.message(cause == EADDRINUSE ? "端口 \(port) 已被占用，原连接未改变。" : "USB 地址暂时不可用。")
        }
        socket = fd
        let watcher = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptor)
        source = watcher
        watcher.setEventHandler { [weak self] in self?.incoming(fd) }
        watcher.setCancelHandler { Darwin.close(fd) }
        watcher.resume()
    }
    private func incoming(_ listener: Int32) {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let fd = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listener, $0, &len) }
        }
        guard fd >= 0 else { return }
        let peer = UInt32(bigEndian: addr.sin_addr.s_addr)
        let allowed = link == .loopback ? peer == 0x7f000001 : peer >> 16 == 0xa9fe
        lock.lock()
        guard allowed, !stopped, clients.count < 8 else { lock.unlock(); Darwin.close(fd); return }
        clients.insert(fd); lock.unlock()
        workers.async { [self] in
            defer { lock.lock(); clients.remove(fd); Darwin.close(fd); lock.unlock() }
            _ = fcntl(fd, F_SETFL, 0)
            var opt: Int32 = 1, buf: Int32 = 192 * 1024
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            let size = socklen_t(MemoryLayout<timeval>.size)
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &opt, 4)
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &buf, 4)
            _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &opt, 4)
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
            handle(fd)
        }
    }
    private func sendAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { ptr -> Bool in
            var offset = 0
            while offset < ptr.count {
                let n = Darwin.send(fd, ptr.baseAddress!.advanced(by: offset), ptr.count - offset, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
    // Only numeric counters from a short, explicitly requested benchmark. No pixel data.
    private func writeSample(_ values: [Int], totals: [UInt64]) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        guard !stopped, now < meterUntil, now - lastSample > 0.25 else { return }
        lastSample = now
        let fields = [String(now)] + totals.map { String($0) } + values.map { String($0) }
        let line = fields.joined(separator: ",") + "\n"
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        let file = dir.appendingPathComponent("MiniUSB-fps-\(ProcessInfo.processInfo.processIdentifier).csv")
        let f = Darwin.open(file.path, O_APPEND | O_CREAT | O_WRONLY | O_NOFOLLOW, 0o600)
        guard f >= 0 else { return }
        defer { Darwin.close(f) }
        _ = line.withCString { Darwin.write(f, $0, line.utf8.count) }
    }
    private func handle(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 2048), request = Data()
        let start = ProcessInfo.processInfo.systemUptime
        while request.count < 8192 && ProcessInfo.processInfo.systemUptime - start < 3 {
            let n = Darwin.recv(fd, &bytes, bytes.count, 0)
            guard n > 0 else { return }
            request.append(contentsOf: bytes.prefix(n))
            if request.range(of: Data("\r\n\r\n".utf8)) != nil { break }
        }
        let lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n")
        let tokens = lines[0].split(separator: " ")
        let host = "\(link.address):\(port)"
        guard tokens.count == 3, tokens[0] == "GET", lines.contains(where: { $0.lowercased() == "host: " + host }),
              let url = URLComponents(string: String(tokens[1])), url.host == nil else { return }
        let common = "Cache-Control: no-store, no-cache, must-revalidate\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nCross-Origin-Resource-Policy: same-origin\r\nConnection: close\r\n"
        func reply(_ body: Data, _ type: String, _ status: String = "200 OK") {
            _ = sendAll(Data("HTTP/1.1 \(status)\r\n\(common)Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body, to: fd)
        }
        if url.path == "/" || url.path == "/fps" || url.path == "/classic" {
            if url.path == "/fps" {
                lock.lock(); meterUntil = ProcessInfo.processInfo.systemUptime + 900; lock.unlock()
            }
            reply(page, "text/html; charset=utf-8"); return
        }
        let client = url.queryItems?.first(where: { $0.name == "id" })?.value ?? ""
        if url.path == "/sample", !client.isEmpty,
           let raw = url.queryItems?.first(where: { $0.name == "v" })?.value, raw.count < 160 {
            let numbers = raw.split(separator: ",").compactMap { Int($0) }
            var action = "normal"
            if numbers.count == 12 && numbers.allSatisfy({ (0...10000000).contains($0) }),
               let totals = box.measured(client, values: numbers), numbers[11] == 1 {
                writeSample(numbers, totals: totals)
                // Local test harness may select a short-lived preset. Never read paths from the peer.
                let preset = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/MiniUSB-test-mode")
                if let stamp = try? preset.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   abs(stamp.timeIntervalSinceNow) < 180,
                   let value = try? String(contentsOf: preset, encoding: .utf8).trimmingCharacters(in:.whitespacesAndNewlines),
                   ["serial","double","triple","small","done"].contains(value) { action = value }
            }
            reply(Data(action.utf8), "text/plain"); return
        }
        if url.path == "/health" {
            let s = box.stats()
            reply(Data((s.live && s.client == client ? "live" : "waiting").utf8), "text/plain"); return
        }
        let ws = url.path == "/frames"
        let upgrade = ws ? Frames.upgrade(lines, host: host) : nil
        guard (url.path == "/stream" || upgrade != nil), !client.isEmpty, client.utf8.count < 80 else {
            reply(Data(), "text/plain", "404 Not Found"); return
        }
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        let ticket = box.claim(client)
        lock.unlock()
        defer { box.release(ticket) }
        if let upgrade {
            guard sendAll(upgrade, to: fd) else { return }
        } else {
            guard sendAll(Data("HTTP/1.1 200 OK\r\n\(common)Content-Type: multipart/x-mixed-replace; boundary=miniFrame\r\n\r\n".utf8), to: fd) else { return }
        }
        var prior: UInt64 = 0
        var outstanding = 0, limit = 2
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while true {
            guard let frame = box.next(prior, owner: ticket) else {
                if prior == 0 && box.active(ticket) && ProcessInfo.processInfo.systemUptime < deadline { continue }
                return
            }
            if ws {
                while outstanding >= limit {
                    guard let credits = Frames.credit(fd, send: { self.sendAll($0, to: fd) }) else { return }
                    limit = credits
                    outstanding -= 1
                }
                // Re-check the mailbox after waiting for credit. Never send a stale queue.
                let latest = box.latest(ticket) ?? frame
                let t = ProcessInfo.processInfo.systemUptime
                if latest.sequence == prior {
                    guard sendAll(Data([0x82, 0]), to: fd) else { return }
                    box.keepAlive(ticket)
                } else {
                    guard sendAll(Frames.header(latest), to: fd), sendAll(latest.bytes, to: fd) else { return }
                    prior = latest.sequence
                    box.delivered(ticket, size: latest.bytes.count, seconds: ProcessInfo.processInfo.systemUptime - t)
                }
                outstanding += 1
                continue
            }
            prior = frame.sequence
            let header = "--miniFrame\r\nContent-Type: image/jpeg\r\nContent-Length: \(frame.bytes.count)\r\n\r\n"
            guard sendAll(Data(header.utf8), to: fd), sendAll(frame.bytes, to: fd),
                  sendAll(Data("\r\n".utf8), to: fd) else { return }
            box.delivered(ticket, size: frame.bytes.count)
        }
    }
    func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        for fd in clients { Darwin.shutdown(fd, SHUT_RDWR) }
        box.release()
        lock.unlock()
        source?.cancel(); source = nil
    }
    deinit { stop() }
}
