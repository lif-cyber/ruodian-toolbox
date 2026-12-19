import SwiftUI

// MARK: - 子网计算器

struct SubnetCalcView: View {
    @State private var mode = 0
    @State private var input4 = "192.168.1.10/24"
    @State private var input6 = "2001:db8::1/64"

    private struct IPv4Info {
        let ip: UInt32
        let prefix: Int
        let network: UInt32
        let broadcast: UInt32
        let mask: UInt32
        let wildcard: UInt32
        let rangeStart: UInt32
        let rangeEnd: UInt32
        let hosts: UInt64
        let total: UInt64
    }

    private func parse4(_ text: String) -> IPv4Info? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = t.split(separator: "/")
        guard parts.count <= 2,
              let ip = IPMath.parseIPv4(String(parts[0])) else { return nil }
        let prefix: Int
        if parts.count == 2 {
            guard let p = Int(parts[1]), (0...32).contains(p) else { return nil }
            prefix = p
        } else {
            prefix = 24
        }
        let m = IPMath.mask(prefix: prefix)
        let net = ip & m
        let bc = IPMath.broadcast(network: net, prefix: prefix)
        let range = IPMath.usableRange(network: net, prefix: prefix) ?? (net, bc)
        let total: UInt64 = prefix == 0 ? (UInt64(1) << 32) : (UInt64(1) << UInt64(32 - prefix))
        return IPv4Info(ip: ip, prefix: prefix, network: net, broadcast: bc, mask: m, wildcard: ~m, rangeStart: range.0, rangeEnd: range.1, hosts: IPMath.hostCount(prefix: prefix), total: total)
    }

    private func binaryString(_ v: UInt32) -> String {
        var out = ""
        for i in stride(from: 31, through: 0, by: -1) {
            out.append(((v >> UInt32(i)) & 1) == 1 ? "1" : "0")
            if i % 8 == 0 && i != 0 { out.append(".") }
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("协议", selection: $mode) {
                        Text("IPv4").tag(0)
                        Text("IPv6").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if mode == 0 {
                        InputField(title: "IP / 前缀（省略前缀默认 /24）", placeholder: "192.168.1.10/24", text: $input4, keyboard: .numbersAndPunctuation)
                    } else {
                        InputField(title: "IPv6 地址 / 前缀", placeholder: "2001:db8::1/64", text: $input6)
                    }
                }
                .card()

                if mode == 0 {
                    if let info = parse4(input4) {
                        VStack(alignment: .leading, spacing: 8) {
                            KVRow(k: "输入 IP", v: IPMath.ipString(info.ip), mono: true)
                            KVRow(k: "前缀长度", v: "/\(info.prefix)", mono: true)
                            Divider()
                            KVRow(k: "网络地址", v: IPMath.ipString(info.network), mono: true)
                            KVRow(k: "广播地址", v: IPMath.ipString(info.broadcast), mono: true)
                            KVRow(k: "子网掩码", v: IPMath.ipString(info.mask), mono: true)
                            KVRow(k: "反掩码", v: IPMath.ipString(info.wildcard), mono: true)
                            KVRow(k: "可用范围", v: "\(IPMath.ipString(info.rangeStart)) ~ \(IPMath.ipString(info.rangeEnd))", mono: true)
                            KVRow(k: "可用主机", v: "\(info.hosts) 台", mono: true)
                            KVRow(k: "地址总数", v: "\(info.total) 个", mono: true)
                            KVRow(k: "IP 类别", v: IPMath.ipClass(info.ip))
                            KVRow(k: "地址类型", v: IPMath.ipScope(info.ip))
                            KVRow(k: "掩码二进制", v: binaryString(info.mask), mono: true)
                        }
                        .card()
                    } else {
                        ErrorNote(text: "格式不对。请输入类似 192.168.1.10/24 的 IPv4 地址与前缀（0–32）。")
                    }
                } else {
                    let t = input6.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let sub = IPMath.ipv6Subnet(cidr: t) {
                        VStack(alignment: .leading, spacing: 8) {
                            KVRow(k: "前缀长度", v: "/\(sub.prefix)", mono: true)
                            KVRow(k: "网络地址", v: sub.network, mono: true)
                            KVRow(k: "最后地址", v: sub.last, mono: true)
                            KVRow(k: "地址数量", v: sub.countText, mono: true)
                            KVRow(k: "说明", v: "IPv6 一般不划分子网广播地址，前缀内主机位全 0 为网络地址、全 1 为最后地址。")
                        }
                        .card()
                    } else {
                        ErrorNote(text: "格式不对。请输入类似 2001:db8::1/64 的 IPv6 地址与前缀（0–128）。")
                    }
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("子网计算器")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - VLSM 划分

struct VLSMView: View {
    @State private var baseCIDR = "192.168.1.0/24"
    @State private var needsText = "50, 20, 20, 10, 6, 2"
    @State private var blocks: [IPMath.VLSMBlock] = []
    @State private var errorText: String? = nil
    @State private var hasRun = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "基础网段（CIDR）", placeholder: "192.168.1.0/24", text: $baseCIDR)
                    InputField(title: "各子网需要的主机数（逗号分隔）", placeholder: "50, 20, 20, 10, 6, 2", text: $needsText, keyboard: .numbersAndPunctuation)
                    ActionButton(title: "开始划分", icon: "square.split.2x2") {
                        run()
                    }
                    if let e = errorText { ErrorNote(text: e) }
                    Text("按需求从大到小排列，自动对齐子网边界并分配；每个子网额外预留 2 个地址（网络地址 + 广播地址）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .card()

                if !blocks.isEmpty {
                    SectionTitle(text: "划分结果（共 \(blocks.count) 个子网）")
                    ForEach(blocks) { b in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("子网 \(b.seq)").font(.subheadline.weight(.semibold))
                                Text("· 需求 \(b.need) 台").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(IPMath.ipString(b.network))/\(b.prefix)")
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(AppTheme.accent)
                                    .textSelection(.enabled)
                            }
                            KVRow(k: "子网掩码", v: b.mask, mono: true)
                            KVRow(k: "可用范围", v: b.rangeText, mono: true)
                            KVRow(k: "广播地址", v: IPMath.ipString(b.broadcast), mono: true)
                            KVRow(k: "可用主机", v: "\(b.usable) 台", mono: true)
                        }
                        .card()
                    }
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("VLSM 划分")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() {
        errorText = nil
        blocks = []
        guard let base = IPMath.parseCIDR(baseCIDR) else {
            errorText = "基础网段格式不对，应类似 192.168.1.0/24"; return
        }
        var needs: [Int] = []
        for part in needsText.components(separatedBy: CharacterSet(charactersIn: ",，;；、 \n\t")) {
            if part.isEmpty { continue }
            guard let n = Int(part), n > 0 else {
                errorText = "主机数里有无法识别的项：\(part)"; return
            }
            needs.append(n)
        }
        guard !needs.isEmpty else { errorText = "至少填写一个主机数需求"; return }
        if let r = IPMath.vlsm(baseNetwork: base.net, basePrefix: base.prefix, needs: needs) {
            blocks = r
        } else {
            errorText = "这个网段放不下所有需求（或者前缀太短/需求过大），请增大网段或减少主机数。"
        }
    }
}

// MARK: - IP 范围 ↔ CIDR

struct RangeCIDRView: View {
    @State private var mode = 0
    @State private var startIP = "192.168.1.0"
    @State private var endIP = "192.168.1.100"
    @State private var cidrText = "192.168.1.0/25\n192.168.1.128/25"
    @State private var rangeResult: [String] = []
    @State private var mergeResult: [String] = []
    @State private var errorText: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("模式", selection: $mode) {
                        Text("范围 → CIDR").tag(0)
                        Text("CIDR → 合并").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if mode == 0 {
                        HStack(spacing: 10) {
                            InputField(title: "起始 IP", placeholder: "192.168.1.0", text: $startIP, keyboard: .numbersAndPunctuation)
                            InputField(title: "结束 IP", placeholder: "192.168.1.100", text: $endIP, keyboard: .numbersAndPunctuation)
                        }
                        ActionButton(title: "转换", icon: "arrow.left.arrow.right") { runRange() }
                        if let e = errorText { ErrorNote(text: e) }
                        if !rangeResult.isEmpty {
                            resultCard(title: "CIDR 结果（\(rangeResult.count) 条）", lines: rangeResult)
                        }
                    } else {
                        Text("每行一个 CIDR").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        TextEditor(text: $cidrText)
                            .font(.system(.body, design: .monospaced))
                            .frame(height: 120)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .autocorrectionDisabled(true)
                            .textInputAutocapitalization(.never)
                        ActionButton(title: "合并", icon: "arrow.triangle.merge") { runMerge() }
                        if let e = errorText { ErrorNote(text: e) }
                        if !mergeResult.isEmpty {
                            resultCard(title: "合并结果（\(mergeResult.count) 条）", lines: mergeResult)
                        }
                    }
                }
                .card()
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("IP 范围 ↔ CIDR")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func resultCard(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                CopyButton(value: lines.joined(separator: "\n"), label: "复制全部")
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.subheadline, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .card()
    }

    private func runRange() {
        errorText = nil
        rangeResult = []
        guard let a = IPMath.parseIPv4(startIP), let b = IPMath.parseIPv4(endIP) else {
            errorText = "起始或结束 IP 格式不正确"; return
        }
        guard a <= b else { errorText = "起始 IP 不能大于结束 IP"; return }
        if let list = IPMath.rangeToCIDR(start: a, end: b) {
            rangeResult = list
        } else {
            errorText = "转换失败"
        }
    }

    private func runMerge() {
        errorText = nil
        mergeResult = []
        var items: [(ip: UInt32, prefix: Int)] = []
        for rawLine in cidrText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let c = IPMath.parseCIDR(line) else {
                errorText = "无法识别这一行：\(line)"; return
            }
            items.append((ip: c.net, prefix: c.prefix))
        }
        guard !items.isEmpty else { errorText = "至少输入一个 CIDR"; return }
        let merged = IPMath.summarizeCIDRs(items)
        mergeResult = merged.map { "\(IPMath.ipString($0.ip))/\($0.prefix)" }
    }
}

// MARK: - IP 转换

struct IPConvertView: View {
    @State private var mode = 0
    @State private var input4 = "192.168.1.1"
    @State private var input6 = "2001:db8::1"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("协议", selection: $mode) {
                        Text("IPv4").tag(0)
                        Text("IPv6").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if mode == 0 {
                        InputField(title: "IPv4 地址", placeholder: "192.168.1.1", text: $input4, keyboard: .numbersAndPunctuation)
                    } else {
                        InputField(title: "IPv6 地址", placeholder: "2001:db8::1", text: $input6)
                    }
                }
                .card()

                if mode == 0 {
                    if let v = IPMath.parseIPv4(input4) {
                        VStack(alignment: .leading, spacing: 8) {
                            resultRow("点分十进制", IPMath.ipString(v))
                            resultRow("十进制整数", "\(v)")
                            resultRow("十六进制", "0x" + String(format: "%08X", v))
                            resultRow("二进制", binaryString(v))
                            resultRow("IPv4-mapped IPv6", "::ffff:" + IPMath.ipString(v))
                            resultRow("IP 类别", IPMath.ipClass(v))
                            resultRow("地址类型", IPMath.ipScope(v))
                        }
                        .card()
                    } else {
                        ErrorNote(text: "IPv4 地址格式不正确，例如 192.168.1.1")
                    }
                } else {
                    let t = input6.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let exp = IPMath.expandIPv6(t) {
                        VStack(alignment: .leading, spacing: 8) {
                            resultRow("完整展开", exp)
                            resultRow("压缩写法", IPMath.compressIPv6(exp))
                            resultRow("大写写法", exp.uppercased())
                        }
                        .card()
                    } else {
                        ErrorNote(text: "IPv6 地址格式不正确，例如 2001:db8::1")
                    }
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("IP 转换")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binaryString(_ v: UInt32) -> String {
        var out = ""
        for i in stride(from: 31, through: 0, by: -1) {
            out.append(((v >> UInt32(i)) & 1) == 1 ? "1" : "0")
            if i % 8 == 0 && i != 0 { out.append(".") }
        }
        return out
    }

    @ViewBuilder
    private func resultRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            KVRow(k: k, v: v, mono: true)
            CopyButton(value: v, label: "")
        }
    }
}

// MARK: - MAC 查询

struct MacView: View {
    @State private var macInput = "08:ED:ED:12:34:56"
    @State private var keyword = ""
    @State private var searchResults: [(prefix: String, vendor: String)] = []
    @State private var searched = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "MAC 地址（支持 : - . 或纯数字）", placeholder: "08:ED:ED:12:34:56", text: $macInput)
                    if let bytes = IPMath.parseMAC(macInput) {
                        let vendor = OUILookup.shared.vendor(forMAC: bytes)
                        VStack(alignment: .leading, spacing: 8) {
                            KVRow(k: "厂商", v: vendor ?? "未收录（可能是私有/随机 MAC）")
                            KVRow(k: "OUI 前缀", v: IPMath.macString(Array(bytes[0..<3])), mono: true)
                            Divider()
                            resultRow("大写冒号", IPMath.macString(bytes, sep: ":", upper: true))
                            resultRow("小写短横", IPMath.macString(bytes, sep: "-", upper: false))
                            resultRow("Cisco 点分", ciscoFormat(bytes))
                            resultRow("纯十六进制", IPMath.macString(bytes, sep: "", upper: true))
                            let eui = IPMath.eui64LinkLocal(mac: bytes) ?? "-"
                            resultRow("EUI-64 链路本地", eui)
                            KVRow(k: "地址属性", v: attributes(bytes))
                        }
                        .card()
                    } else {
                        ErrorNote(text: "MAC 地址格式不正确：需要 12 位十六进制数字，例如 08:ED:ED:12:34:56")
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    InputField(title: "按厂商名搜索 OUI（离线库，4 万条）", placeholder: "例如 大华 / hikvision / tplink / huawei", text: $keyword, mono: false)
                    ActionButton(title: "搜索厂商") {
                        searchResults = OUILookup.shared.search(keyword, limit: 40)
                        searched = true
                    }
                    if searched {
                        if searchResults.isEmpty {
                            Text("没有找到匹配的厂商").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(searchResults.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(row.prefix).font(.system(.caption, design: .monospaced).weight(.semibold))
                                    Text(row.vendor).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 3)
                                Divider()
                            }
                        }
                    }
                }
                .card()
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("MAC 查询")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ciscoFormat(_ b: [UInt8]) -> String {
        let h = IPMath.macString(b, sep: "", upper: false)
        guard h.count == 12 else { return h }
        let i1 = h.index(h.startIndex, offsetBy: 4)
        let i2 = h.index(h.startIndex, offsetBy: 8)
        return "\(h[..<i1]).\(h[i1..<i2]).\(h[i2...])"
    }

    private func attributes(_ b: [UInt8]) -> String {
        guard let first = b.first else { return "-" }
        let multicast = (first & 0x01) != 0
        let local = (first & 0x02) != 0
        return "\(multicast ? "组播" : "单播") · \(local ? "本地管理（随机/私有）" : "全球唯一（厂商烧录）")"
    }

    @ViewBuilder
    private func resultRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            KVRow(k: k, v: v, mono: true)
            CopyButton(value: v, label: "")
        }
    }
}

// MARK: - 监控存储计算

struct StorageCalcView: View {
    @State private var bitrateText = "4"
    @State private var channelsText = "4"
    @State private var daysText = "30"
    @State private var hoursText = "24"

    private var bitrate: Double? { Double(bitrateText.trimmingCharacters(in: .whitespaces)) }
    private var channels: Int? { Int(channelsText.trimmingCharacters(in: .whitespaces)) }
    private var days: Int? { Int(daysText.trimmingCharacters(in: .whitespaces)) }
    private var hours: Double? { Double(hoursText.trimmingCharacters(in: .whitespaces)) }

    private var valid: Bool {
        guard let b = bitrate, let c = channels, let d = days, let h = hours else { return false }
        return b > 0 && c > 0 && d > 0 && h > 0 && h <= 24
    }

    private var perCamDayGB: Double {
        guard let b = bitrate, let h = hours else { return 0 }
        return b * 3600 * h / 8 / 1024
    }
    private var totalGB: Double {
        guard let c = channels, let d = days else { return 0 }
        return perCamDayGB * Double(c) * Double(d)
    }
    private var totalTB: Double { totalGB / 1024 }
    private var suggestTB: Double { totalTB * 1.1 }
    private var totalBitrate: Double {
        guard let b = bitrate, let c = channels else { return 0 }
        return b * Double(c)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        InputField(title: "单路码率（Mbps）", placeholder: "4", text: $bitrateText, keyboard: .decimalPad)
                        InputField(title: "摄像头路数", placeholder: "4", text: $channelsText, keyboard: .numberPad)
                    }
                    HStack(spacing: 10) {
                        InputField(title: "录像天数", placeholder: "30", text: $daysText, keyboard: .numberPad)
                        InputField(title: "每天录像小时", placeholder: "24", text: $hoursText, keyboard: .decimalPad)
                    }
                    Text("码率参考（单路）")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Chip(text: "2M H.265", selected: bitrateText == "2") { bitrateText = "2" }
                        Chip(text: "4M H.264", selected: bitrateText == "4") { bitrateText = "4" }
                        Chip(text: "8M 4K", selected: bitrateText == "8") { bitrateText = "8" }
                    }
                }
                .card()

                if valid {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("所需硬盘容量").font(.footnote).foregroundStyle(.secondary)
                        Text(String(format: "%.2f TB", totalTB))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.accent)
                        Text(String(format: "≈ %.0f GB（含 10%% 冗余建议 ≥ %.2f TB）", totalGB, suggestTB))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Divider()
                        KVRow(k: "单路/天", v: String(format: "%.1f GB", perCamDayGB), mono: true)
                        KVRow(k: "总码率", v: String(format: "%.1f Mbps（约 %.0f KB/s）", totalBitrate, totalBitrate * 125), mono: true)
                        KVRow(k: "写入带宽", v: String(format: "千兆网约 %.1f%%", totalBitrate / 1000 * 100), mono: true)
                        KVRow(k: "公式", v: "码率 × 3600 × 小时 × 天数 × 路数 ÷ 8 ÷ 1024（1TB=1024GB）")
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("按 10% 冗余，大约需要几块硬盘").font(.headline)
                        ForEach([4.0, 6.0, 8.0, 10.0], id: \.self) { cap in
                            let n = Int(ceil(suggestTB / cap))
                            HStack {
                                Text("\(Int(cap)) TB 硬盘").font(.subheadline)
                                Spacer()
                                Text("\(max(1, n)) 块").font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(AppTheme.accent)
                            }
                            if cap != 10.0 { Divider() }
                        }
                    }
                    .card()
                } else {
                    ErrorNote(text: "请填写有效的码率、路数、天数和小时数（小时 1–24）。")
                }

                Text("说明：实际容量受编码格式（H.264/H.265）、画面复杂度、码率类型（CBR/VBR）影响，建议在结果上再留 10%–20% 余量。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("监控存储计算")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - PoE 功率计算

struct PoEView: View {
    @State private var gunCount = "4"
    @State private var gunWatt = "8"
    @State private var domeCount = "0"
    @State private var domeWatt = "25"
    @State private var apCount = "2"
    @State private var apWatt = "12"
    @State private var budget = "120"

    private func num(_ s: String) -> Double { Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }

    private var used: Double {
        num(gunCount) * num(gunWatt) + num(domeCount) * num(domeWatt) + num(apCount) * num(apWatt)
    }
    private var budgetValue: Double { num(budget) }
    private var ratio: Double { budgetValue > 0 ? used / budgetValue : 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        InputField(title: "枪机 / 筒机 数量", placeholder: "4", text: $gunCount, keyboard: .numberPad)
                        InputField(title: "单台功率 W", placeholder: "8", text: $gunWatt, keyboard: .decimalPad)
                    }
                    HStack(spacing: 10) {
                        InputField(title: "球机 数量", placeholder: "0", text: $domeCount, keyboard: .numberPad)
                        InputField(title: "单台功率 W", placeholder: "25", text: $domeWatt, keyboard: .decimalPad)
                    }
                    HStack(spacing: 10) {
                        InputField(title: "AP 数量", placeholder: "2", text: $apCount, keyboard: .numberPad)
                        InputField(title: "单台功率 W", placeholder: "12", text: $apWatt, keyboard: .decimalPad)
                    }
                    InputField(title: "交换机 PoE 总预算（W）", placeholder: "120", text: $budget, keyboard: .decimalPad)
                }
                .card()

                if budgetValue > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("PoE 总功耗").font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Text(statusText).font(.caption.weight(.semibold)).foregroundStyle(statusColor)
                        }
                        Text(String(format: "%.1f W", used))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(statusColor)
                        ProgressView(value: min(1.0, ratio))
                            .tint(statusColor)
                        Text(String(format: "占交换机预算 %.0f%%（剩余 %.1f W）", ratio * 100, budgetValue - used))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Divider()
                        KVRow(k: "枪机", v: String(format: "%.1f W", num(gunCount) * num(gunWatt)), mono: true)
                        KVRow(k: "球机", v: String(format: "%.1f W", num(domeCount) * num(domeWatt)), mono: true)
                        KVRow(k: "AP", v: String(format: "%.1f W", num(apCount) * num(apWatt)), mono: true)
                        KVRow(k: "建议", v: "交换机 PoE 功率建议留 20% 以上余量（负载 ≤ 80%）。")
                    }
                    .card()
                } else {
                    ErrorNote(text: "请填写交换机 PoE 总功率预算。")
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("PoE 功率计算")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var statusText: String {
        if ratio > 1.0 { return "超出预算" }
        if ratio > 0.8 { return "余量不足" }
        return "余量充足"
    }
    private var statusColor: Color {
        if ratio > 1.0 { return .red }
        if ratio > 0.8 { return .orange }
        return .green
    }
}