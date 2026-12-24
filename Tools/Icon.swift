import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = CGFloat(n) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: s, y: s)
        func plate(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x:x, y:y, width:w, height:h), xRadius:r, yRadius:r).fill()
        }
        let paper = NSColor(white: 0.975, alpha: 1)
        let ink = NSColor(white: 0.10, alpha: 1)
        plate(91,91,842,842,195,ink)
        plate(184,385,392,307,46,paper)
        plate(229,430,302,217,12,ink)
        plate(356,322,48,79,8,paper)
        plate(272,301,216,40,18,paper)
        plate(576,469,70,40,0,NSColor(red:1,green:0.25,blue:0.17,alpha:1))
        plate(646,301,201,303,39,paper)
        plate(684,363,125,201,8,ink)
        plate(722,326,49,15,7,ink)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let out = dir.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        try rep.representation(using: .png, properties: [:])!.write(to: out)
    }
}
