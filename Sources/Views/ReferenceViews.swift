import SwiftUI

// MARK: - 速查首页

struct ReferenceHomeView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("速查手册") {
                    NavigationLink(destination: PortsRefView()) {
                        refRow("常用端口速查", "监控 / 网络 / 无线 / 数据库 / 邮件", "list.bullet.rectangle", AppTheme.accent)
                    }
                    NavigationLink(destination: WifiChannelRefView()) {
                        refRow("WiFi 信道表", "2.4G / 5G 信道与频率、DFS 说明", "wifi", AppTheme.teal)
                    }
                    NavigationLink(destination: MaskRefView()) {
                        refRow("子网掩码对照表", "/8 – /32 掩码、反掩码、主机数", "tablecells", AppTheme.orange)
                    }
                    NavigationLink(destination: IPRangesRefView()) {
                        refRow("私有 / 保留地址段", "RFC1918、CGNAT、回环、IPv6 特殊地址", "number", AppTheme.purple)
                    }
                    NavigationLink(destination: DHCPOptionsView()) {
                        refRow("常用 DHCP 选项", "43 / 60 / 66 / 67 / 82 / 121…", "slider.horizontal.3", AppTheme.red)
                    }
                }
                Section {
                    Text("速查内容为常见默认值，实际以设备型号和现场配置为准。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("速查")
        }
    }

    private func refRow(_ title: String, _ sub: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.16)).frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 常用端口速查

struct PortEntry: Identifiable {
    let id = UUID()
    let port: String
    let proto: String
    let name: String
    let note: String
}

enum PortData {
    static let groups: [(String, [PortEntry])] = [
        ("监控 / 安防", [
            PortEntry(port: "554", proto: "TCP", name: "RTSP 视频流", note: "摄像头 / NVR 的视频取流端口（海康、大华等通用）"),
            PortEntry(port: "80", proto: "TCP", name: "HTTP 管理页", note: "摄像头、NVR、路由器的网页管理地址"),
            PortEntry(port: "443", proto: "TCP", name: "HTTPS 管理页", note: "加密网页管理；设备自签证书浏览器会提示不安全"),
            PortEntry(port: "8000", proto: "TCP", name: "海康设备服务端口", note: "海康威视摄像机 / NVR 常见端口（具体型号以实际为准）"),
            PortEntry(port: "37777", proto: "TCP", name: "大华私有协议", note: "大华摄像机 / NVR / 平台接入常见端口"),
            PortEntry(port: "34567", proto: "TCP", name: "部分 DVR / NVR", note: "XMeye 等方案常见默认端口，不同厂商有差异"),
            PortEntry(port: "3702", proto: "UDP", name: "ONVIF 设备发现", note: "WS-Discovery 组播发现，ONVIF 工具搜索设备会用到")
        ]),
        ("网络基础", [
            PortEntry(port: "53", proto: "TCP/UDP", name: "DNS", note: "域名解析"),
            PortEntry(port: "853", proto: "TCP", name: "DNS over TLS", note: "加密 DNS（DoT）"),
            PortEntry(port: "67", proto: "UDP", name: "DHCP 服务端", note: "路由器 / 三层交换机分配 IP 地址"),
            PortEntry(port: "68", proto: "UDP", name: "DHCP 客户端", note: "终端获取 IP 地址"),
            PortEntry(port: "69", proto: "UDP", name: "TFTP", note: "设备升级固件、读取配置文件时常用"),
            PortEntry(port: "123", proto: "UDP", name: "NTP", note: "时间同步（录像机时间准不准看它）"),
            PortEntry(port: "161", proto: "UDP", name: "SNMP", note: "设备状态监控、流量查询（需要团体名）"),
            PortEntry(port: "162", proto: "UDP", name: "SNMP Trap", note: "设备告警主动上报"),
            PortEntry(port: "179", proto: "TCP", name: "BGP", note: "路由器之间交换路由"),
            PortEntry(port: "22", proto: "TCP", name: "SSH", note: "加密远程管理 / 调试"),
            PortEntry(port: "23", proto: "TCP", name: "Telnet", note: "明文远程管理（老旧设备）"),
            PortEntry(port: "445", proto: "TCP", name: "SMB", note: "Windows 文件共享；不要暴露到公网"),
            PortEntry(port: "139", proto: "TCP", name: "NetBIOS", note: "旧版 Windows 网络邻居"),
            PortEntry(port: "3389", proto: "TCP", name: "RDP", note: "Windows 远程桌面"),
            PortEntry(port: "1883", proto: "TCP", name: "MQTT", note: "物联网设备常用消息协议"),
            PortEntry(port: "8883", proto: "TCP", name: "MQTT over TLS", note: "MQTT 加密版"),
            PortEntry(port: "5353", proto: "UDP", name: "mDNS", note: "Bonjour / 局域网服务发现"),
            PortEntry(port: "1900", proto: "UDP", name: "SSDP / UPnP", note: "UPnP 设备发现")
        ]),
        ("无线 / 认证", [
            PortEntry(port: "5246", proto: "UDP", name: "CAPWAP 控制", note: "AC 与 AP 之间的管理隧道"),
            PortEntry(port: "5247", proto: "UDP", name: "CAPWAP 数据", note: "AC 与 AP 之间的数据隧道"),
            PortEntry(port: "1812", proto: "UDP", name: "RADIUS 认证", note: "802.1X 认证、上网认证"),
            PortEntry(port: "1813", proto: "UDP", name: "RADIUS 计费", note: "上网计费 / 审计"),
            PortEntry(port: "3799", proto: "UDP", name: "RADIUS 强制下线", note: "CoA / DM，动态授权与踢下线"),
            PortEntry(port: "8080", proto: "TCP", name: "备用 HTTP", note: "Web 管理页、代理、面板常见端口"),
            PortEntry(port: "8443", proto: "TCP", name: "备用 HTTPS", note: "Web 管理页常见加密端口")
        ]),
        ("数据库 / 远程", [
            PortEntry(port: "3306", proto: "TCP", name: "MySQL", note: "MySQL / MariaDB"),
            PortEntry(port: "6379", proto: "TCP", name: "Redis", note: "缓存数据库"),
            PortEntry(port: "5432", proto: "TCP", name: "PostgreSQL", note: "PostgreSQL 数据库"),
            PortEntry(port: "1433", proto: "TCP", name: "SQL Server", note: "Microsoft SQL Server"),
            PortEntry(port: "27017", proto: "TCP", name: "MongoDB", note: "MongoDB 数据库"),
            PortEntry(port: "1521", proto: "TCP", name: "Oracle", note: "Oracle 数据库监听"),
            PortEntry(port: "5900", proto: "TCP", name: "VNC", note: "远程桌面（VNC）")
        ]),
        ("邮件 / 文件", [
            PortEntry(port: "21", proto: "TCP", name: "FTP 控制", note: "FTP 登录与命令通道"),
            PortEntry(port: "20", proto: "TCP", name: "FTP 数据", note: "FTP 主动模式数据通道"),
            PortEntry(port: "25", proto: "TCP", name: "SMTP", note: "邮件发送"),
            PortEntry(port: "465", proto: "TCP", name: "SMTPS", note: "SMTP 加密"),
            PortEntry(port: "587", proto: "TCP", name: "SMTP 提交", note: "邮件客户端发信"),
            PortEntry(port: "110", proto: "TCP", name: "POP3", note: "收邮件（旧）"),
            PortEntry(port: "143", proto: "TCP", name: "IMAP", note: "收邮件"),
            PortEntry(port: "993", proto: "TCP", name: "IMAPS", note: "IMAP 加密"),
            PortEntry(port: "995", proto: "TCP", name: "POP3S", note: "POP3 加密")
        ])
    ]
}

struct PortsRefView: View {
    @State private var query = ""

    private var filtered: [(String, [PortEntry])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return PortData.groups }
        return PortData.groups.compactMap { g in
            let items = g.1.filter { $0.port.contains(q) || $0.name.lowercased().contains(q) || $0.note.lowercased().contains(q) || $0.proto.lowercased().contains(q) }
            return items.isEmpty ? nil : (g.0, items)
        }
    }

    var body: some View {
        List {
            ForEach(Array(filtered.enumerated()), id: \.offset) { _, group in
                Section(group.0) {
                    ForEach(group.1) { e in
                        HStack(alignment: .top, spacing: 12) {
                            Text(e.port)
                                .font(.system(.body, design: .monospaced).weight(.bold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 54, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(e.name).font(.subheadline.weight(.semibold))
                                    Text(e.proto)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                                        .foregroundStyle(.secondary)
                                }
                                Text(e.note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("常用端口速查")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索端口 / 名称，如 554、大华、DNS")
    }
}

// MARK: - WiFi 信道表

struct WifiChannelRefView: View {
    var body: some View {
        List {
            Section {
                Text("2.4G 只有 1 / 6 / 11 三个互不重叠信道，多 AP 请错开使用；20MHz 频宽更稳。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(1...13, id: \.self) { ch in
                    HStack {
                        Text("信道 \(ch)").font(.subheadline.weight(.semibold)).frame(width: 70, alignment: .leading)
                        Text("\(2407 + 5 * ch) MHz").font(.system(.subheadline, design: .monospaced))
                        Spacer()
                        Text((ch == 1 || ch == 6 || ch == 11) ? "推荐 · 互不重叠" : "与相邻信道重叠")
                            .font(.caption)
                            .foregroundStyle((ch == 1 || ch == 6 || ch == 11) ? Color.green : Color.secondary)
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                Text("2.4 GHz（国内 1–13 信道）")
            }

            Section {
                Text("5G 常用非 DFS 信道：36 / 40 / 44 / 48（5.2G）和 149 / 153 / 157 / 161 / 165（5.8G）；52–64、100–144 通常为 DFS 信道，是否可用取决于设备与地区。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(Self.ch5, id: \.self) { ch in
                    HStack {
                        Text("信道 \(ch)").font(.subheadline.weight(.semibold)).frame(width: 70, alignment: .leading)
                        Text("\(5000 + 5 * ch) MHz").font(.system(.subheadline, design: .monospaced))
                        Spacer()
                        Text(isDFS(ch) ? "DFS" : "常用")
                            .font(.caption)
                            .foregroundStyle(isDFS(ch) ? Color.orange : Color.green)
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                Text("5 GHz")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("WiFi 信道表")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let ch5 = [36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144, 149, 153, 157, 161, 165]

    private func isDFS(_ ch: Int) -> Bool {
        (52...64).contains(ch) || (100...144).contains(ch)
    }
}

// MARK: - 子网掩码对照表

struct MaskRefView: View {
    var body: some View {
        List {
            Section {
                ForEach(8...32, id: \.self) { p in
                    let m = IPMath.mask(prefix: p)
                    let wildcard = ~m
                    HStack(alignment: .center, spacing: 10) {
                        Text("/\(p)")
                            .font(.system(.subheadline, design: .monospaced).weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 40, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(IPMath.ipString(m)).font(.system(.subheadline, design: .monospaced))
                            Text("反掩码 \(IPMath.ipString(wildcard))").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(IPMath.hostCount(prefix: p)) 台")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                Text("IPv4 前缀 / 掩码 / 可用主机数")
            } footer: {
                Text("“可用主机数”已扣除网络地址和广播地址（/31、/32 除外）。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("子网掩码对照表")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 私有 / 保留地址段

struct IPRangesRefView: View {
    private static let v4: [(String, String, String)] = [
        ("10.0.0.0/8", "10.0.0.0 – 10.255.255.255", "私有地址（A 类），常见于大型内网"),
        ("172.16.0.0/12", "172.16.0.0 – 172.31.255.255", "私有地址（B 类），常见于监控专网 / 企业网"),
        ("192.168.0.0/16", "192.168.0.0 – 192.168.255.255", "私有地址（C 类），家用路由器与小型监控最常见"),
        ("100.64.0.0/10", "100.64.0.0 – 100.127.255.255", "运营商级 NAT（CGNAT），大内网宽带可能拿到"),
        ("127.0.0.0/8", "127.0.0.0 – 127.255.255.255", "回环地址，127.0.0.1 就是本机"),
        ("169.254.0.0/16", "169.254.0.0 – 169.254.255.255", "链路本地（APIPA）：设备没拿到 DHCP 时会自动使用"),
        ("0.0.0.0/8", "0.0.0.0 – 0.255.255.255", "本网络保留"),
        ("224.0.0.0/4", "224.0.0.0 – 239.255.255.255", "组播地址"),
        ("240.0.0.0/4", "240.0.0.0 – 255.255.255.254", "保留地址"),
        ("255.255.255.255/32", "255.255.255.255", "受限广播地址")
    ]
    private static let v6: [(String, String)] = [
        ("::1/128", "IPv6 回环地址（相当于 127.0.0.1）"),
        ("fc00::/7", "唯一本地地址（ULA），常用 fd00::/8 作为内网网段"),
        ("fe80::/10", "链路本地地址，网卡自动生成，只在同一链路有效"),
        ("ff00::/8", "IPv6 组播地址"),
        ("2001:db8::/32", "文档示例专用地址，不会在公网出现")
    ]

    var body: some View {
        List {
            Section("IPv4 私有 / 保留地址段") {
                ForEach(Array(Self.v4.enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.0).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(AppTheme.accent).textSelection(.enabled)
                        Text(r.1).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        Text(r.2).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            Section("IPv6 特殊地址") {
                ForEach(Array(Self.v6.enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.0).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(AppTheme.teal).textSelection(.enabled)
                        Text(r.1).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("私有 / 保留地址段")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - DHCP 选项速查

struct DHCPOptionsView: View {
    private static let items: [(String, String, String)] = [
        ("1", "子网掩码", "Subnet Mask"),
        ("3", "默认网关", "Router"),
        ("6", "DNS 服务器", "Domain Name Server"),
        ("12", "客户端主机名", "Host Name"),
        ("15", "域名后缀", "Domain Name"),
        ("28", "广播地址", "Broadcast Address"),
        ("43", "厂商特定信息", "Vendor-Specific Information，常见于 AP 通过 DHCP 发现 AC"),
        ("50", "请求的 IP 地址", "Requested IP Address"),
        ("51", "IP 租期", "IP Address Lease Time（秒）"),
        ("53", "DHCP 消息类型", "Discover / Offer / Request / ACK 等"),
        ("54", "DHCP 服务器标识", "Server Identifier"),
        ("55", "参数请求列表", "Parameter Request List"),
        ("60", "厂商类别标识", "Vendor Class Identifier，如 PXE 客户端标识"),
        ("61", "客户端标识", "Client Identifier（常用 MAC）"),
        ("66", "TFTP 服务器名", "Boot Server Host Name（PXE）"),
        ("67", "启动文件名", "Bootfile Name（PXE）"),
        ("82", "中继代理信息", "Relay Agent Information，二层/三层中继使用"),
        ("119", "域名搜索列表", "Domain Search List"),
        ("121", "无类静态路由", "Classless Static Route，下发指定网段路由"),
        ("150", "TFTP 服务器地址", "TFTP Server Address（PXE）")
    ]

    var body: some View {
        List {
            Section {
                ForEach(Array(Self.items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(it.0)")
                            .font(.system(.subheadline, design: .monospaced).weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 40, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.1).font(.subheadline.weight(.semibold))
                            Text(it.2).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                Text("常见 DHCP Option 编号")
            } footer: {
                Text("Option 43 的具体内容由厂商定义（如子选项 TLV），不同 AP/AC 品牌格式不同。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("常用 DHCP 选项")
        .navigationBarTitleDisplayMode(.inline)
    }
}