import SwiftUI

// MARK: - 摄像头 RTSP 地址模板

struct RtspPrefill: Identifiable {
    let id = UUID()
    let ip: String
    let port: UInt16
    let templateName: String
    let path: String
}

enum RtspTemplates {
    struct Preset: Identifiable {
        let id = UUID()
        let title: String
        let path: String
    }

    static let presets: [Preset] = [
        Preset(title: "海康 · 通道1主码流", path: "/Streaming/Channels/101"),
        Preset(title: "海康 · 通道1子码流", path: "/Streaming/Channels/102"),
        Preset(title: "海康（旧固件）", path: "/h264/ch1/main/av_stream"),
        Preset(title: "大华 · 通道1主码流", path: "/cam/realmonitor?channel=1&subtype=0"),
        Preset(title: "大华 · 子码流", path: "/cam/realmonitor?channel=1&subtype=1")
    ]

    static func path(for vendor: String?, source: String) -> String {
        let v = ((vendor ?? "") + " " + source).lowercased()
        if v.contains("dahua") || v.contains("大华") { return "/cam/realmonitor?channel=1&subtype=0" }
        if v.contains("hik") || v.contains("海康") { return "/Streaming/Channels/101" }
        return "/Streaming/Channels/101"
    }

    static func name(for vendor: String?, source: String) -> String {
        let v = ((vendor ?? "") + " " + source).lowercased()
        if v.contains("dahua") || v.contains("大华") { return "大华模板" }
        if v.contains("hik") || v.contains("海康") { return "海康模板" }
        return "通用模板（海康路径）"
    }
}

// MARK: - RTSP 取流测试

struct RtspTesterView: View {
    @State private var urlText: String
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var testing = false
    @State private var result: RtspProbeResult? = nil
    @State private var errorText: String? = nil
    @State private var showPassword = false
    @State private var elapsed: String = ""
    @State private var livePrefill: LivePlayerPrefill? = nil
    private let prefillName: String?

    init(prefill: RtspPrefill? = nil) {
        self.prefillName = prefill?.templateName
        if let p = prefill {
            _urlText = State(initialValue: "rtsp://\(p.ip):\(p.port)\(p.path)")
        } else {
            _urlText = State(initialValue: "rtsp://192.168.1.64:554/Streaming/Channels/101")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inputCard
                if testing { testingCard }
                if let r = result { resultCard(r) }
                if let e = errorText { failureCard(e) }
                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("RTSP 取流测试")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $livePrefill) { p in
            NavigationStack {
                RtspPlayerView(initialURL: p.url, username: p.username, password: p.password,
                               prefillName: p.title, autoStart: true)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { livePrefill = nil }
                        }
                    }
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let n = prefillName {
                Text("已按摄像头识别的品牌自动填好地址（\(n)），输入账号密码后点测试。")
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
            Text("地址模板（点一下换成对应路径，IP 和端口沿用上面的地址）")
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
            ActionButton(title: testing ? "测试中…" : "开始测试", icon: "play.circle.fill", disabled: testing) {
                Task { await runTest() }
            }
            Text("留空用户名密码 = 不带认证直接测试；海康/大华常见为 Basic 或 Digest 认证，账号密码一般就是摄像头激活时设置的。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var testingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在连接摄像头，发送 OPTIONS / DESCRIBE 并解析 SDP…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private func resultCard(_ r: RtspProbeResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("连接成功 · \(r.authMode)")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer()
                if !elapsed.isEmpty {
                    Text(elapsed).font(.caption).foregroundStyle(.secondary)
                }
            }
            KVRow(k: "地址", v: r.url, mono: true)
            if let s = r.server, !s.isEmpty { KVRow(k: "服务器", v: s) }
            if let sess = r.session, !sess.isEmpty { KVRow(k: "Session", v: sess, mono: true) }
            KVRow(k: "视频流", v: "\(r.tracks.count) 路")

            VStack(alignment: .leading, spacing: 8) {
                ForEach(r.tracks) { t in
                    HStack(spacing: 10) {
                        Image(systemName: t.media.lowercased() == "video" ? "video.fill" : "waveform")
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(t.mediaText) · \(t.encoding)")
                                .font(.subheadline.weight(.semibold))
                            if let c = t.clock {
                                Text("时钟 \(c)\(t.control.map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(t.encoding)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AppTheme.accent.opacity(0.14), in: Capsule())
                    }
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("握手过程").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(r.steps.enumerated()), id: \.offset) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(item.offset + 1).").font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(item.element).font(.caption).textSelection(.enabled)
                    }
                }
            }

            Button {
                livePrefill = LivePlayerPrefill(url: r.url, username: username, password: password, title: "RTSP 测试结果")
            } label: {
                Label("看实时画面", systemImage: "play.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            DisclosureGroup("查看原始 SDP") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(r.sdp)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CopyButton(value: r.sdp, label: "复制 SDP")
                    CopyButton(value: r.url, label: "复制 RTSP 地址")
                }
                .padding(.top, 6)
            }
            .font(.footnote.weight(.medium))
        }
        .card()
    }

    private func failureCard(_ e: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(AppTheme.red)
                Text("测试失败").font(.headline).foregroundStyle(AppTheme.red)
            }
            ErrorNote(text: e)
            VStack(alignment: .leading, spacing: 5) {
                Text("可以这样排查：").font(.footnote.weight(.semibold))
                Text("• 确认 IP 能通：先用「端口检测」测 \(hostPortText) 是否开放。")
                Text("• 确认 RTSP 端口：海康默认 554，大华默认 554（部分改过）；地址格式 rtsp://IP:端口/路径。")
                Text("• 确认路径：点上面的模板切换海康 / 大华路径；多通道 NVR 把 101 改成 201、301… 或 channel=2。")
                Text("• 确认账号密码：先用摄像头网页后台能登录的账号；密码错会提示 401。")
                Text("• 设备没开 RTSP：部分摄像头/门铃只支持私有协议或云平台，需要在网页后台或 NVR 里开启 RTSP/ONVIF。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .card()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("说明").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text("RTSP 测试只做 OPTIONS + DESCRIBE 握手并解析 SDP（能拿到编码、时钟、轨道信息），不拉取视频画面。验证通过后点上面的「看实时画面」，App 会用同一套地址和账号在内部直接解码显示实时画面（支持 RTSP over TCP + H.264 / H.265）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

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

    private var hostPortText: String {
        guard let p = RtspClient.normalizeURL(urlText) else { return "RTSP 端口" }
        return "\(p.host):\(p.port)"
    }

    @MainActor
    private func runTest() async {
        result = nil
        errorText = nil
        elapsed = ""
        testing = true
        let t0 = Date()
        let r = await RtspClient.probe(urlString: urlText, username: username, password: password, timeout: 5)
        elapsed = String(format: "%.2f 秒", Date().timeIntervalSince(t0))
        testing = false
        switch r {
        case .success(let res): result = res
        case .failure(let err): errorText = err.errorDescription ?? "未知错误"
        }
    }
}