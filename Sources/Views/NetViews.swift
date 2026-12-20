import SwiftUI

// MARK: - 我的 IP

struct MyIPView: View {
    @State private var loading = true
    @State private var ip4: String? = nil
    @State private var ip6: String? = nil
    @State private var geo4: IPGeoInfo? = nil
    @State private var geo6: IPGeoInfo? = nil
    @State private var errorText: String? = nil
    @State private var interfaces: [LocalInterface] = []

    @State private var query = ""
    @State private var queryLoading = false
    @State private var queryResult: IPGeoInfo? = nil
    @State private var queryError: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在获取公网 IP 与归属地…").foregroundStyle(.secondary)
                    }
                    .card()
                }
                if let e = errorText { ErrorNote(text: e) }

                if ip4 != nil || geo4 != nil {
                    ipCard(title: "公网 IPv4", ip: ip4 ?? geo4?.ip ?? "-", geo: geo4, color: AppTheme.accent)
                }
                if ip6 != nil || geo6 != nil {
                    ipCard(title: "公网 IPv6", ip: ip6 ?? geo6?.ip ?? "-", geo: geo6, color: AppTheme.teal)
                }
                if !loading && ip4 == nil && ip6 == nil {
                    ErrorNote(text: "没有获取到公网 IP：请检查网络连接后下拉重试。")
                }

                SectionTitle(text: "本机网卡地址")
                VStack(alignment: .leading, spacing: 10) {
                    if interfaces.isEmpty {
                        Text("暂时读不到本机网卡地址").foregroundStyle(.secondary).font(.subheadline)
                    } else {
                        ForEach(interfaces) { it in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(it.friendlyName).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    CopyButton(value: it.ip)
                                }
                                Text("\(it.ip)\(it.prefix.map { "/\($0)" } ?? "")  掩码 \(it.mask.isEmpty ? "-" : it.mask)")
                                    .font(.system(.subheadline, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            if it.id != interfaces.last?.id { Divider() }
                        }
                    }
                }
                .card()

                SectionTitle(text: "查询任意 IP / 域名")
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "IP 或域名", placeholder: "例如 114.114.114.114 或 baidu.com", text: $query)
                    ActionButton(title: queryLoading ? "查询中…" : "查询归属地", icon: "magnifyingglass", disabled: queryLoading) {
                        Task { await runLookup() }
                    }
                    if let err = queryError { ErrorNote(text: err) }
                    if let g = queryResult { geoRows(g) }
                }
                .card()
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("我的 IP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func ipCard(title: String, ip: String, geo: IPGeoInfo?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline).foregroundStyle(color)
                Spacer()
                CopyButton(value: ip)
            }
            Text(ip)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
            if let g = geo {
                Divider()
                KVRow(k: "归属地", v: "\(g.country) \(g.region) \(g.city)")
                KVRow(k: "运营商", v: g.isp)
                KVRow(k: "组织", v: g.org)
                KVRow(k: "ASN", v: g.asn)
                KVRow(k: "时区", v: g.timezone)
            } else {
                Text("归属地暂未获取到（接口限流或超时），IP 本身已拿到。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func geoRows(_ g: IPGeoInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            KVRow(k: "IP", v: g.ip, mono: true)
            KVRow(k: "版本", v: "IPv\(g.version)")
            KVRow(k: "归属地", v: "\(g.country) \(g.region) \(g.city)")
            KVRow(k: "运营商", v: g.isp)
            KVRow(k: "组织", v: g.org)
            KVRow(k: "ASN", v: g.asn)
            KVRow(k: "时区", v: g.timezone)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        errorText = nil
        interfaces = NetInfo.localInterfaces()
        let a4 = await NetTool.fetchPublicIP(version: 4)
        let a6 = await NetTool.fetchPublicIP(version: 6)
        ip4 = a4
        ip6 = a6
        if let s = a4 { geo4 = try? await NetTool.lookupIP(s) }
        if let s = a6 { geo6 = try? await NetTool.lookupIP(s) }
        if a4 == nil && a6 == nil {
            errorText = "获取公网 IP 失败，请确认手机已联网（或稍后重试）。"
        }
        loading = false
    }

    @MainActor
    private func runLookup() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { queryError = "请输入 IP 或域名"; return }
        queryLoading = true
        queryError = nil
        queryResult = nil
        do {
            let g = try await NetTool.lookupIP(q)
            queryResult = g
        } catch {
            queryError = NetTool.describe(error)
        }
        queryLoading = false
    }
}

// MARK: - 端口检测

struct PortCheckView: View {
    private static let presetPorts: [UInt16] = [21, 22, 23, 53, 80, 443, 445, 554, 1883, 3389, 8000, 8080, 8443, 34567, 37777]

    @State private var host = ""
    @State private var selected: Set<UInt16> = [80, 443, 554, 8000, 37777, 8080]
    @State private var customPorts = ""
    @State private var results: [TCPProbeResult] = []
    @State private var running = false
    @State private var doneCount = 0
    @State private var totalCount = 0
    @State private var errorText: String? = nil

    private let chipColumns = [GridItem(.adaptive(minimum: 76), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "目标 IP / 域名", placeholder: "例如 192.168.1.108 或 baidu.com", text: $host)
                    Text("常用端口（点击选择）")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 8) {
                        ForEach(Self.presetPorts, id: \.self) { p in
                            Chip(text: "\(p)", selected: selected.contains(p)) { toggle(p) }
                        }
                    }
                    InputField(title: "其他端口（逗号分隔）", placeholder: "例如 5000,7681,8899", text: $customPorts, keyboard: .numbersAndPunctuation)
                    ActionButton(title: running ? "检测中…" : "开始检测", icon: "bolt.fill", disabled: running || host.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Task { await run() }
                    }
                    if running {
                        ProgressView(value: Double(doneCount), total: Double(max(1, totalCount)))
                        Text("已检测 \(doneCount) / \(totalCount)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let e = errorText { ErrorNote(text: e) }
                }
                .card()

                if !results.isEmpty {
                    SectionTitle(text: "检测结果")
                    VStack(spacing: 0) {
                        ForEach(results) { r in
                            resultRow(r)
                            if r.id != results.last?.id { Divider() }
                        }
                    }
                    .card()
                    Text("说明：能建立 TCP 连接 = 端口开放；超时或被拒绝 = 端口未开放 / 被防火墙拦截。检测为一次性主动连接，不会修改设备。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("端口检测")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func resultRow(_ r: TCPProbeResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: r.open ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(r.open ? Color.green : Color.secondary)
            Text("\(r.port)")
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(width: 58, alignment: .leading)
            Text(portHint(r.port))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if r.open {
                Text(r.ms.map { "开放 · \($0) ms" } ?? "开放")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Text("未开放").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
    }

    private func portHint(_ port: UInt16) -> String {
        switch port {
        case 80: return "HTTP 网页"
        case 443: return "HTTPS 网页"
        case 554: return "RTSP 视频流"
        case 8000: return "常见于海康等设备"
        case 37777: return "大华设备私有协议"
        case 34567: return "部分 DVR/NVR 方案"
        case 8080, 8443: return "备用 Web 管理"
        case 445: return "SMB 文件共享"
        case 3389: return "远程桌面"
        case 22: return "SSH"
        case 23: return "Telnet"
        case 53: return "DNS"
        case 1883: return "MQTT"
        case 21: return "FTP"
        default: return ""
        }
    }

    private func toggle(_ p: UInt16) {
        if selected.contains(p) { selected.remove(p) } else { selected.insert(p) }
    }

    private func parsedCustomPorts() -> [UInt16] {
        let parts = customPorts.components(separatedBy: CharacterSet(charactersIn: ",，;；、 \n\t"))
        var out: [UInt16] = []
        for s in parts {
            if let n = UInt16(s), n > 0 { out.append(n) }
        }
        return out
    }

    @MainActor
    private func run() async {
        errorText = nil
        results = []
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var ports = Array(selected)
        for p in parsedCustomPorts() where !ports.contains(p) { ports.append(p) }
        ports.sort()
        guard !h.isEmpty else { errorText = "请输入目标 IP 或域名"; return }
        guard !ports.isEmpty else { errorText = "至少选择一个端口"; return }
        running = true
        totalCount = ports.count
        doneCount = 0
        var all: [TCPProbeResult] = []
        var idx = 0
        while idx < ports.count {
            let chunk = Array(ports[idx..<min(idx + 8, ports.count)])
            await withTaskGroup(of: TCPProbeResult.self) { group in
                for p in chunk {
                    group.addTask { await NetTool.probeTCP(host: h, port: p, timeout: 2.0) }
                }
                for await r in group { all.append(r) }
            }
            idx += chunk.count
            doneCount = all.count
            results = all.sorted { $0.port < $1.port }
        }
        running = false
    }
}

// MARK: - 局域网扫描

struct LanHost: Identifiable {
    let id = UUID()
    let ip: String
    let raw: UInt32
    let ports: [UInt16]
    let ping: Bool
    let udp: Bool
    let isSelf: Bool

    var methodText: String {
        var parts: [String] = []
        if isSelf { parts.append("本机") }
        if ping { parts.append("Ping") }
        if udp { parts.append("UDP") }
        if !ports.isEmpty { parts.append("端口") }
        return parts.joined(separator: " · ")
    }

    var hint: String {
        LanHostClassifier.hint(ports: ports, isSelf: isSelf)
    }
}

/// 扫描结果里的一行主机（扫描页和扫描记录详情共用）
struct LanHostRowContent: View {
    let ip: String
    let ports: [UInt16]
    let ping: Bool
    let udp: Bool
    let isSelf: Bool
    let hint: String

    private var methodText: String {
        var parts: [String] = []
        if isSelf { parts.append("本机") }
        if ping { parts.append("Ping") }
        if udp { parts.append("UDP") }
        if !ports.isEmpty { parts.append("端口") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(ip).font(.system(.body, design: .monospaced).weight(.semibold))
                Spacer()
                Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            Text("发现方式：\(methodText)　·　点按打开管理网页")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if !ports.isEmpty {
                Text("开放端口：\(ports.map { String($0) }.joined(separator: ", "))")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.green)
            } else {
                Text("所选端口均未开放")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

private struct LanPortPreset: Identifiable {
    let name: String
    let ports: String
    var id: String { name }
}

struct LanScanView: View {
    @State private var startIP = ""
    @State private var endIP = ""
    @State private var portsText = "80,443,554,8000,8080,37777,34567"
    @State private var scanning = false
    @State private var progress: Double = 0
    @State private var statusText = ""
    @State private var hosts: [LanHost] = []
    @State private var errorText: String? = nil
    @State private var localDesc: String = ""
    @State private var didPrepare = false
    @State private var selfIP: UInt32? = nil
    @State private var webRequest: DeviceWebRequest? = nil
    @State private var showHistory = false
    @State private var lastRecord: ScanRecord? = nil
    @StateObject private var scanStore = ScanStore.shared

    /// 常用扫描方案（一键填入探测端口）
    private let portPresets: [LanPortPreset] = [
        LanPortPreset(name: "默认（摄像头+常用）", ports: "80,443,554,8000,8080,37777,34567"),
        LanPortPreset(name: "海康/大华摄像头", ports: "80,443,554,8000,37777,34567"),
        LanPortPreset(name: "路由/AP/通用", ports: "80,443,22,23,445,3389,8080"),
        LanPortPreset(name: "常用 Web 端口", ports: "80,443,8000,8008,8080,8081,8443,8899"),
        LanPortPreset(name: "仅 Ping（不测端口）", ports: "")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("扫描范围")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        InputField(title: "起始 IP", placeholder: "192.168.1.1", text: $startIP, keyboard: .numbersAndPunctuation)
                        InputField(title: "结束 IP", placeholder: "192.168.1.254", text: $endIP, keyboard: .numbersAndPunctuation)
                    }
                    InputField(title: "探测端口（逗号分隔，可留空）", placeholder: "80,443,554,8000,8080,37777,34567", text: $portsText, keyboard: .numbersAndPunctuation)
                    Text("扫描方案（点一下自动填好端口，也可以手动改）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(portPresets) { p in
                                Chip(text: p.name, selected: normalizedPorts(portsText) == normalizedPorts(p.ports)) {
                                    portsText = p.ports
                                }
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    if !localDesc.isEmpty {
                        Text(localDesc).font(.caption).foregroundStyle(.secondary)
                    }
                    ActionButton(title: scanning ? "扫描中…" : "开始扫描", icon: "magnifyingglass", disabled: scanning) {
                        Task { await runScan() }
                    }
                    if scanning {
                        ProgressView(value: min(max(progress, 0), 1))
                        Text(statusText).font(.caption).foregroundStyle(.secondary)
                    }
                    if let e = errorText { ErrorNote(text: e) }
                    Text("分三步：① Ping 探测在线主机 ② 对不回 Ping 的主机做 UDP 探测 ③ 探测填写的 TCP 端口；结果合并去重，手机、电脑、打印机等没开这些端口的设备也会列出。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("提示：首次使用会弹出“本地网络”权限，请点允许。iOS 无法读取其他设备的 MAC 地址；如果设备开了防火墙、AP 隔离或完全不响应探测，仍可能发现不了。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("扫描完成后，点任意一台主机即可在应用内打开它的管理网页：会自动尝试常见网页端口和登录路径（如海康的 /doc/page/login.asp），打不开时会给出中文原因；每次扫描结果会自动存入右上角「记录」，可在记录里对比两次扫描的新增/下线设备和端口变化，也可以导出分享结果。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .card()

                if !hosts.isEmpty {
                    SectionTitle(text: "发现 \(hosts.count) 台在线主机")
                    VStack(spacing: 0) {
                        ForEach(hosts) { h in
                            Button {
                                openWeb(h)
                            } label: {
                                LanHostRowContent(
                                    ip: h.ip,
                                    ports: h.ports,
                                    ping: h.ping,
                                    udp: h.udp,
                                    isSelf: h.isSelf,
                                    hint: h.hint
                                )
                            }
                            .buttonStyle(.plain)
                            if h.id != hosts.last?.id { Divider() }
                        }
                    }
                    .card()
                }

                if let rec = lastRecord, !scanning, !hosts.isEmpty {
                    SectionTitle(text: "导出 / 分享本次结果")
                    ScanExportButtons(record: rec)
                        .card()
                }

                if hosts.isEmpty && !scanning && progress >= 1 && errorText == nil {
                    ErrorNote(text: "扫描完成，没有发现任何在线主机。请确认手机和它们在同一局域网、已允许“本地网络”权限，并检查起止 IP 是否正确。")
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("局域网扫描")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showHistory = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text("记录")
                    }
                }
            }
        }
        .onAppear { prepare() }
        .sheet(item: $webRequest) { req in
            DeviceWebView(host: req.ip, ports: req.ports)
        }
        .sheet(isPresented: $showHistory) {
            ScanHistoryView(onRescan: { rec in
                startIP = rec.startIP
                endIP = rec.endIP
                portsText = rec.portsText
                Task { await runScan() }
            }, showClose: true)
        }
    }

    private func openWeb(_ h: LanHost) {
        webRequest = DeviceWebRequest(ip: h.ip, ports: h.ports)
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
        selfIP = ipVal
        let rawPrefix = wifi.prefix ?? 24
        let prefix = max(rawPrefix, 22) // 大网段只扫手机所在的 /22，最多 1022 台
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
        if rawPrefix < 22 {
            localDesc = "本机 Wi-Fi：\(wifi.ip)/\(rawPrefix) 是大网段，默认只扫描手机所在的 /22 网段（\(startIP) ~ \(endIP)，\(totalHosts) 台），可手动改小范围。"
        } else {
            localDesc = "本机 Wi-Fi：\(wifi.ip)/\(rawPrefix)，已按本机网段填好扫描范围（\(startIP) ~ \(endIP)，共 \(totalHosts) 台）。"
        }
    }

    private func normalizedPorts(_ text: String) -> String {
        var out: [UInt16] = []
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ",，;；、 \n\t"))
        for s in parts {
            if let n = UInt16(s), n > 0, !out.contains(n) { out.append(n) }
        }
        return out.map { String($0) }.joined(separator: ",")
    }

    private func parsedPorts() -> [UInt16] {
        var out: [UInt16] = []
        let parts = portsText.components(separatedBy: CharacterSet(charactersIn: ",，;；、 \n\t"))
        for s in parts {
            if let n = UInt16(s), n > 0, !out.contains(n) { out.append(n) }
        }
        return out
    }

    private func rebuildHosts(ping: Set<UInt32>, udp: Set<UInt32>, open: [UInt32: Set<UInt16>]) {
        var all = Set<UInt32>()
        all.formUnion(ping)
        all.formUnion(udp)
        all.formUnion(open.keys)
        let me = selfIP
        hosts = all.sorted().map { v in
            LanHost(ip: IPMath.ipString(v), raw: v, ports: open[v, default: []].sorted(), ping: ping.contains(v), udp: udp.contains(v), isSelf: v == me)
        }
    }

    @MainActor
    private func runScan() async {
        errorText = nil
        hosts = []
        lastRecord = nil
        progress = 0
        statusText = ""
        guard let a = IPMath.parseIPv4(startIP), let b = IPMath.parseIPv4(endIP), a <= b else {
            errorText = "起始/结束 IP 格式不正确，或起始 IP 大于结束 IP"; return
        }
        let count = Int(b - a) + 1
        guard count <= 1024 else { errorText = "范围太大（\(count) 台），请缩小到 1024 台以内"; return }
        let ports = parsedPorts()
        let range: [UInt32] = (0..<count).map { a + UInt32($0) }
        scanning = true

        // 第 1 步：ICMP Ping
        statusText = "第 1/3 步：Ping 探测在线主机…"
        let pingSet = await Task.detached(priority: .userInitiated) {
            HostProbe.icmpSweep(range, timeout: 1.3)
        }.value
        progress = 0.1

        // 第 2 步：UDP 端口不可达探测（找出禁 Ping 的主机）
        let rest = range.filter { !pingSet.contains($0) }
        statusText = "第 2/3 步：UDP 探测（针对不回 Ping 的 \(rest.count) 台）…"
        var udpSet = Set<UInt32>()
        if !rest.isEmpty {
            udpSet = await Task.detached(priority: .userInitiated) {
                HostProbe.udpSweep(rest, timeout: 1.0)
            }.value
        }
        progress = 0.2

        // 第 3 步：TCP 端口探测
        var openMap: [UInt32: Set<UInt16>] = [:]
        if !ports.isEmpty {
            let groupSize = 24
            var idx = 0
            while idx < count {
                let upper = min(idx + groupSize, count)
                let batch = Array(range[idx..<upper])
                let portList = ports
                let portNames = ports.map { String($0) }.joined(separator: ",")
                statusText = "第 3/3 步：探测端口 \(portNames)（\(idx + 1)-\(upper) / \(count)）…"
                await withTaskGroup(of: TCPProbeResult.self) { group in
                    for ipVal in batch {
                        let ipStr = IPMath.ipString(ipVal)
                        for p in portList {
                            group.addTask { await NetTool.probeTCP(host: ipStr, port: p, timeout: 0.75) }
                        }
                    }
                    for await r in group {
                        if r.open, let v = IPMath.parseIPv4(r.host) {
                            openMap[v, default: []].insert(r.port)
                        }
                    }
                }
                idx = upper
                progress = 0.2 + 0.8 * Double(idx) / Double(count)
                rebuildHosts(ping: pingSet, udp: udpSet, open: openMap)
            }
        }
        rebuildHosts(ping: pingSet, udp: udpSet, open: openMap)
        progress = 1
        statusText = "扫描完成"
        lastRecord = scanStore.add(
            startIP: startIP,
            endIP: endIP,
            portsText: portsText,
            hosts: hosts.map {
                ScanHostRecord(ip: $0.ip, ports: $0.ports, ping: $0.ping, udp: $0.udp, isSelf: $0.isSelf)
            }
        )
        scanning = false
    }
}

// MARK: - DNS 查询

struct DNSView: View {
    private static let types = ["A", "AAAA", "CNAME", "MX", "TXT", "NS", "SRV", "SOA", "CAA", "PTR", "HTTPS"]

    @State private var domain = ""
    @State private var type = "A"
    @State private var providerOption = "全部"
    @State private var loading = false
    @State private var results: [DNSQueryResult] = []
    @State private var errors: [String] = []

    private var providerOptions: [String] { ["全部"] + DNSProvider.allCases.map { $0.rawValue } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "域名", placeholder: "例如 baidu.com", text: $domain)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("记录类型").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                            Picker("记录类型", selection: $type) {
                                ForEach(Self.types, id: \.self) { Text($0) }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("DNS 服务器").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                            Picker("DNS 服务器", selection: $providerOption) {
                                ForEach(providerOptions, id: \.self) { Text($0) }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    ActionButton(title: loading ? "查询中…" : "开始查询", icon: "magnifyingglass", disabled: loading || domain.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Task { await run() }
                    }
                    if type == "PTR" {
                        Text("查 PTR 请填反向域名，例如 1.1.168.192.in-addr.arpa").font(.caption).foregroundStyle(.secondary)
                    }
                    if !errors.isEmpty { ErrorNote(text: errors.joined(separator: "\n")) }
                }
                .card()

                ForEach(results, id: \.provider) { r in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(r.provider).font(.headline)
                            Spacer()
                            Text("\(r.ms) ms").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            Text(NetTool.statusText(r.status))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(r.status == 0 ? Color.green : Color.red)
                            if r.ad {
                                Text("DNSSEC 已验证")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        if r.answers.isEmpty {
                            Text("没有返回解析记录").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            ForEach(r.answers) { a in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(a.type) · TTL \(a.ttl) · \(a.name)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(a.data)
                                        .font(.system(.footnote, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 4)
                                if a.id != r.answers.last?.id { Divider() }
                            }
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("DNS 查询")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor
    private func run() async {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !d.isEmpty else { return }
        loading = true
        results = []
        errors = []
        let providers: [DNSProvider]
        if providerOption == "全部" {
            providers = DNSProvider.allCases
        } else {
            providers = DNSProvider.allCases.filter { $0.rawValue == providerOption }
        }
        for p in providers {
            do {
                let r = try await NetTool.queryDNS(name: d, type: type, provider: p)
                results.append(r)
            } catch {
                errors.append("\(p.rawValue)：\(NetTool.describe(error))")
            }
        }
        loading = false
    }
}

// MARK: - HTTP 检测

struct HTTPCheckView: View {
    @State private var urlText = ""
    @State private var loading = false
    @State private var result: HTTPProbeResult? = nil
    @State private var errorText: String? = nil
    @State private var showHeaders = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "网址（可带端口）", placeholder: "例如 http://192.168.1.108:8000 或 https://baidu.com", text: $urlText)
                    ActionButton(title: loading ? "检测中…" : "开始检测", icon: "arrow.left.arrow.right", disabled: loading || urlText.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Task { await run() }
                    }
                    if let e = errorText { ErrorNote(text: e) }
                }
                .card()

                if let r = result {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("HTTP \(r.statusCode)")
                                .font(.system(.title2, design: .monospaced).weight(.bold))
                                .foregroundStyle(statusColor(r.statusCode))
                            Text(r.statusText)
                                .font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            CopyButton(value: "\(r.statusCode)")
                        }
                        Divider()
                        KVRow(k: "耗时", v: "\(r.timeMS) ms", mono: true)
                        KVRow(k: "响应大小", v: "\(r.byteCount) 字节", mono: true)
                        KVRow(k: "最终地址", v: r.finalURL, mono: true)
                        if r.finalURL != r.requestURL {
                            KVRow(k: "原地址", v: r.requestURL, mono: true)
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("响应头（\(r.headers.count)）").font(.headline)
                            Spacer()
                            Button(showHeaders ? "收起" : "展开") { showHeaders.toggle() }
                                .font(.caption)
                        }
                        if showHeaders {
                            ForEach(Array(r.headers.enumerated()), id: \.offset) { _, h in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.0).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(h.1).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Divider()
                            }
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("HTTP 检测")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusColor(_ code: Int) -> Color {
        if code >= 200 && code < 400 { return .green }
        if code >= 400 && code < 500 { return .orange }
        if code >= 500 { return .red }
        return .secondary
    }

    @MainActor
    private func run() async {
        errorText = nil
        result = nil
        loading = true
        do {
            result = try await NetTool.probeHTTP(urlText)
        } catch {
            errorText = NetTool.describe(error)
        }
        loading = false
    }
}

// MARK: - 网站可用性

struct SiteCheckResult: Identifiable {
    let id = UUID()
    let order: Int
    let name: String
    let ok: Bool
    let detail: String
    let ms: Int?
}

struct AvailabilityView: View {
    private static let sites: [(String, String)] = [
        ("百度", "https://www.baidu.com"),
        ("淘宝", "https://www.taobao.com"),
        ("腾讯", "https://www.qq.com"),
        ("抖音", "https://www.douyin.com"),
        ("阿里云", "https://www.aliyun.com"),
        ("Google", "https://www.google.com"),
        ("GitHub", "https://github.com"),
        ("YouTube", "https://www.youtube.com"),
        ("ChatGPT", "https://chatgpt.com"),
        ("X", "https://x.com")
    ]

    @State private var running = false
    @State private var results: [SiteCheckResult] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("同时测试 \(Self.sites.count) 个常用网站，判断当前网络能不能访问它们。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ActionButton(title: running ? "测试中…" : "开始测试", icon: "checkmark.circle", disabled: running) {
                        Task { await run() }
                    }
                }
                .card()

                if !results.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(results) { r in
                            HStack(spacing: 10) {
                                Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(r.ok ? Color.green : Color.red)
                                Text(r.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    if let ms = r.ms {
                                        Text("\(ms) ms").font(.system(.caption, design: .monospaced))
                                    }
                                    Text(r.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .padding(.vertical, 9)
                            if r.id != results.last?.id { Divider() }
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("网站可用性")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func testOne(_ site: (String, String), order: Int) async -> SiteCheckResult {
        guard let url = URL(string: site.1) else {
            return SiteCheckResult(order: order, name: site.0, ok: false, detail: "地址错误", ms: nil)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        let start = Date()
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return SiteCheckResult(order: order, name: site.0, ok: code > 0 && code < 500, detail: "HTTP \(code)", ms: ms)
        } catch {
            return SiteCheckResult(order: order, name: site.0, ok: false, detail: NetTool.describe(error), ms: nil)
        }
    }

    @MainActor
    private func run() async {
        running = true
        results = []
        let sites = Self.sites
        var collected: [SiteCheckResult] = []
        await withTaskGroup(of: SiteCheckResult.self) { group in
            for (i, s) in sites.enumerated() {
                group.addTask { await Self.testOne(s, order: i) }
            }
            for await r in group { collected.append(r) }
        }
        results = collected.sorted { $0.order < $1.order }
        running = false
    }
}

// MARK: - RDAP / Whois

struct RDAPView: View {
    @State private var query = ""
    @State private var loading = false
    @State private var info: RDAPInfo? = nil
    @State private var errorText: String? = nil
    @State private var showRaw = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "域名或 IP", placeholder: "例如 baidu.com 或 114.114.114.114", text: $query)
                    ActionButton(title: loading ? "查询中…" : "开始查询", icon: "doc.text", disabled: loading || query.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Task { await run() }
                    }
                    if let e = errorText { ErrorNote(text: e) }
                    Text("数据来自 RDAP（Whois 的现代替代），域名需为已注册的域名。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .card()

                if let info = info {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(info.rows.enumerated()), id: \.offset) { _, row in
                            KVRow(k: row.0, v: row.1, mono: true)
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            showRaw.toggle()
                        } label: {
                            HStack {
                                Text("原始 JSON").font(.headline)
                                Spacer()
                                Image(systemName: showRaw ? "chevron.up" : "chevron.down").font(.caption)
                            }
                        }
                        .buttonStyle(.plain)
                        if showRaw {
                            Text(info.raw)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("Whois 查询")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor
    private func run() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        loading = true
        errorText = nil
        info = nil
        do {
            info = try await NetTool.rdapLookup(q)
        } catch {
            errorText = NetTool.describe(error)
        }
        loading = false
    }
}