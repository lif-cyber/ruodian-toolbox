import SwiftUI

// MARK: - 车牌识别相机 / 道闸局域网扫描
//
// 连上现场 Wi-Fi 后扫描局域网网页端口，按网页标题、正文关键词、Server 头和端口
// 识别车牌识别相机、道闸或停车管理后台，并给出对应厂家公开的出厂默认账号。

struct PlateGateScanView: View {
    @State private var startIP = ""
    @State private var endIP = ""
    @State private var portsText = "80,443,8000,8080,81,88,8001,8081,19099,8899"
    @State private var localDesc = ""
    @State private var didPrepare = false
    @State private var didAutoScan = false

    @State private var scanning = false
    @State private var progress: Double = 0
    @State private var statusText = ""
    @State private var devices: [PlateGateDevice] = []
    @State private var notes: [String] = []
    @State private var scanSummary = ""
    @State private var errorText: String? = nil
    @State private var elapsed = ""
    @State private var expandedVendorKeys: Set<String> = []
    @State private var webRequest: DeviceWebRequest? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inputCard
                if let e = errorText { ErrorNote(text: e) }
                if scanning || !scanSummary.isEmpty { scanStatusCard }
                if !devices.isEmpty { resultList }
                if !notes.isEmpty { notesCard }
                usageCard
                vendorReferenceCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("车牌道闸识别")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            prepare()
            autoScanForDebugIfNeeded()
        }
        .sheet(item: $webRequest) { req in
            DeviceWebView(
                host: req.ip,
                ports: req.ports,
                vendor: req.vendor,
                model: req.model,
                source: req.source,
                plateVendorKey: req.plateVendorKey,
                autoTryDefaults: req.autoTryDefaults,
                preferredPath: req.preferredPath
            )
        }
    }

    // MARK: - 输入卡片

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("扫描范围（先连上现场 Wi-Fi）")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                InputField(title: "起始 IP", placeholder: "192.168.1.1", text: $startIP, keyboard: .numbersAndPunctuation)
                InputField(title: "结束 IP", placeholder: "192.168.1.254", text: $endIP, keyboard: .numbersAndPunctuation)
            }
            if !localDesc.isEmpty {
                Text(localDesc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InputField(title: "探测端口（英文逗号分隔）", placeholder: "80,443,8000,8080,19099", text: $portsText, keyboard: .numbersAndPunctuation)
            ActionButton(title: scanning ? "扫描识别中…" : "开始扫描车牌道闸", icon: "car.2.fill", disabled: scanning) {
                Task { await runScan() }
            }
            Text("扫描分两步：先探测这些 IP 的网页端口，再抓取网页标题/关键字/Server 头，按厂家特征识别臻识、华夏智信、芊熠、信路通、中控智慧、海康、大华、科拓、捷顺等车牌相机/道闸/停车后台。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("只做页面指纹读取，不会修改设备配置。默认账号仅在点「打开后台并自动尝试默认账号」后用于登录本机页面，最多尝试 3 个；失败次数过多可能触发设备锁定。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    // MARK: - 进度卡片

    private var scanStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if scanning {
                ProgressView(value: max(0, min(1, progress)))
                    .tint(AppTheme.accent)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(statusText.isEmpty ? "正在扫描…" : statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !scanSummary.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.green)
                    Text(scanSummary)
                        .font(.footnote.weight(.medium))
                    Spacer()
                    if !elapsed.isEmpty {
                        Text("耗时 \(elapsed)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .card()
    }

    // MARK: - 结果列表

    private var resultList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("发现 \(devices.count) 台车牌 / 道闸相关设备")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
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

    private func deviceRow(_ d: PlateGateDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "car.2.fill")
                    .foregroundStyle(AppTheme.orange)
                Text(d.vendorName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let model = d.model, !model.isEmpty {
                    Text(model)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(AppTheme.orange.opacity(0.14), in: Capsule())
                        .foregroundStyle(AppTheme.orange)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(d.addressText)
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                if let title = d.title, !title.isEmpty {
                    Text("网页标题：\(title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    infoPill("端口", String(d.port))
                    infoPill("依据", d.matchedBy)
                }
                if let server = d.server, !server.isEmpty {
                    infoPill("Server", server)
                }
                if let path = d.loginPath, !path.isEmpty, path != "/" {
                    Text("登录路径：\(path)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let extra = defaultIPHint(for: d) {
                    Text(extra)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("公开出厂默认账号")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !d.credentials.isEmpty {
                        CopyButton(value: d.credentials.map { "\($0.username) / \($0.password)" }.joined(separator: "\n"), label: "复制账号")
                    }
                }
                if d.credentials.isEmpty {
                    Text("未查到统一的公开默认账号，请查看机身标签或项目交付密码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(d.credentials, id: \.self) { c in
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.orange)
                            Text(c.display)
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !d.hint.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.accent)
                    Text(d.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 8) {
                Button {
                    openDevice(d, autoTryDefaults: true)
                } label: {
                    Label("打开后台并自动尝试默认账号", systemImage: "key.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    openDevice(d, autoTryDefaults: false)
                } label: {
                    Label("仅打开后台（手动登录）", systemImage: "safari.fill")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                HStack {
                    Text(d.loginURLText)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    CopyButton(value: d.loginURLText, label: "复制地址")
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

    private func defaultIPHint(for d: PlateGateDevice) -> String? {
        let ips = PlateGateVendors.defaultIPs(for: d.vendorKey)
        guard let first = ips.first, !ips.contains(d.ip) else { return nil }
        return "该厂家常见默认 IP：\(ips.joined(separator: " / "))"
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

    // MARK: - 使用场景说明

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("现场怎么用").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text("• 新接手小区/停车场：连现场 Wi-Fi 扫一遍，先定位车牌相机、道闸和岗亭管理后台的 IP 与端口，不用挨个拆机看标签。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 忘记密码/设备被上一任调过：打开识别到的登录页，按厂家自动尝试公开出厂默认账号（最多 3 个），命中后立即修改密码。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 多厂家混装停车项目：臻识/华夏智信/芊熠/信路通/中控智慧相机与海康/大华/科拓/捷顺停车后台分开列，卡片上直接写好默认 IP、端口和账号，方便逐台核对。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 只打开后台而不自动尝试：选「仅打开后台」，自己手动输入项目密码，不消耗尝试次数。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: - 常见厂家速查

    private var vendorReferenceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("常见车牌/道闸厂家默认账号速查")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(PlateGateVendors.profiles) { v in
                DisclosureGroup(isExpanded: bindingForVendor(v.id)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("常见默认 IP：\(v.defaultIPs.isEmpty ? "未查到统一值" : v.defaultIPs.joined(separator: " / "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("常见端口：\(v.ports.map { String($0) }.joined(separator: " / "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(v.credentials, id: \.self) { c in
                            HStack(spacing: 6) {
                                Image(systemName: "key.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.orange)
                                Text(c.display)
                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                    .textSelection(.enabled)
                                Spacer()
                                CopyButton(value: "\(c.username) / \(c.password)", label: "复制")
                            }
                        }
                        Text(v.hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let cloud = v.cloudURL, let u = URL(string: cloud) {
                            Link(destination: u) {
                                Label("打开厂家云端平台：\(cloud)", systemImage: "arrow.up.right.square")
                                    .font(.caption)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    HStack(spacing: 6) {
                        Text(v.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(v.defaultIPs.first ?? "—") · \(v.credentials.first?.display ?? "—")")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                if v.id != PlateGateVendors.profiles.last?.id { Divider() }
            }
            Text("以上为公开出厂 / IPC 常见默认值，不保证所有批次和固件一致；新设备通常要求首次激活时设置密码，以机身标签或项目交付密码为准。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func bindingForVendor(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expandedVendorKeys.contains(id) },
            set: { newValue in
                if newValue { expandedVendorKeys.insert(id) } else { expandedVendorKeys.remove(id) }
            }
        )
    }

    // MARK: - 操作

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

    private func autoScanForDebugIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        guard let si = args.firstIndex(of: "-pgstart"), si + 1 < args.count,
              let ei = args.firstIndex(of: "-pgend"), ei + 1 < args.count else { return }
        startIP = args[si + 1]
        endIP = args[ei + 1]
        if let pi = args.firstIndex(of: "-pgports"), pi + 1 < args.count {
            portsText = args[pi + 1]
        }
        guard !didAutoScan else { return }
        didAutoScan = true
        localDesc = "调试模式：扫描范围 \(startIP) ~ \(endIP)"
        Task { await runScan() }
    }

    private func openDevice(_ d: PlateGateDevice, autoTryDefaults: Bool) {
        webRequest = DeviceWebRequest(
            ip: d.ip,
            ports: [d.port],
            vendor: d.vendorName,
            model: d.model ?? d.title,
            source: "车牌道闸扫描",
            plateVendorKey: d.vendorKey,
            autoTryDefaults: autoTryDefaults,
            preferredPath: d.loginPath
        )
    }

    private func parsedPorts() -> [UInt16] {
        let separators = CharacterSet(charactersIn: ",，;； \n\t")
        let tokens = portsText.components(separatedBy: separators).filter { !$0.isEmpty }
        var out: [UInt16] = []
        for t in tokens {
            if let p = UInt16(t), p > 0, !out.contains(p) { out.append(p) }
        }
        if out.isEmpty && tokens.isEmpty {
            return PlateGateVendors.defaultPorts
        }
        return out
    }

    @MainActor
    private func runScan() async {
        errorText = nil
        devices = []
        notes = []
        elapsed = ""
        scanSummary = ""
        progress = 0
        guard let a = IPMath.parseIPv4(startIP), let b = IPMath.parseIPv4(endIP), a <= b else {
            errorText = "起始/结束 IP 格式不正确，或起始 IP 大于结束 IP"
            return
        }
        let count = Int(b - a) + 1
        guard count <= 1024 else {
            errorText = "范围太大（\(count) 台），请缩小到 1024 台以内再扫"
            return
        }
        let ports = parsedPorts()
        guard !ports.isEmpty else {
            errorText = "端口格式不正确，请用英文逗号分隔，例如：80,443,8000,8080,19099"
            return
        }
        let hosts: [String] = (0..<count).map { IPMath.ipString(a + UInt32($0)) }
        scanning = true
        statusText = "准备扫描 \(count) 台设备 × \(ports.count) 个端口…"
        let t0 = Date()
        let out = await PlateGateScanner.scan(hosts: hosts, ports: ports) { frac, text in
            progress = frac
            statusText = text
        }
        elapsed = String(format: "%.1f 秒", Date().timeIntervalSince(t0))
        devices = out.devices
        notes = out.notes
        progress = 1
        scanSummary = "扫描 \(out.scannedHosts) 台，开放端口 \(out.openPortCount) 个，识别到 \(out.devices.count) 台"
        scanning = false
    }
}