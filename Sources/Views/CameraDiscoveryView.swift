import SwiftUI

// MARK: - 摄像头专属识别（ONVIF / 海康 SADP / 大华 DHDiscover）

struct CameraDiscoveryView: View {
    @State private var startIP = ""
    @State private var endIP = ""
    @State private var localDesc = ""
    @State private var didPrepare = false
    @State private var scanning = false
    @State private var statusText = ""
    @State private var devices: [CameraDevice] = []
    @State private var notes: [String] = []
    @State private var errorText: String? = nil
    @State private var elapsed = ""
    @State private var webRequest: DeviceWebRequest? = nil
    @State private var cameraSheet: CameraSheet? = nil
    @State private var credRevision = 0

    private enum CameraSheet: Identifiable {
        case rtsp(RtspPrefill)
        case live(RtspPrefill)
        case snapshot(SnapshotPrefill)

        var id: String {
            switch self {
            case .rtsp(let p): return "rtsp-\(p.id.uuidString)"
            case .live(let p): return "live-\(p.id.uuidString)"
            case .snapshot(let p): return "snapshot-\(p.id.uuidString)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inputCard

                if scanning { scanningCard }
                if let e = errorText { ErrorNote(text: e) }
                if !devices.isEmpty { resultList }
                if !notes.isEmpty { notesCard }

                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("摄像头识别")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { prepare() }
        .onReceive(NotificationCenter.default.publisher(for: .cameraCredentialsDidChange)) { _ in
            credRevision += 1
        }
        .sheet(item: $webRequest) { req in
            DeviceWebView(host: req.ip, ports: req.ports, vendor: req.vendor, model: req.model, source: req.source)
        }
        .sheet(item: $cameraSheet) { item in
            switch item {
            case .rtsp(let p):
                NavigationStack {
                    RtspTesterView(prefill: p)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { cameraSheet = nil }
                            }
                        }
                }
            case .live(let p):
                NavigationStack {
                    let saved = CameraCredentialVault.shared.camera(ip: p.ip, mac: p.mac)
                    let port = saved?.rtspPort ?? p.port
                    let rawPath = saved?.rtspPath ?? p.path
                    let u = saved?.username ?? "admin"
                    let pw = saved?.password ?? ""
                    let path = RtspTemplates.applyPlaceholders(rawPath, username: u, password: pw)
                    RtspPlayerView(initialURL: "rtsp://\(p.ip):\(port)\(path)", username: u, password: pw,
                                   prefillName: p.templateName, vendor: p.vendor, model: p.model, source: p.source,
                                   autoStart: true, deviceIP: p.ip, deviceMAC: p.mac)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { cameraSheet = nil }
                            }
                        }
                }
            case .snapshot(let p):
                NavigationStack {
                    SnapshotView(prefill: p, autoStart: p.autoStart)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { cameraSheet = nil }
                            }
                        }
                }
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("识别范围")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                InputField(title: "起始 IP", placeholder: "192.168.1.1", text: $startIP, keyboard: .numbersAndPunctuation)
                InputField(title: "结束 IP", placeholder: "192.168.1.254", text: $endIP, keyboard: .numbersAndPunctuation)
            }
            if !localDesc.isEmpty {
                Text(localDesc).font(.caption).foregroundStyle(.secondary)
            }
            ActionButton(title: scanning ? "识别中…" : "开始识别摄像头", icon: "video.fill", disabled: scanning) {
                Task { await runDiscover() }
            }
            Text("同时发三种探测包：ONVIF（通用协议，带型号和 HTTP 端口）、海康 SADP（型号 / MAC / HTTP / 服务端口）、大华 DHDiscover（型号 / MAC / 端口），同一台设备自动合并成一条。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("识别约 3 秒：先发组播/广播，再对范围内每台 IP 逐个单播兜底。iOS 可能限制组播/广播发送，只响应组播的设备有可能识别不到。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var scanningCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var resultList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("发现 \(devices.count) 台摄像头 / 录像机")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !elapsed.isEmpty {
                    Text("耗时 \(elapsed)").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(devices) { d in
                    deviceRow(d)
                    if d.id != devices.last?.id { Divider() }
                }
            }
            .card()
        }
    }

    private func deviceRow(_ d: CameraDevice) -> some View {
        let saved = savedCredential(for: d)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                openLive(d)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "video.fill")
                            .foregroundStyle(AppTheme.orange)
                        Text(d.model ?? "未识别型号")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 6) {
                        Text(d.ip)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                        Spacer()
                        if saved != nil {
                            Text("已记密码")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(AppTheme.green.opacity(0.14), in: Capsule())
                                .foregroundStyle(AppTheme.green)
                        }
                        ForEach(sourceTags(d.source), id: \.self) { tag in
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(AppTheme.accent.opacity(0.14), in: Capsule())
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            infoPill("品牌", d.vendor ?? "未知")
                            infoPill("HTTP 端口", d.httpPort.map { String($0) } ?? "未知")
                        }
                        HStack(spacing: 8) {
                            infoPill("RTSP 端口", d.rtspPort.map { String($0) } ?? "554（默认）")
                            infoPill("MAC", d.mac ?? "未知")
                        }
                        if let sp = d.servicePort {
                            infoPill("私有端口", String(sp))
                        }
                        if let fw = d.firmware, !fw.isEmpty {
                            infoPill("固件", fw)
                        }
                        if let url = d.serviceURL, !url.isEmpty {
                            Text("ONVIF：\(url)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if let s = saved {
                            HStack(spacing: 4) {
                                Image(systemName: "key.fill").font(.caption2).foregroundStyle(AppTheme.green)
                                Text("已记住 \(s.username) / \(s.password.isEmpty ? "空密码" : "••••••") · \(s.verifiedByLabel)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            let brandKey = RtspTemplates.brandKey(vendor: d.vendor, source: d.source, model: d.model)
            if brandKey == "ezviz" {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.orange)
                    Text("萤石 / CS- 型号默认关闭 RTSP：实时画面打不开时，可先点「抓 HTTP 快照」试单帧，或在萤石云 App 开本地服务 → RTSP。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 8) {
                Button {
                    openLive(d)
                } label: {
                    Label(saved != nil ? "直接看（已记密码）" : "看实时画面",
                          systemImage: saved != nil ? "bolt.circle.fill" : "play.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    openSnapshot(d)
                } label: {
                    Label("抓 HTTP 快照（单帧兜底）", systemImage: "camera.fill")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                HStack(spacing: 10) {
                    Button {
                        openWeb(d)
                    } label: {
                        Label("打开网页", systemImage: "safari.fill")
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        openRTSP(d)
                    } label: {
                        Label("测试 RTSP", systemImage: "play.rectangle.fill")
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func infoPill(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption2, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func sourceTags(_ source: String) -> [String] {
        source.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes, id: \.self) { n in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(AppTheme.orange)
                    Text(n)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("识别到设备后能做什么").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text("• 点「看实时画面」或设备卡片：按识别到的品牌自动套用 RTSP 地址（海康 / 大华 / 水星·TP-LINK / 宇视 / 萤石 / 乐橙 / 雄迈·乔安 / 天视通 / 天地伟业 / 有看头 / Reolink 等 11 类），输入账号密码后直接在 App 内解码显示摄像头画面（不依赖网页插件，支持 H.264 / H.265）；模板不对会自动逐个尝试常见地址。成功出画面后会记住这台摄像头的账号密码，并在品牌密码库累计成功率——下次识别到它显示「已记密码」，点「直接看（已记密码）」不用再输。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 点「抓 HTTP 快照」：RTSP 554 端口没开、提示 Connection refused 时的单帧兜底。按品牌自动尝试常见 HTTP 快照路径（海康/萤石 ISAPI、大华/乐橙 CGI、水星/TP-LINK 等），支持 Basic/Digest 认证，留空密码会按品牌优先试密码库里成功率高的已验证密码，再试公开默认账号；只抓一张图，不依赖 554。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 萤石 / CS- 型号经常默认关闭 RTSP 和本地快照：先看卡片上的提示，或去「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开 RTSP。")
            Text("• 点「打开网页」：直接用它报出来的 HTTP 端口打开管理页（不用再猜端口）；打不开时应用会自动尝试常见登录路径并给出中文诊断。网页提示“下载浏览器插件”时，App 会自动弹出「改用 App 实时画面」入口，不用再回网页里找。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 点「测试 RTSP」：按品牌自动套用对应取流地址模板，输入账号密码验证 OPTIONS + DESCRIBE 握手并解析编码（H.264 / H.265 / 音频）。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 海康 SADP 也会发现录像机（NVR）和部分萤石设备；大华 DHDiscover 也会发现大华录像机和对讲门口机。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: 操作

    private func openWeb(_ d: CameraDevice) {
        let ports: [UInt16]
        if let p = d.httpPort, p > 0 {
            ports = [p]
        } else {
            ports = [80, 443, 8000, 8080, 8001, 8081, 81, 88, 8899]
        }
        webRequest = DeviceWebRequest(ip: d.ip, ports: ports, vendor: d.vendor, model: d.model, source: d.source)
    }

    private func savedCredential(for d: CameraDevice) -> SavedCameraCredential? {
        _ = credRevision
        return CameraCredentialVault.shared.camera(ip: d.ip, mac: d.mac)
    }

    private func openRTSP(_ d: CameraDevice) {
        let path = RtspTemplates.path(for: d.vendor, source: d.source, model: d.model)
        cameraSheet = .rtsp(RtspPrefill(
            ip: d.ip,
            port: d.rtspPort ?? 554,
            templateName: RtspTemplates.name(for: d.vendor, source: d.source, model: d.model),
            path: path,
            vendor: d.vendor,
            model: d.model,
            source: d.source,
            mac: d.mac
        ))
    }

    private func openLive(_ d: CameraDevice) {
        let path = RtspTemplates.path(for: d.vendor, source: d.source, model: d.model)
        cameraSheet = .live(RtspPrefill(
            ip: d.ip,
            port: d.rtspPort ?? 554,
            templateName: RtspTemplates.name(for: d.vendor, source: d.source, model: d.model),
            path: path,
            vendor: d.vendor,
            model: d.model,
            source: d.source,
            mac: d.mac
        ))
    }

    private func openSnapshot(_ d: CameraDevice) {
        let key = RtspTemplates.brandKey(vendor: d.vendor, source: d.source, model: d.model)
        let brand: String? = {
            switch key {
            case "ezviz": return "萤石模板"
            case "hik": return "海康模板"
            case "dahua": return "大华模板"
            case "imou": return "乐橙模板"
            case "tplink": return "水星 / TP-LINK 模板"
            case "uniview": return "宇视模板"
            default: return nil
            }
        }()
        let note = [d.model, brand].compactMap { $0 }.joined(separator: " · ")
        let saved = savedCredential(for: d)
        cameraSheet = .snapshot(SnapshotPrefill(
            ip: d.ip,
            port: d.httpPort ?? 80,
            username: saved?.username ?? "admin",
            password: saved?.password ?? "",
            vendor: d.vendor,
            model: d.model,
            source: d.source,
            mac: d.mac,
            autoStart: true,
            originNote: note.isEmpty ? nil : note
        ))
    }

    private func prepare() {
        if didPrepare { return }
        didPrepare = true
        guard let wifi = NetInfo.wifiLocal(), let ipVal = IPMath.parseIPv4(wifi.ip) else {
            startIP = "192.168.1.1"
            endIP = "192.168.1.254"
            localDesc = "未读取到本机 Wi-Fi 地址，已填默认范围 192.168.1.1 ~ 192.168.1.254。"
            return
        }
        let rawPrefix = wifi.prefix ?? 24
        let prefix = max(rawPrefix, 22)
        let net = ipVal & IPMath.mask(prefix: prefix)
        if let r = IPMath.usableRange(network: net, prefix: prefix) {
            startIP = IPMath.ipString(r.0)
            endIP = IPMath.ipString(r.1)
        } else {
            startIP = IPMath.ipString(net + 1)
            endIP = IPMath.ipString(net + 254)
        }
        var totalHosts = 0
        if let s = IPMath.parseIPv4(startIP), let e = IPMath.parseIPv4(endIP), e >= s {
            totalHosts = Int(e - s) + 1
        }
        localDesc = "本机 Wi-Fi：\(wifi.ip)/\(rawPrefix)，已按网段填好范围（\(startIP) ~ \(endIP)，共 \(totalHosts) 台）。"
    }

    @MainActor
    private func runDiscover() async {
        errorText = nil
        devices = []
        notes = []
        elapsed = ""
        guard let a = IPMath.parseIPv4(startIP), let b = IPMath.parseIPv4(endIP), a <= b else {
            errorText = "起始/结束 IP 格式不正确，或起始 IP 大于结束 IP"
            return
        }
        let count = Int(b - a) + 1
        guard count <= 1024 else {
            errorText = "范围太大（\(count) 台），请缩小到 1024 台以内"
            return
        }
        let hosts: [String] = (0..<count).map { IPMath.ipString(a + UInt32($0)) }
        var broadcasts: [String] = ["255.255.255.255"]
        if let wifi = NetInfo.wifiLocal(), let ipVal = IPMath.parseIPv4(wifi.ip), let prefix = wifi.prefix, prefix >= 1, prefix <= 30 {
            let net = ipVal & IPMath.mask(prefix: prefix)
            broadcasts.append(IPMath.ipString(IPMath.broadcast(network: net, prefix: prefix)))
        }
        scanning = true
        statusText = "正在发送 ONVIF / 海康 SADP / 大华探测（约 3 秒）…"
        let t0 = Date()
        let out = await CameraDiscoveryEngine.discover(hosts: hosts, broadcastIPs: broadcasts, timeout: 2.6)
        elapsed = String(format: "%.1f 秒", Date().timeIntervalSince(t0))
        devices = out.devices
        notes = out.notes
        scanning = false
    }
}