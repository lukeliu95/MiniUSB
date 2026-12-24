import AppKit

// No capture or input events. Draw a temporary workload solely over MiniUSB Retina.
@MainActor final class MotionView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    let benchmark = CommandLine.arguments.contains("--benchmark")
    var stage = 1
    var step = 0
    var elapsed: Double = 0
    var strip = [NSImage]()
    var draws = 0
    func printText(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, mono: Bool = false, color: NSColor) {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
                        : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        (s as NSString).draw(at: NSPoint(x:x,y:y),withAttributes:[.font:font,.foregroundColor:color])
    }
    func fill(_ c: NSColor, _ rect: CGRect) { c.setFill(); NSBezierPath(rect:rect).fill() }
    func prepare() {
        for dark in [true,false] {
            let img = NSImage(size:NSSize(width:1024,height:1536))
            img.lockFocusFlipped(true)
            fill(dark ? NSColor(white:0.115,alpha:1) : .white,CGRect(x:0,y:0,width:1024,height:1536))
            for i in 0..<64 {
                let y = CGFloat(i*24)
                if dark {
                    let s = "\(100+i)    miniusb  ~/workspace   $  build --profile motion     终端滚动测试   |   abcXYZ 0123456789   >   ok"
                    printText(s,x:30,y:y+3,size:13,mono:true,color:i%4==0 ? NSColor(red:0.58,green:0.85,blue:0.73,alpha:1) : .white)
                } else if i%8 == 0 {
                    printText("第 \(i/8+1) 节    用小屏幕阅读文档",x:76,y:y+2,size:19,bold:true,color:.black)
                } else if i%8 != 7 {
                    let texts = ["打开一份长文档，连续向下滚动。留意中文的细笔画、英文和数字是否清晰。","文字按固定速度向上移动。停止后，画面会自动补上细节，便于继续阅读。","屏幕上显示的是本地生成的示例文字。拖动窗口和翻看文档时，更新速度会有变化。","当一行文字移出视野，下一行会从下面进入。眼睛可以跟着任意一行观察移动。"]
                    printText(texts[i%4],x:76,y:y+5,size:15,color:NSColor(white:0.18,alpha:1))
                }
            }
            img.unlockFocus()
            strip.append(img)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        draws += 1
        fill(.white, bounds)
        let area = CGRect(x:0,y:96,width:1024,height:672)
        let banner = stage == 7 ? "测速完成" : ["","窗口移动","终端滚动","文档滚动"][stage]
        printText("MiniUSB    /    流畅模式测速",x:32,y:12,size:19,bold:true,color:.black)
        printText(banner,x:388,y:45,size:21,bold:true,color:.black)
        printText(stage == 7 ? "即将回到桌面" : "还剩 \(max(1,Int(ceil((benchmark ? 60 : 42)-elapsed)))) 秒",x:835,y:46,size:17,color:.darkGray)
        let marker = (181 << 12) | (stage << 9) | (step & 511)
        for k in 0..<20 {
            fill((marker >> (19-k)) & 1 == 0 ? .white : .black, CGRect(x:32+16*k,y:52,width:16,height:16))
        }
        if stage == 1 {
            fill(NSColor(white:0.935,alpha:1),area)
            let x = 50 + 470*(1+sin(elapsed*2.5))*0.5
            let y = 210 + 65*sin(elapsed*3.2)
            fill(.white,CGRect(x:x,y:y,width:450,height:280))
            printText("窗口移动测试",x:x+24,y:y+25,size:22,bold:true,color:.black)
            for n in 0..<5 {
                printText("一二三四五    0123456789    MiniUSB     \(n+1)",x:x+24,y:y+82+CGFloat(n*28),size:15,mono:true,color:.darkGray)
            }
        } else if stage == 2 || stage == 3 {
            let dy = floor((elapsed * (stage == 2 ? 276 : 184)).truncatingRemainder(dividingBy:768))
            strip[stage-2].draw(in:area,from:CGRect(x:0,y:1536-672-dy,width:1024,height:672),operation:.copy,fraction:1,respectFlipped:true,hints:nil)
        }
    }
}

@main enum LiveMotion {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        guard let screen = NSScreen.screens.first(where: { $0.localizedName.hasPrefix("MiniUSB Retina") }),
            let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
            id != CGMainDisplayID(), CGDisplayIsInMirrorSet(id) == 0, screen.frame.size == CGSize(width:1024,height:768) else {
            print("Missing independent MiniUSB Retina display"); exit(2)
        }
        let w = NSPanel(contentRect:screen.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        w.setFrame(screen.frame,display:false)
        w.ignoresMouseEvents = true
        w.hidesOnDeactivate = false
        w.isOpaque = true
        w.hasShadow = false
        w.collectionBehavior = [.stationary,.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        let v = MotionView(frame:CGRect(origin:.zero,size:screen.frame.size))
        w.contentView = v
        v.prepare()
        guard w.frame == screen.frame else { print("Unexpected window frame \(w.frame)"); exit(3) }
        w.orderFrontRegardless()
        let start = ProcessInfo.processInfo.systemUptime
        var last = -1
        let activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep, reason:"MiniUSB 刷新率实测")
        print("MiniUSB display \(id) logical=\(screen.frame.size) scale=\(screen.backingScaleFactor) Hz=\(CGDisplayCopyDisplayMode(id)?.refreshRate ?? 0)")
        fflush(stdout)
        while true {
            autoreleasepool {
                let now = ProcessInfo.processInfo.systemUptime
                let seconds = now - start
                if Int(seconds) != last {
                    guard CGDisplayIsOnline(id) != 0, CGMainDisplayID() != id, CGDisplayIsInMirrorSet(id) == 0, w.screen == screen else { exit(4) }
                    print("\(now),\(Int(seconds)),\(v.stage),\(v.draws)")
                    fflush(stdout)
                    last = Int(seconds)
                }
                v.stage = v.benchmark ? (seconds < 60 ? 2 : 7) : (seconds >= 42 ? 7 : 1+Int(seconds/14))
                v.step += 1; v.elapsed = seconds
                v.needsDisplay = true
                w.displayIfNeeded()
                let budget = max(0.0005, (floor(seconds*60)+1)/60 + start - ProcessInfo.processInfo.systemUptime)
                RunLoop.current.run(until: Date().addingTimeInterval(budget))
            }
            if ProcessInfo.processInfo.systemUptime - start >= (v.benchmark ? 61.5 : 43.5) { break }
        }
        w.orderOut(nil)
        ProcessInfo.processInfo.endActivity(activity)
    }
}
