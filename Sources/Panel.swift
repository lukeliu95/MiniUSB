import SwiftUI

struct ConnectionMark: View {
    var connected: Bool
    var body: some View {
        Canvas { c, _ in
            let ink = Color(white: 0.13)
            let stroke = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            func line(_ a: CGPoint, _ b: CGPoint, _ color: Color) {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                c.stroke(p, with: .color(color), style: stroke)
            }
            c.stroke(Path(roundedRect: CGRect(x: 1.5, y: 1.5, width: 53, height: 34), cornerRadius: 4), with: .color(ink), style: stroke)
            line(.init(x: 28, y: 36), .init(x: 28, y: 42), ink)
            line(.init(x: 19, y: 42), .init(x: 37, y: 42), ink)
            let cable = connected ? Color(red: 0.80, green: 0.18, blue: 0.13) : Color(white: 0.58)
            line(.init(x: 55, y: 24), .init(x: connected ? 74 : 61, y: 24), cable)
            if !connected { line(.init(x: 68, y: 24), .init(x: 74, y: 24), cable) }
            c.stroke(Path(roundedRect: CGRect(x: 74.5, y: 7.5, width: 27, height: 35), cornerRadius: 4), with: .color(ink), style: stroke)
            line(.init(x: 86, y: 38), .init(x: 90, y: 38), ink)
        }.frame(width: 103, height: 44).accessibilityHidden(true)
    }
}

struct Panel: View {
    @ObservedObject var model: Controller
    @State private var copied = false
    private let muted = Color(white: 0.34)
    private let ink = Color(white: 0.10)
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                ConnectionMark(connected: model.phase == .live || model.phase == .protected)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("MiniUSB").font(.system(size: 17, weight: .semibold, design: .rounded))
                    Text("iPad 有线副屏").font(.system(size: 12)).foregroundStyle(muted)
                }
            }.padding(.bottom, 21)
            HStack(alignment: .firstTextBaseline) {
                Text(model.phase.title).font(.system(size: 23, weight: .semibold))
                Spacer()
                if model.phase == .live {
                    VStack(alignment: .trailing, spacing: 2) {
                        if let rate = model.receiverFPS {
                            Text("iPad 绘制 \(rate) 帧/秒")
                        }
                        Text("Mac 发送 \(model.fps) 帧/秒").foregroundStyle(muted)
                    }.font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
            }
            Text(model.detail).font(.system(size: 14)).foregroundStyle(muted).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 42, alignment: .topLeading).padding(.top, 7)
            if !model.url.isEmpty {
                HStack(spacing: 4) {
                    Text(model.url).font(.system(size: 13, weight: .medium, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.9).textSelection(.enabled)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.url, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 28, height: 28)
                    }.help(copied ? "已复制" : "复制接收地址").accessibilityLabel("复制接收地址").buttonStyle(.plain)
                }.padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
                    .background(Color(white: 0.952), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 10)
            }
            Divider().padding(.vertical, 18)
            HStack(alignment: .firstTextBaseline) {
                Text("画质").font(.system(size: 14, weight: .medium))
                Spacer()
                Text("\(model.profile.dimensions)  ·  上限 \(model.profile.fps) 帧/秒")
                    .font(.system(size: 12)).foregroundStyle(muted).monospacedDigit()
            }.padding(.bottom, 8)
            Picker("画质", selection: Binding(get: { model.profile }, set: model.choose)) {
                ForEach(Profile.allCases, id: \.rawValue) { p in
                    Text(p.title).tag(p)
                }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.large)
            .tint(ink).frame(maxWidth: .infinity, minHeight: 35)
            Text(["适合滚动和拖动，停下后自动细化文字。", "兼顾滚动速度和文档清晰度。", "保留双倍像素，适合看小字和代码。"][model.profile.rawValue])
                .font(.system(size: 12)).foregroundStyle(muted).padding(.top, 8)
            Spacer(minLength: 14)
            HStack(spacing: 12) {
                Button("退出工具") { NSApp.terminate(nil) }
                    .keyboardShortcut("q").buttonStyle(.plain).foregroundStyle(muted)
                    .help("同时停止本工具创建的副屏")
                Spacer()
                if model.phase == .permission {
                    Button("取消", action: model.stop).buttonStyle(.plain)
                    action("打开录屏权限", model.allow)
                } else if model.phase == .protected {
                    action("收起到菜单栏") { NSApp.keyWindow?.close() }
                } else if model.enabled {
                    action("停止副屏", model.stop)
                } else {
                    action("启动副屏", model.start)
                }
            }
        }
        .padding(.horizontal, 25).padding(.top, 37).padding(.bottom, 23)
        .frame(width: 390, height: model.url.isEmpty ? 388 : 438)
        .foregroundStyle(ink).background(Color(white: 0.995))
        .preferredColorScheme(.light)
    }
    func action(_ label: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label).font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 18).frame(minHeight: 35)
                .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
