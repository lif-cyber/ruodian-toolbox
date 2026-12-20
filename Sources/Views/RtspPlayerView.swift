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
}

// MARK: - 实时画面页面

struct RtspPlayerView: View {
    @StateObject private var controller = RtspPlayerController()
    @State private var urlText: String
    @State private var username: String
    @State private var password: String
    @State private var showPassword = false
    @State private var didAutoStart = false
    private let prefillName: String?
    private let autoStart: Bool

    init(initialURL: String, username: String = "", password: String = "", prefillName: String? = nil, autoStart: Bool = true) {
        _urlText = State(initialValue: initialURL)
        _username = State(initialValue: username)
        _password = State(initialValue: password)
        self.prefillName = prefillName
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
            if !controller.codecText.isEmpty { KVRow(k: "视频编码", v: controller.codecText) }
            if !controller.resolutionText.isEmpty { KVRow(k: "分辨率", v: controller.resolutionText) }
            if !controller.fpsText.isEmpty { KVRow(k: "帧率", v: controller.fpsText) }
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
            Text("先看下面的「出画面小贴士」逐条试一下，再点「重新连接」。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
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
            Text("码流模板（点一下切换路径，IP 和端口沿用上面的地址）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RtspTemplates.presets) { p in
                        Chip(text: p.title, selected: currentPath == p.path) {
                            applyPreset(p.path)
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            ActionButton(title: actionTitle, icon: actionIcon) {
                if isActive {
                    controller.stop()
                } else {
                    startPlayback()
                }
            }
            Text("账号密码一般就是摄像头激活时设置的（默认用户常为 admin）。留空 = 不带认证尝试。画面只在本机实时显示，不录音、不录像、不上传。")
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
            Text("• 一直转圈或提示等待画面：先点上面「海康 · 子码流」或「大华 · 子码流」，子码流分辨率低、带宽小，出画面最快。")
                .font(.caption).foregroundStyle(.secondary)
            Text("• 提示 401 / 用户名或密码不对：用摄像头网页后台能登录的账号密码；海康、大华通常是激活设备时设置的密码。")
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

    private var currentPath: String? {
        guard let p = RtspClient.normalizeURL(urlText) else { return nil }
        let uri = p.uri
        if let range = uri.range(of: "rtsp://") {
            let after = uri[range.upperBound...]
            if let slash = after.firstIndex(of: "/") {
                return String(after[slash...])
            }
        }
        return nil
    }

    private func applyPreset(_ path: String) {
        if let p = RtspClient.normalizeURL(urlText) {
            urlText = "rtsp://\(p.host):\(p.port)\(path)"
        } else {
            urlText = "rtsp://192.168.1.64:554\(path)"
        }
    }

    private func startPlayback() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        controller.start(urlString: url, username: username.trimmingCharacters(in: .whitespaces), password: password)
    }
}