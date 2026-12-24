import Foundation
import Darwin
import CryptoKit

// A small RFC 6455 binary sender for the local receiver. The only upstream
// application message is one digit, acknowledging a frame with the new credit limit.
enum Frames {
    static func upgrade(_ lines: [String], host: String) -> Data? {
        func field(_ name: String) -> String? {
            let match = lines.filter { $0.lowercased().hasPrefix(name + ":") }
            guard match.count == 1 else { return nil }
            return String(match[0].dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        guard field("origin") == "http://" + host,
              field("upgrade")?.lowercased() == "websocket",
              field("sec-websocket-version") == "13",
              let key = field("sec-websocket-key"), Data(base64Encoded: key)?.count == 16 else { return nil }
        let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let accept = Data(Insecure.SHA1.hash(data: Data((key + guid).utf8))).base64EncodedString()
        return Data("HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8)
    }

    static func header(_ frame: VideoSample) -> Data {
        var bytes = Data([0x82])
        let count = frame.bytes.count + 4
        if count < 126 {
            bytes.append(UInt8(count))
        } else if count <= 65535 {
            bytes.append(126)
            withUnsafeBytes(of: UInt16(count).bigEndian) { bytes.append(contentsOf: $0) }
        } else {
            bytes.append(127)
            withUnsafeBytes(of: UInt64(count).bigEndian) { bytes.append(contentsOf: $0) }
        }
        withUnsafeBytes(of: UInt32(truncatingIfNeeded: frame.sequence).bigEndian) { bytes.append(contentsOf: $0) }
        return bytes
    }

    static func credit(_ fd: Int32, send: (Data) -> Bool) -> Int? {
        func read(_ size: Int) -> [UInt8]? {
            var buffer = [UInt8](repeating: 0, count: size)
            return Darwin.recv(fd, &buffer, size, MSG_WAITALL) == size ? buffer : nil
        }
        for _ in 0..<5 {
            guard let h = read(2), h[1] >= 128, h[1] < 254 else { return nil }
            let n = Int(h[1] & 127)
            guard let body = read(4 + n) else { return nil }
            if h[0] == 0x89 {
                let pong = Data([0x8a, UInt8(n)] + (0..<n).map { body[4+$0] ^ body[$0%4] })
                if !send(pong) { return nil }
                continue
            }
            if h[0] == 0x88 { _ = send(Data([0x88, 0])); return nil }
            guard h[0] == 0x81, n == 1 else { return nil }
            let limit = Int(body[4] ^ body[0]) - 48
            return (1...3).contains(limit) ? limit : nil
        }
        return nil
    }
}
