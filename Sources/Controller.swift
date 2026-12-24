import AppKit
import Combine

enum Phase: Equatable {
    case idle, protected, cable, permission, preparing, waiting, live, retry, problem
    var title: String {
        switch self {
        case .idle: return "副屏已停止"
        case .protected: return "已有副屏在使用"
        case .cable: return "等待连接 iPad"
        case .permission: return "允许录制副屏"
        case .preparing: return "正在连接副屏"
        case .waiting: return "等待 Safari 接入"
        case .live: return "副屏已连接"
        case .retry: return "正在重新连接"
        case .problem: return "启动未完成"
        }
    }
}

@MainActor final class Controller: ObservableObject {
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var detail = "启动后，把窗口拖到副屏即可。"
    @Published private(set) var url = ""
    @Published private(set) var fps = 0
    @Published private(set) var receiverFPS: Int?
    @Published private(set) var profile = Profile(rawValue: UserDefaults.standard.integer(forKey: "profile")) ?? .motion
    @Published private(set) var enabled = false
    static let port: UInt16 = 8097
    private var screen: ScreenOwner?
    private var server: MJPEGServer?
    private var box = Mailbox()
    private var capture: Capture?
    private var job: Task<Void, Never>?
    private var activity: NSObjectProtocol?
    private var revision = 0
    private var timer: Timer?
    private var page: Data?
    private var hadPeer = false
    private var retryAt: TimeInterval = 0
    private var startedAt: TimeInterval = 0
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func set(_ state: Phase, _ hint: String) {
        if phase != state { phase = state }
        if detail != hint { detail = hint }
    }
    func open() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        start()
    }
    func start() {
        guard !enabled else { return }
        guard !existingScreen() else {
            set(.protected, "当前连接保持不变。结束原副屏后，再点「启动副屏」。")
            return
        }
        guard let file = Bundle.main.url(forResource: "index", withExtension: "html"),
              let html = try? Data(contentsOf: file) else {
            set(.problem, "缺少接收页面，请重新安装 MiniUSB。"); return
        }
        page = html; enabled = true; retryAt = 0
        tick()
    }
    func choose(_ option: Profile) {
        guard profile != option else { return }
        profile = option
        UserDefaults.standard.set(option.rawValue, forKey: "profile")
        if capture != nil { endCapture(); tick() }
    }
    func allow() {
        guard phase == .permission && enabled && !existingScreen() else { return }
        if !CGRequestScreenCaptureAccess() {
            if let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(link)
            }
        }
        tick()
    }
    private func endCapture() {
        revision += 1
        job?.cancel(); job = nil
        capture?.stop(); capture = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        box.clear()
        fps = 0; receiverFPS = nil
    }
    private func unbind() {
        endCapture()
        server?.stop(); server = nil
        box = Mailbox()
        url = ""
    }
    func stop() {
        enabled = false
        unbind()
        screen?.stop(); screen = nil
        hadPeer = false
        set(.idle, "启动后，把窗口拖到副屏即可。")
    }
    func close() { timer?.invalidate(); timer = nil; stop() }

    private func tick() {
        if phase == .protected && !existingScreen() {
            set(.idle, "原副屏已结束。准备好后即可启动。")
        }
        guard enabled else { return }
        if screen == nil && existingScreen() {
            stop(); set(.protected, "当前连接保持不变。结束原副屏后，再点「启动副屏」。"); return
        }
        let links = USBLink.devices()
        guard links.count == 1, let link = links.first else {
            if server != nil { unbind() }
            set(.cable, links.count > 1 ? "请只连接一台 iPad，避免传到另一台设备。" :
                (screen == nil ? "用数据线连接 iPad，解锁后信任这台 Mac。" : "窗口已保留。重新接上数据线后会自动重试。"))
            return
        }
        if let active = server, active.link != link { unbind() }
        guard clock >= retryAt else { return }
        guard CGPreflightScreenCaptureAccess() else {
            if server != nil || screen != nil { unbind(); screen?.stop(); screen = nil }
            set(.permission, "在「录屏与系统录音」里打开 MiniUSB。系统提示时，退出并重新打开。")
            return
        }
        if server == nil, let page {
            let next = MJPEGServer(link, port: Self.port, mailbox: box, page: page)
            do { try next.start() }
            catch {
                set(.retry, error.localizedDescription)
                retryAt = clock + 3; return
            }
            server = next
            url = "http://\(link.address):\(Self.port)/"
        }
        let s = box.stats()
        if fps != s.fps { fps = s.fps }
        let rendered = box.latestDrawRate
        if receiverFPS != rendered { receiverFPS = rendered }
        guard s.client != nil else {
            if capture != nil { endCapture() }
            set(hadPeer ? .retry : .waiting, hadPeer
                ? "请保持接收页打开。若地址已变，请用 Safari 打开下方新地址。"
                : "用 iPad 的 Safari 打开下方地址，建议存为书签。")
            return
        }
        if screen == nil {
            let owner = ScreenOwner()
            screen = owner
            owner.onReady = { [weak self] _ in self?.tick() }
            owner.onExit = { [weak self] message in
                guard let self, self.enabled else { return }
                self.unbind(); self.screen?.stop(); self.screen = nil
                self.set(.retry, message + " 稍后自动重试。")
                self.retryAt = self.clock + 4
            }
            do { try owner.start() }
            catch { stop(); set(.problem, "无法创建副屏。请确认随附的 vfb 可以运行。"); return }
        }
        guard let owner = screen, let id = owner.id, owner.owns(id) else {
            if capture != nil { endCapture() }
            set(.preparing, "正在确认独立副屏。请保持主屏不变，并关闭镜像显示。")
            return
        }
        if capture == nil {
            startCapture(owner, id: id)
        } else if s.live {
            hadPeer = true
            set(.live, "从 Mac 的屏幕边缘拖入窗口。静止时会自动减少发送。")
        } else if clock - startedAt > 9 {
            fault(revision)
        } else {
            set(.preparing, "正在准备第一帧，请保持 Safari 打开。")
        }
    }
    private func fault(_ token: Int) {
        guard revision == token, enabled else { return }
        endCapture()
        set(.retry, "正在恢复画面，请保持 iPad 接收页打开。")
        retryAt = clock + 1.5
    }
    private func startCapture(_ owner: ScreenOwner, id: CGDirectDisplayID) {
        revision += 1
        let token = revision
        let next = Capture(profile: profile, box: box) { [weak self] in
            DispatchQueue.main.async { self?.fault(token) }
        }
        capture = next
        // Continue sending at interactive speed even with just the status item visible.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                        reason: "正在通过 USB 向 iPad 发送副屏画面")
        startedAt = clock
        set(.preparing, "正在准备画面，请保持 Safari 打开。")
        job = Task { [weak self] in
            do { try await next.start(screen: owner, id: id) }
            catch { self?.fault(token) }
        }
    }

    #if PREVIEW
    func previewLive() {
        profile = .motion
        set(.live, "从 Mac 的屏幕边缘拖入窗口。静止时会自动减少发送。")
        url = "http://169.254.100.100:8097/"
        fps = 48; receiverFPS = 45; enabled = true
    }
    #endif
}
