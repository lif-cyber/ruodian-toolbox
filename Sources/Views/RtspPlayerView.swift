import SwiftUI
import AVFoundation
import UIKit

// MARK: - AVSampleBufferDisplayLayer 容器

final class RtspVideoSurfaceView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct RtspVideoSurface: UIViewRepresentable {
    let controller: RtspPlayerController

    func makeUIView(context: Context) -> RtspVideoSurfaceView {
        let v = RtspVideoSurfaceView()
        controller.attach(layer: v.displayLayer)
        return v
    }

    func updateUIView(_ uiView: RtspVideoSurfaceView, context: Context) {
        controller.attach(layer: uiView.displayLayer)
    }
}

// MARK: - 实时画面入口参数

struct LivePlayerPrefill: Identifiable {
    let id = UUID()
    let url: String
    let username: String
    let password: String
    var title: String? = nil
    var vendor: String? = nil
    var model: String? = nil
    var source: String = ""
    var ip: String? = nil
    var mac: String? = nil
}

// MARK: - 实时画面页面

struct RtspPlayerView: View {
    @StateObject private var controller = RtspPlayerController()
    @State private var urlText: String
    @State private var username: String
    @State private var password: String
    @State private var showPassword = false
    @State private var didAutoStart = false
    @State private var snapshotPrefill: SnapshotPrefill? = nil
    private let prefillName: String?
    private let prefillVendor: String?
    private let prefillModel: String?
    private let prefillSource: String
    private let prefillIP: String?
    private let prefillMAC: String?
    private let autoStart: Bool

    init(initialURL: String, username: String = "", password: String = "", prefillName: String? = nil,
         vendor: String? = nil, model: String? = nil, source: String = "", autoStart: Bool = true,
         deviceIP: String? = nil, deviceMAC: String? = nil) {
        _urlText = State(initialValue: initialURL)
        _username = State(initialValue: username)
        _password = State(initialValue: password)
        self.prefillName = prefillName
        self.prefillVendor = vendor
        self.prefillModel = model
        self.prefillSource = source
        self.prefillIP = deviceIP
        self.prefillMAC = deviceMAC
        self.autoStart = autoStart
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                videoCard
                if case .failed(let msg) = controller.state { failureCard(msg) }
                if controller.state == .playing { playingCard }
                inputCard
                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("实时画面")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            guard autoStart, !didAutoStart, !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            didAutoStart = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if controller.state == .idle { startPlayback() }
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            controller.stop()
        }
        .onChange(of: controller.state) { newState in
            UIApplication.shared.isIdleTimerDisabled = (newState == .playing)
            if newState == .playing, !controller.resolvedURL.isEmpty, controller.resolvedURL != urlText {
                urlText = controller.resolvedURL
            }
        }
        .onChange(of: controller.matchedCredential) { cred in
            guard !cred.isEmpty else { return }
            if username != controller.matchedUsername { username = controller.matchedUsername }
            if password != controller.matchedPassword { password = controller.matchedPassword }
        }
        .sheet(item: $snapshotPrefill) { p in
            NavigationStack {
                SnapshotView(prefill: p, autoStart: p.autoStart)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { snapshotPrefill = nil }
                        }
                    }
            }
        }
    }

    // MARK: 视频区域

    private var isActive: Bool {
        switch controller.state {
        case .connecting, .waiting, .playing: return true
        default: return false
        }
    }

    private var isPlaying: Bool { controller.state == .playing }

    private var actionTitle: String {
        switch controller.state {
        case .connecting, .waiting: return "取消连接"
        case .playing: return "停止观看"
        case .failed: return "重新连接"
        default: return "连接画面"
        }
    }

    private var actionIcon: String {
        switch controller.state {
        case .connecting, .waiting, .playing: return "stop.fill"
        case .failed: return "arrow.clockwise"
        default: return "play.fill"
        }
    }

    private var videoCard: some View {
        ZStack {
            RtspVideoSurface(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            videoOverlay
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topLeading) {
            if isPlaying {
                HStack(spacing: 5) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("LIVE").font(.system(.caption2, design: .monospaced).weight(.bold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(10)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if isPlaying && !statsLine.isEmpty {
                Text(statsLine)
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(10)
            }
        }
    }

    private var statsLine: String {
        [controller.codecText, controller.resolutionText, controller.fpsText].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private var videoOverlay: some View {
        switch controller.state {
        case .idle:
            placeholder(icon: "video.fill", title: "实时画面", subtitle: "输入 RTSP 地址后点「连接画面」")
        case .connecting(let text):
            VStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        case .waiting:
            VStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("已连接，正在等待画面…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                Text("摄像头要先送来一个完整关键帧才能出图，通常 1～3 秒")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        case .failed:
            placeholder(icon: "exclamationmark.triangle.fill", title: "没有出画面", subtitle: "具体原因和排查方法见下方")
        case .stopped:
            placeholder(icon: "stop.circle", title: "已停止", subtitle: "点下方按钮重新连接")
        case .playing:
            EmptyView()
        }
    }

    private func placeholder(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text(subtitle).font(.caption2).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center).padding(.horizontal, 24)
        }
    }

    private var playingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("正在播放实时画面").font(.headline).foregroundStyle(.green)
                Spacer()
                Text("已显示 \(controller.frameCountText) 帧")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !controller.authModeText.isEmpty { KVRow(k: "认证方式", v: controller.authModeText) }
            if !controller.matchedCredential.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill").foregroundStyle(AppTheme.orange)
                        Text(controller.matchedCredentialIsBuiltin
                             ? "已自动匹配出厂默认账号：\(controller.matchedCredential)"
                             : "已自动匹配密码库账号：\(controller.matchedCredential)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppTheme.orange)
                    }
                    Text(controller.matchedCredentialIsBuiltin
                         ? "这台摄像头仍在使用公开的默认密码，建议尽快在摄像头后台修改密码。"
                         : "该账号密码来自本机密码库，已自动填入并优先尝试；下次扫描这台摄像头会直接使用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !controller.savedNotice.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.green)
                    Text(controller.savedNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !controller.codecText.isEmpty { KVRow(k: "视频编码", v: controller.codecText) }
            if !controller.resolutionText.isEmpty { KVRow(k: "分辨率", v: controller.resolutionText) }
            if !controller.fpsText.isEmpty { KVRow(k: "帧率", v: controller.fpsText) }
            if !controller.resolvedURL.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实际取流地址").font(.caption).foregroundStyle(.secondary)
                    Text(controller.resolvedURL)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(3)
                }
                .padding(.top, 2)
            }
        }
        .card()
    }

    private func failureCard(_ msg: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(AppTheme.red)
                Text("没有出画面").font(.headline).foregroundStyle(AppTheme.red)
            }
            ErrorNote(text: msg)
            if msg.contains("Connection refused") || msg.contains("554") {
                Text("554 端口拒绝连接说明摄像头没有开启 RTSP（或端口不对）。可以先抓一张 HTTP 快照（单帧）确认画面，或在摄像头网页后台 / 萤石云 App 里打开本地服务后再试实时画面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if RtspTemplates.brandKey(vendor: prefillVendor, source: prefillSource, model: prefillModel) == "ezviz" {
                Text("萤石 / CS- 型号默认关闭 RTSP：在「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开 RTSP；如果固件没有这个开关，只能用萤石云 App 看实时画面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                openSnapshotFallback()
            } label: {
                Label("改用 HTTP 快照（单帧兜底）", systemImage: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Text("连不上时 App 会自动挨个尝试常见品牌地址；需要登录或密码不对时，会按品牌优先尝试密码库里成功率高的已验证密码，再试公开的出厂默认账号（最多 3 个）。也可以点下面「全部品牌模板」手动选，或把摄像头型号和报错文字发给我。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private func openSnapshotFallback() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = RtspClient.normalizeURL(raw)?.host ?? ""
        let key = RtspTemplates.brandKey(vendor: prefillVendor, source: prefillSource, model: prefillModel)
        let brand: String? = {
            switch key {
            case "ezviz": return "萤石模板"
            case "hik": return "海康模板"
            case "dahua": return "大华模板"
            case "imou": return "乐橙模板"
            case "tplink": return "水星 / TP-LINK 模板"
            default: return nil
            }
        }()
        let note = [prefillModel, brand].compactMap { $0 }.joined(separator: " · ")
        snapshotPrefill = SnapshotPrefill(
            ip: host,
            port: 80,
            username: username.isEmpty ? "admin" : username,
            password: password,
            vendor: prefillVendor,
            model: prefillModel,
            source: prefillSource,
            mac: prefillMAC,
            autoStart: !host.isEmpty,
            originNote: note.isEmpty ? nil : note
        )
    }

    // MARK: 输入区域

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let n = prefillName {
                Text("已按摄像头识别的品牌填好地址（\(n)），输入账号密码后点「连接画面」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            InputField(title: "RTSP 地址", placeholder: "rtsp://192.168.1.64:554/Streaming/Channels/101", text: $urlText, keyboard: .URL)
            HStack(spacing: 10) {
                InputField(title: "用户名（可留空）", placeholder: "admin", text: $username)
                VStack(alignment: .leading, spacing: 6) {
                    Text("密码（可留空）")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField("密码", text: $password)
                            } else {
                                SecureField("密码", text: $password)
                            }
                        }
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            RtspPresetPicker(urlText: $urlText, username: username, password: password,
                             vendor: prefillVendor, model: prefillModel, source: prefillSource,
                             note: "码流模板（点一下切换路径，IP 和端口沿用上面的地址；模板不对会自动换其他品牌试）")
            ActionButton(title: actionTitle, icon: actionIcon) {
                if isActive {
                    controller.stop()
                } else {
                    startPlayback()
                }
            }
            Text("账号密码一般就是摄像头激活时设置的（默认用户常为 admin）。留空或密码不对时，会按识别到的品牌优先尝试密码库里成功率高的密码，再试公开的出厂默认账号（最多 3 个，每个只试一次）。成功出画面后会记住这台摄像头的账号密码，下次扫描到它可直接看。画面只在本机实时显示，不录音、不录像、不上传。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("为什么这里能看画面？")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("电脑浏览器能看摄像头画面，靠的是厂商网页插件（ActiveX / OCX）或私有协议，iPhone 浏览器不支持这些插件，所以网页后台只显示登录界面、看不到画面。这里改用通用 RTSP 协议直接把摄像头的 H.264 / H.265 视频流拉过来，在 App 内硬件解码显示，和电脑上看实时预览是一个效果。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("出画面小贴士").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            Text("• 常见品牌（海康、大华、水星/TP-LINK、宇视、萤石、乐橙、雄迈/乔安、天视通、天地伟业、有看头等）都内置了模板；当前模板不对时 App 会自动挨个尝试常见地址，出画面后会在上方显示实际取流地址。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 萤石摄像头：先在「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开 RTSP；密码是机身标签上的验证码，不是萤石云登录密码。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 乐橙摄像头：密码是 App 里「高级设置 → RTSP 密码」设置的密码；水星/TP-LINK 一般用设备激活时的登录密码（用户名 admin）。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 一直转圈或提示等待画面：先点上面「子码流」模板，分辨率低、带宽小，出画面最快。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 不知道账号密码：直接留空点「连接画面」，App 会按品牌优先尝试密码库里成功率高的已验证密码，再试公开的出厂默认账号（如海康 admin / 12345、大华 admin / admin、水星·TP-LINK admin / admin，最多 3 个）；匹配成功会自动填回账号密码。成功出画面后会记住账号密码，下次扫描到同一台摄像头可直接看。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 提示 401 / 用户名或密码不对：通常是摄像头激活时改过密码；用网页后台能登录的账号密码，或看机身标签。萤石密码是机身验证码，乐橙密码在 Imou Life 的 RTSP 设置里。连续失败请先确认密码，不要反复重试以免设备锁定。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 提示没有接受 TCP 取流：设备只支持 UDP 取流，当前版本暂时播不了。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• H.265 设备提示解码失败或一直不出图：到摄像头网页后台把视频编码改成 H.264（或「H.264+」），或直接用子码流。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 一直提示缺少 SPS / PPS：部分设备开启了「视频加密 / 码流加密」，需要在网页后台先关闭，第三方 RTSP 工具才能解码。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 多通道 NVR：把路径里的通道号改掉，例如海康 101 → 201、301；大华 channel=1 → channel=2。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: 操作

    private func startPlayback() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = RtspTemplates.patchCredentialsInURL(raw, username: u, password: password)
        if url != urlText { urlText = url }
        controller.start(urlString: url, username: u, password: password,
                         vendor: prefillVendor, model: prefillModel, source: prefillSource,
                         ip: prefillIP, mac: prefillMAC)
    }
}