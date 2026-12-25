import SwiftUI

@main
struct RuoDianToolboxApp: App {
    /// 仅用于自动化截图：启动参数 -screen <key> 时直达对应页面，正常启动不受影响
    private let debugScreen: String? = {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-screen"), i + 1 < args.count {
            return args[i + 1]
        }
        return nil
    }()

    var body: some Scene {
        WindowGroup {
            if let key = debugScreen {
                DebugLaunchView(key: key)
            } else {
                RootTabView()
            }
        }
    }
}

func debugLaunchArg(_ name: String) -> String? {
    let args = ProcessInfo.processInfo.arguments
    if let i = args.firstIndex(of: name), i + 1 < args.count {
        return args[i + 1]
    }
    return nil
}

struct DebugLaunchView: View {
    let key: String

    @ViewBuilder
    var body: some View {
        switch key {
        case "home":
            RootTabView()
        case "refhome":
            ReferenceHomeView()
        case "about":
            AboutView()
        case "myip":
            NavigationStack { MyIPView() }
        case "portcheck":
            NavigationStack { PortCheckView() }
        case "lanscan":
            NavigationStack { LanScanView() }
        case "scanhistory":
            ScanHistoryView(demo: true)
        case "scanrecord":
            NavigationStack { ScanRecordDetailView(record: .demo, previousRecord: .demoOld, otherRecords: [.demoOld]) }
        case "scancompare":
            NavigationStack { ScanCompareView(current: .demo, previous: .demoOld) }
        case "camerafind":
            NavigationStack { CameraDiscoveryView() }
        case "rtsptest":
            NavigationStack { RtspTesterView() }
        case "plate":
            NavigationStack { PlateRecognizerView() }
        case "plategate":
            NavigationStack { PlateGateScanView() }
        case "plategateweb":
            let rawURL = debugLaunchArg("-pgurl") ?? "http://127.0.0.1:18080/"
            let comps = URLComponents(string: rawURL)
            let h = comps?.host ?? "127.0.0.1"
            let rawPort = comps?.port ?? (comps?.scheme == "https" ? 443 : 80)
            let p = UInt16(clamping: rawPort)
            let vendorKey = debugLaunchArg("-pgvendor") ?? "vz"
            let path = comps?.path
            DeviceWebView(host: h, ports: [p], vendor: PlateGateVendors.displayName(for: vendorKey), model: nil, source: "车牌道闸扫描", plateVendorKey: vendorKey, autoTryDefaults: true, preferredPath: (path == "/" || path == "") ? nil : path)
        case "rtsplive":
            let argURL = debugLaunchArg("-rtspurl") ?? "rtsp://192.168.1.64:554/Streaming/Channels/101"
            let host = URLComponents(string: argURL)?.host ?? ""
            let saved = debugLaunchArg("-rtspvault") != nil ? CameraCredentialVault.shared.camera(ip: host) : nil
            let url = saved?.rtspURL ?? argURL
            NavigationStack {
                RtspPlayerView(initialURL: url,
                               username: debugLaunchArg("-rtspuser") ?? saved?.username ?? (debugLaunchArg("-rtspurl") != nil ? "admin" : ""),
                               password: debugLaunchArg("-rtsppass") ?? saved?.password ?? "",
                               prefillName: debugLaunchArg("-rtspurl") != nil ? (saved != nil ? "密码库记忆回放测试" : "模拟摄像头测试流") : nil,
                               vendor: debugLaunchArg("-rtspvendor") ?? saved?.vendor,
                               model: debugLaunchArg("-rtspmodel") ?? saved?.model,
                               source: debugLaunchArg("-rtspsource") ?? saved?.source ?? "",
                               autoStart: debugLaunchArg("-rtspurl") != nil || saved != nil,
                               deviceIP: host.isEmpty ? nil : host,
                               deviceMAC: saved?.mac)
            }
        case "snapshot":
            let rawPort = UInt16(debugLaunchArg("-snapport") ?? "80") ?? 80
            let prefill = SnapshotPrefill(
                ip: debugLaunchArg("-snapip") ?? "192.168.3.103",
                port: rawPort,
                username: debugLaunchArg("-snapuser") ?? "admin",
                password: debugLaunchArg("-snappass") ?? "",
                vendor: debugLaunchArg("-snapvendor"),
                model: debugLaunchArg("-snapmodel"),
                source: debugLaunchArg("-snapsource") ?? "HTTP 快照测试",
                autoStart: debugLaunchArg("-snapauto") != nil,
                originNote: debugLaunchArg("-snapmodel").map { "模拟摄像头 \($0)" }
            )
            NavigationStack {
                SnapshotView(prefill: prefill, autoStart: debugLaunchArg("-snapauto") != nil)
            }
        case "credvault":
            NavigationStack { CredentialLibraryView() }
        case "dns":
            NavigationStack { DNSView() }
        case "httpcheck":
            NavigationStack { HTTPCheckView() }
        case "availability":
            NavigationStack { AvailabilityView() }
        case "rdap":
            NavigationStack { RDAPView() }
        case "subnet":
            NavigationStack { SubnetCalcView() }
        case "vlsm":
            NavigationStack { VLSMView() }
        case "rangecidr":
            NavigationStack { RangeCIDRView() }
        case "ipconvert":
            NavigationStack { IPConvertView() }
        case "mac":
            NavigationStack { MacView() }
        case "storage":
            NavigationStack { StorageCalcView() }
        case "poe":
            NavigationStack { PoEView() }
        case "codec":
            NavigationStack { CodecView() }
        case "wifiqr":
            NavigationStack { WifiQRView() }
        case "ref-ports":
            NavigationStack { PortsRefView() }
        case "ref-wifi":
            NavigationStack { WifiChannelRefView() }
        case "ref-mask":
            NavigationStack { MaskRefView() }
        case "ref-ipranges":
            NavigationStack { IPRangesRefView() }
        case "ref-dhcp":
            NavigationStack { DHCPOptionsView() }
        default:
            RootTabView()
        }
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("工具箱", systemImage: "square.grid.2x2.fill") }
            ReferenceHomeView()
                .tabItem { Label("速查", systemImage: "book.fill") }
            AboutView()
                .tabItem { Label("关于", systemImage: "info.circle.fill") }
        }
        .tint(AppTheme.accent)
    }
}

enum ToolRoute: Hashable {
    case myIP, portCheck, lanScan, cameraFind, rtspTest, rtspLive, snapshot, credentialVault, plate, plateGate, dns, httpCheck, availability, rdap
    case subnet, vlsm, rangeCIDR, ipConvert, mac, storage, poe, codec, wifiQR
}

struct ToolItem: Identifiable {
    let id = UUID()
    let route: ToolRoute
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let keywords: String
}

struct ToolGroup: Identifiable {
    let id = UUID()
    let title: String
    let items: [ToolItem]
}

enum ToolCatalog {
    static let groups: [ToolGroup] = [
        ToolGroup(title: "网络诊断", items: [
            ToolItem(route: .myIP, title: "我的 IP", subtitle: "公网 IP、归属地、运营商", icon: "location.circle.fill", color: AppTheme.accent, keywords: "ip 查询 归属地 运营商 本机"),
            ToolItem(route: .portCheck, title: "端口检测", subtitle: "测摄像头/NVR/服务器端口通不通", icon: "lock.open.fill", color: AppTheme.teal, keywords: "端口 tcp 554 8000 37777 通不通"),
            ToolItem(route: .lanScan, title: "局域网扫描", subtitle: "找网内在线设备与开放端口", icon: "magnifyingglass.circle.fill", color: AppTheme.orange, keywords: "局域网 扫描 在线设备 摄像机 摄像头"),
            ToolItem(route: .cameraFind, title: "摄像头识别", subtitle: "ONVIF / 海康SADP / 大华 找摄像头", icon: "video.fill", color: AppTheme.red, keywords: "摄像头 摄像机 监控 onvif sadp 海康 大华 nvr 录像机 型号 mac 端口 识别"),
            ToolItem(route: .rtspTest, title: "RTSP 测试", subtitle: "测摄像头取流地址、账号与编码", icon: "play.rectangle.fill", color: AppTheme.purple, keywords: "rtsp 取流 测试 视频 海康 大华 编码 sdp h264 h265 地址"),
            ToolItem(route: .rtspLive, title: "实时画面", subtitle: "直连摄像头 RTSP 看监控画面", icon: "play.tv.fill", color: AppTheme.red, keywords: "rtsp 实时 画面 预览 播放 看画面 摄像头 监控 直播 h264 h265 海康 大华"),
            ToolItem(route: .snapshot, title: "HTTP 快照", subtitle: "抓单帧截图，RTSP 不通时兜底", icon: "camera.fill", color: AppTheme.teal, keywords: "http 快照 抓拍 截图 snapshot 单帧 图片 摄像头 监控 萤石 海康 大华 水星 554 兜底"),
            ToolItem(route: .dns, title: "DNS 查询", subtitle: "多公共 DNS 对比解析记录", icon: "globe", color: AppTheme.purple, keywords: "dns a aaaa mx txt cname 解析 传播"),
            ToolItem(route: .httpCheck, title: "HTTP 检测", subtitle: "状态码、耗时、响应头", icon: "arrow.left.arrow.right.circle.fill", color: AppTheme.accent, keywords: "http 网页 状态码 响应头 证书"),
            ToolItem(route: .availability, title: "网站可用性", subtitle: "常用网站一键连通性测试", icon: "checkmark.circle.fill", color: AppTheme.teal, keywords: "可用性 连通 测试 网站"),
            ToolItem(route: .rdap, title: "Whois 查询", subtitle: "域名 / IP 注册信息（RDAP）", icon: "doc.text.fill", color: AppTheme.purple, keywords: "whois rdap 域名 注册")
        ]),
        ToolGroup(title: "车牌与停车", items: [
            ToolItem(route: .plate, title: "车牌识别", subtitle: "拍照/相册识车牌，校验类型、存记录", icon: "car.fill", color: AppTheme.orange, keywords: "车牌 车牌识别 蓝牌 黄牌 绿牌 新能源 停车 道闸 车辆 ocr 拍照 相册 校验 记录"),
            ToolItem(route: .plateGate, title: "车牌道闸识别", subtitle: "扫局域网车牌相机/道闸，认厂家试默认账号", icon: "car.2.fill", color: AppTheme.red, keywords: "车牌 道闸 停车 车牌识别 一体机 相机 车牌相机 臻识 华夏 华夏智信 芊熠 信路通 中控 中控智慧 海康 大华 科拓 捷顺 默认账号 默认密码 扫描 后台 登录 局域网 停车管理")
        ]),
        ToolGroup(title: "计算工具", items: [
            ToolItem(route: .subnet, title: "子网计算器", subtitle: "IPv4 / IPv6 网段、掩码、主机数", icon: "number.circle.fill", color: AppTheme.accent, keywords: "子网 掩码 cidr ipv4 ipv6 计算"),
            ToolItem(route: .vlsm, title: "VLSM 划分", subtitle: "按主机数自动切分子网", icon: "square.split.2x2.fill", color: AppTheme.teal, keywords: "vlsm 子网划分 网段 规划"),
            ToolItem(route: .rangeCIDR, title: "IP 范围 ↔ CIDR", subtitle: "范围转 CIDR、CIDR 合并", icon: "arrow.left.arrow.right", color: AppTheme.orange, keywords: "cidr 范围 合并 聚合 汇总"),
            ToolItem(route: .ipConvert, title: "IP 转换", subtitle: "点分十进制 ↔ 整数 / 十六进制", icon: "arrow.triangle.2.circlepath", color: AppTheme.purple, keywords: "ip 转换 整数 十六进制 二进制 ipv6"),
            ToolItem(route: .mac, title: "MAC 查询", subtitle: "厂商识别、格式转换、EUI-64", icon: "dot.radiowaves.left.and.right", color: AppTheme.accent, keywords: "mac oui 厂商 地址 转换"),
            ToolItem(route: .storage, title: "监控存储计算", subtitle: "按码率/路数/天数算硬盘容量", icon: "externaldrive.fill", color: AppTheme.orange, keywords: "监控 存储 硬盘 容量 码率 录像 计算"),
            ToolItem(route: .poe, title: "PoE 功率计算", subtitle: "摄像头+AP 功耗与交换机预算", icon: "bolt.fill", color: AppTheme.teal, keywords: "poe 功率 交换机 功耗 计算")
        ]),
        ToolGroup(title: "现场助手", items: [
            ToolItem(route: .credentialVault, title: "摄像头密码库", subtitle: "已记密码与品牌成功率，可删可清空", icon: "key.fill", color: AppTheme.green, keywords: "摄像头 密码 密码库 记住 账号 成功率 优先 萤石 海康 大华 水星 乐橙 宇视"),
            ToolItem(route: .wifiQR, title: "WiFi 二维码", subtitle: "生成扫码连 Wi-Fi 的二维码", icon: "qrcode", color: AppTheme.accent, keywords: "wifi 二维码 qr ssid 密码"),
            ToolItem(route: .codec, title: "编码转换", subtitle: "Base64 / URL / HEX / 时间戳 / JWT", icon: "curlybraces", color: AppTheme.purple, keywords: "base64 url hex 编码 解码 时间戳 json jwt")
        ])
    ]
}

struct HomeView: View {
    @State private var query: String = ""

    private var filteredGroups: [ToolGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return ToolCatalog.groups }
        return ToolCatalog.groups.compactMap { g in
            let items = g.items.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) || $0.keywords.lowercased().contains(q) }
            return items.isEmpty ? nil : ToolGroup(title: g.title, items: items)
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard

                    ForEach(filteredGroups) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: group.title)
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(group.items) { item in
                                    NavigationLink(value: item.route) {
                                        ToolCard(item: item)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Text("全部计算在本机完成；网络探测只发起主动连接，不会修改任何设备设置。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(AppTheme.pageBG)
            .navigationTitle("弱电工具箱")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索工具（如 子网、端口、存储）")
            .navigationDestination(for: ToolRoute.self) { route in
                destination(for: route)
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: "wifi")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("弱电工具箱")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("监控 · WiFi · 网络的随身百宝箱")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
            }
            if let wifi = NetInfo.wifiLocal() {
                Text("当前 \(wifi.friendlyName)：\(wifi.ip)\(wifi.prefix.map { "/\($0)" } ?? "")")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .textSelection(.enabled)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.05, green: 0.25, blue: 0.55), AppTheme.accent],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    @ViewBuilder
    private func destination(for route: ToolRoute) -> some View {
        switch route {
        case .myIP: MyIPView()
        case .portCheck: PortCheckView()
        case .lanScan: LanScanView()
        case .cameraFind: CameraDiscoveryView()
        case .rtspTest: RtspTesterView()
        case .rtspLive: RtspPlayerView(initialURL: "rtsp://192.168.1.64:554/Streaming/Channels/101", username: "admin", autoStart: false)
        case .snapshot: SnapshotView()
        case .credentialVault: CredentialLibraryView()
        case .plate: PlateRecognizerView()
        case .plateGate: PlateGateScanView()
        case .dns: DNSView()
        case .httpCheck: HTTPCheckView()
        case .availability: AvailabilityView()
        case .rdap: RDAPView()
        case .subnet: SubnetCalcView()
        case .vlsm: VLSMView()
        case .rangeCIDR: RangeCIDRView()
        case .ipConvert: IPConvertView()
        case .mac: MacView()
        case .storage: StorageCalcView()
        case .poe: PoEView()
        case .codec: CodecView()
        case .wifiQR: WifiQRView()
        }
    }
}

struct ToolCard: View {
    let item: ToolItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(item.color.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: item.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(item.color)
            }
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(item.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}