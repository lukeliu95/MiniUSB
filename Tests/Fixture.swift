import AppKit
import CoreImage
import CoreText

// Only synthetic data in this executable. Never use ScreenCaptureKit or a virtual display.
final class Demo {
    let profile: Profile
    let box = Mailbox()
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private lazy var capture = Capture(profile: profile, box: box) { fatalError("Encoding failed") }
    private var pool: CVPixelBufferPool!
    let base: CIImage
    var frame = 0
    init(_ p: Profile) {
        profile = p
        let options: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: p.width, kCVPixelBufferHeightKey: p.height, kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary]
        precondition(CVPixelBufferPoolCreate(nil, nil, options as CFDictionary, &pool) == kCVReturnSuccess)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: p.width, height: p.height + 90, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: p.width, height: p.height + 90))
        ctx.scaleBy(x: CGFloat(p.width)/1024, y: CGFloat(p.width)/1024)
        for n in 0..<40 {
            let color = n%4 == 0 ? NSColor(red: 0.65, green: 0.84, blue: 0.72, alpha: 1) : .white
            let text = NSAttributedString(string: "\(100+n)   MiniUSB    测试文档 / 第 \(n) 行   0123456789   echo 'example'   文字清晰度   —   12 pt    abcDEF .,:;  {}    USB",
              attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: color])
            ctx.textPosition = CGPoint(x: 22, y: n*22+8)
            CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        }
        base = CIImage(cgImage: ctx.makeImage()!)
    }
    func emit() {
        frame += 1
        let rect = CGRect(x: 0, y: 0, width: profile.width, height: profile.height)
        var image = base.transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(-(frame % 65)))).cropped(to: rect)
        if CommandLine.arguments.contains("--marker") {
            let code = (181 << 12) | (1 << 9) | (frame & 511)
            for b in 0..<20 {
                let shade: CGFloat = code & (1 << (19-b)) == 0 ? 0 : 1
                let square = CIImage(color: CIColor(red: shade, green: shade, blue: shade))
                    .cropped(to: CGRect(x: 40+20*b, y: 875, width: 20, height: 20))
                image = square.composited(over: image)
            }
        }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { fatalError() }
        ci.render(image, to: buffer, bounds: rect, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        capture.submit(buffer)
    }
}

@main enum Fixture {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let p = Profile(rawValue: Int(CommandLine.arguments[1])!)!
        let port = UInt16(CommandLine.arguments[2])!
        precondition(port > 10000)
        let d = Demo(p)
        let page = try Data(contentsOf: URL(fileURLWithPath: "Resources/index.html"))
        let box = d.box
        let first = box.claim("t1")
        box.update(Data([0])); box.update(Data([1])); box.update(Data([2]))
        precondition(box.next(0, owner: first)?.bytes == Data([2]))
        let second = box.claim("t2")
        box.release(first)
        precondition(!box.active(first) && box.active(second) && box.next(0, owner: first) == nil)
        box.release(second); box.clear()
        let server = MJPEGServer(.loopback, port: port, mailbox: box, page: page)
        try server.start()
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "demo", qos: .userInitiated))
        t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / p.fps), leeway: .milliseconds(1))
        t.setEventHandler { if box.watching { autoreleasepool { d.emit() } } }
        t.resume()
        print("READY \(port)"); fflush(stdout)
        while let action = readLine() {
            if action == "cut" { box.release() }
            if action == "pause" { t.suspend() }
            if action == "resume" { t.resume() }
            if action == "quit" { break }
        }
        t.cancel()
        server.stop()
    }
}
