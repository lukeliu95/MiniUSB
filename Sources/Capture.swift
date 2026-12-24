import Foundation
import ScreenCaptureKit
import CoreImage
import ImageIO

final class JPEGWriter {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
    private var motionQuality: Double?
    // Bound the cost of dense scrolling text. Never recompress a late frame.
    func moving(_ image: CIImage, profile p: Profile) -> Data? {
        let q = motionQuality ?? p.quality
        guard let bytes = encode(image, quality: q) else { return nil }
        let budget = Double([190000, 320000, 640000][p.rawValue])
        let floor = [0.49, 0.66, 0.83][p.rawValue]
        let ratio = Double(bytes.count) / budget
        if ratio > 1.08 { motionQuality = max(floor, q - min(0.055, (ratio - 1) * 0.09)) }
        else if ratio < 0.9 { motionQuality = min(p.quality, q + 0.025) }
        return bytes
    }
    func encode(_ image: CIImage, quality: Double) -> Data? {
        context.jpegRepresentation(of: image, colorSpace: space, options: [qualityKey: quality])
    }
}

// Give ScreenCaptureKit its surfaces back promptly. Have at most one encode in flight.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let profile: Profile
    private let box: Mailbox
    private var stream: SCStream?
    private let encode = DispatchQueue(label: "MiniUSB.jpeg", qos: .userInitiated)
    private let samples = DispatchQueue(label: "MiniUSB.frames", qos: .userInteractive)
    private let gate = DispatchSemaphore(value: 1)
    private let writer = JPEGWriter()
    private let state = NSLock()
    private var active = true
    private var last: CVPixelBuffer?
    private var revision: UInt64 = 0
    private var refinement: DispatchWorkItem?
    private var still: CVPixelBuffer?
    private let failed: () -> Void

    init(profile: Profile, box: Mailbox, failed: @escaping () -> Void) {
        self.profile = profile; self.box = box; self.failed = failed
    }

    @MainActor
    func start(screen: ScreenOwner, id: CGDirectDisplayID) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard screen.owns(id), let display = content.displays.first(where: { $0.displayID == id }) else {
            throw MiniError.message("等待独立副屏就绪。")
        }
        let config = SCStreamConfiguration()
        config.width = profile.width
        config.height = profile.height
        config.scalesToFit = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(profile.fps))
        config.showsCursor = true
        config.queueDepth = 3
        config.capturesAudio = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let source = SCStream(filter: filter, configuration: config, delegate: self)
        try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: samples)
        stream = source
        try await source.startCapture()
        if Task.isCancelled {
            try? await source.stopCapture()
            throw CancellationError()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { failed() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        submit(buffer)
    }

    func submit(_ buffer: CVPixelBuffer) {
        // Replace a pending sample rather than accumulating latency. Keep the final
        // sample of a short burst so that stopped scrolling always settles correctly.
        state.lock()
        guard active else { state.unlock(); return }
        box.captured()
        last = buffer
        revision &+= 1
        still = nil
        refinement?.cancel(); refinement = nil
        let schedule = gate.wait(timeout: .now()) == .success
        state.unlock()
        if schedule { encode.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        while true {
            state.lock()
            guard active, let buffer = last else {
                gate.signal(); state.unlock(); return
            }
            let version = revision
            last = nil
            state.unlock()
            let start = ProcessInfo.processInfo.systemUptime
            let data = autoreleasepool { () -> Data? in
                let image = CIImage(cvPixelBuffer: buffer)
                let compact = profile == .motion && box.compact
                return writer.moving(compact ? image.transformed(by: CGAffineTransform(scaleX: 0.8,y: 0.8)) : image, profile: profile)
            }
            box.encodedIn(ProcessInfo.processInfo.systemUptime - start)
            guard let data else { failed(); return }
            state.lock()
            if active {
                box.update(data)
                if revision == version {
                    // Only hold one buffer. A moving frame cancels this delayed pass.
                    still = buffer
                    let item = DispatchWorkItem { [weak self] in self?.sharpen(version) }
                    refinement = item
                    encode.asyncAfter(deadline: .now() + 0.28, execute: item)
                }
            }
            state.unlock()
        }
    }

    private func sharpen(_ version: UInt64) {
        state.lock()
        guard active, version == revision, let buffer = still else { state.unlock(); return }
        still = nil; refinement = nil
        state.unlock()
        let image = CIImage(cvPixelBuffer: buffer)
        guard let data = writer.encode(image, quality: 0.97) else { return }
        state.lock()
        if active, version == revision { box.update(data) }
        state.unlock()
    }
    @MainActor
    func stop() {
        state.lock(); active = false; last = nil; still = nil; refinement?.cancel(); refinement = nil; state.unlock()
        if let source = stream {
            stream = nil
            source.stopCapture(completionHandler: { _ in })
        }
    }
}
