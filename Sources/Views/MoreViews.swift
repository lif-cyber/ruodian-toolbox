import SwiftUI
import UIKit

// MARK: - WiFi 二维码

struct WifiQRView: View {
    private static let securityOptions = ["WPA", "WEP", "nopass"]

    @State private var ssid = ""
    @State private var password = ""
    @State private var security = "WPA"
    @State private var hidden = false
    @State private var qrImage: UIImage? = nil
    @State private var savedAlert = false
    @State private var errorText: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    InputField(title: "Wi-Fi 名称（SSID）", placeholder: "例如 MyWiFi", text: $ssid, mono: false)
                    if security != "nopass" {
                        InputField(title: "Wi-Fi 密码", placeholder: "留空表示无密码", text: $password, mono: false)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("加密方式").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        Picker("加密方式", selection: $security) {
                            Text("WPA2/3").tag("WPA")
                            Text("WEP").tag("WEP")
                            Text("无密码").tag("nopass")
                        }
                        .pickerStyle(.segmented)
                    }
                    Toggle("隐藏网络", isOn: $hidden)
                        .font(.subheadline)
                    ActionButton(title: "生成二维码", icon: "qrcode", disabled: ssid.trimmingCharacters(in: .whitespaces).isEmpty) {
                        generate()
                    }
                    if let e = errorText { ErrorNote(text: e) }
                }
                .card()

                if let img = qrImage {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("让客户或访客用相机 / 微信扫一扫即可连接")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Image(uiImage: img)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 260)
                            .padding(14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .frame(maxWidth: .infinity)
                        if security == "WPA" {
                            Text("密码会以明文包含在二维码里，请只给信任的人扫码。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Button {
                                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                savedAlert = true
                            } label: {
                                Label("保存到相册", systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            ShareLink(item: Image(uiImage: img), preview: SharePreview("WiFi 二维码", image: Image(uiImage: img))) {
                                Label("分享", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("WiFi 二维码")
        .navigationBarTitleDisplayMode(.inline)
        .alert("已保存到相册", isPresented: $savedAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请到相册查看刚保存的二维码图片。")
        }
    }

    private func generate() {
        errorText = nil
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { errorText = "请填写 Wi-Fi 名称"; return }
        let payload = QRCode.wifiPayload(ssid: name, password: password, security: security, hidden: hidden)
        if let img = QRCode.makeImage(from: payload) {
            qrImage = img
        } else {
            errorText = "二维码生成失败，请重试"
        }
    }
}

// MARK: - 编码转换

struct CodecView: View {
    enum CodecMode: String, CaseIterable, Identifiable {
        case b64enc = "Base64 编码"
        case b64dec = "Base64 解码"
        case urlEnc = "URL 编码"
        case urlDec = "URL 解码"
        case hexEnc = "文本 → HEX"
        case hexDec = "HEX → 文本"
        case ts = "时间戳 → 日期"
        case json = "JSON 格式化"
        case jwt = "JWT 解析"
        var id: String { rawValue }
    }

    @State private var mode: CodecMode = .b64enc
    @State private var input = ""
    @State private var output = ""
    @State private var errorText: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("功能", selection: $mode) {
                        ForEach(CodecMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text("输入内容").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    TextEditor(text: $input)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 130)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)

                    ActionButton(title: "转换", icon: "arrow.right") { run() }
                    if let e = errorText { ErrorNote(text: e) }
                }
                .card()

                if !output.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("结果").font(.headline)
                            Spacer()
                            CopyButton(value: output)
                        }
                        Text(output)
                            .font(.system(.subheadline, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("编码转换")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() {
        errorText = nil
        output = ""
        let raw = input
        switch mode {
        case .b64enc:
            output = Data(raw.utf8).base64EncodedString()
        case .b64dec:
            let cleaned = raw.components(separatedBy: .whitespacesAndNewlines).joined()
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            var padded = cleaned
            while padded.count % 4 != 0 { padded += "=" }
            if let data = Data(base64Encoded: padded), let text = String(data: data, encoding: .utf8) {
                output = text
            } else {
                errorText = "无法按 Base64 解码（或结果不是 UTF-8 文本）"
            }
        case .urlEnc:
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            output = raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        case .urlDec:
            if let s = raw.removingPercentEncoding { output = s } else { errorText = "URL 解码失败" }
        case .hexEnc:
            output = Data(raw.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
        case .hexDec:
            let hex = raw.uppercased().filter { $0.isHexDigit }
            if hex.count % 2 != 0 {
                errorText = "HEX 字符个数必须是偶数"
            } else {
                var bytes: [UInt8] = []
                var idx = hex.startIndex
                while idx < hex.endIndex {
                    let next = hex.index(idx, offsetBy: 2)
                    if let b = UInt8(hex[idx..<next], radix: 16) { bytes.append(b) }
                    idx = next
                }
                if let s = String(data: Data(bytes), encoding: .utf8) {
                    output = s
                } else {
                    errorText = "解码结果不是 UTF-8 文本"
                }
            }
        case .ts:
            if let v = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                let seconds: TimeInterval = v > 1_000_000_000_000 ? v / 1000.0 : v
                let date = Date(timeIntervalSince1970: seconds)
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                f.locale = Locale(identifier: "zh_CN")
                f.timeZone = TimeZone.current
                let local = f.string(from: date)
                f.timeZone = TimeZone(identifier: "UTC")
                let utc = f.string(from: date)
                output = "本地：\(local)\nUTC：\(utc)"
            } else {
                errorText = "请输入纯数字时间戳（10 位秒或 13 位毫秒）"
            }
        case .json:
            guard let data = raw.data(using: .utf8) else { errorText = "输入编码错误"; return }
            do {
                let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
                output = String(data: pretty, encoding: .utf8) ?? ""
            } catch {
                errorText = "JSON 格式不正确：\(error.localizedDescription)"
            }
        case .jwt:
            parseJWT(raw)
        }
    }

    private func parseJWT(_ raw: String) {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ".")
        guard parts.count >= 2 else {
            errorText = "JWT 格式不对：应为 header.payload.signature 三段"
            return
        }
        let header = decodeJWTPart(parts[0])
        let payload = decodeJWTPart(parts[1])
        guard header != nil || payload != nil else {
            errorText = "JWT 内容无法解码"
            return
        }
        var out = ""
        if let h = header { out += "Header:\n\(h)\n\n" }
        if let p = payload {
            out += "Payload:\n\(p)"
            if let obj = try? JSONSerialization.jsonObject(with: paddedBase64Data(parts[1])) as? [String: Any] {
                if let exp = obj["exp"] as? Double {
                    let f = DateFormatter()
                    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let date = Date(timeIntervalSince1970: exp)
                    let expired = date < Date()
                    out += "\n\nexp 过期时间：\(f.string(from: date))（\(expired ? "已过期" : "未过期")）"
                }
            }
        }
        output = out
    }

    private func paddedBase64Data(_ s: String) -> Data {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t) ?? Data()
    }

    private func decodeJWTPart(_ part: String) -> String? {
        let data = paddedBase64Data(part)
        guard !data.isEmpty else { return nil }
        if let obj = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let s = String(data: pretty, encoding: .utf8) {
            return s
        }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - 关于

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("弱电工具箱").font(.title2.weight(.bold))
                        Text("监控 · WiFi · 网络的随身百宝箱")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("版本 \(version)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("已内置功能") {
                    featureRow("子网计算器 / VLSM 划分 / IP 范围↔CIDR")
                    featureRow("IP 转换 / MAC 厂商查询（离线 4 万条 OUI）")
                    featureRow("端口检测 / 局域网扫描（Ping + UDP + 端口三合一，内置扫描方案端口预设）")
                    featureRow("摄像头专属识别：ONVIF / 海康 SADP / 大华 DHDiscover，显示型号、MAC、HTTP/私有端口，一键开网页或测 RTSP")
                    featureRow("RTSP 取流测试：OPTIONS + DESCRIBE 握手，Basic / Digest 认证，解析 SDP 编码（内置海康、大华、水星/TP-LINK、宇视、萤石、乐橙、雄迈/乔安等 11 类常见品牌模板）")
                    featureRow("RTSP 实时画面：直连摄像头 TCP 取流 + VideoToolbox 硬件解码显示（H.264 / H.265，不依赖网页插件）；模板不对时自动挨个尝试常见品牌地址，出画面后回填实际取流地址；需要登录/密码不对时按品牌优先尝试密码库里成功率高的已验证密码，再试公开的出厂默认账号（最多 3 个，匹配后自动回填并提醒改密码）；成功出画面后记住这台摄像头的账号密码，下次摄像头识别扫到它可直接看；网页后台提示“下载浏览器插件”时自动弹出「改用 App 实时画面」入口")
                    featureRow("摄像头密码库：按 MAC 优先 / IP 兜底记住成功出画面的摄像头账号密码与 RTSP 路径，实时画面、RTSP 测试、HTTP 快照成功后自动写入；按品牌统计密码成功/尝试次数并优先尝试成功率高的密码，支持查看、单条删除与一键清空；所有密码只保存在本机，不上传")
                    featureRow("HTTP 快照兜底：RTSP 554 没开（Connection refused）时抓一张单帧图片；按品牌自动尝试海康/萤石 ISAPI、大华/乐橙 CGI、水星/TP-LINK 等常见快照路径，支持 Basic / Digest 认证，留空密码会优先试密码库已验证密码再试最多 3 个公开默认账号，支持保存到相册和分享；从摄像头卡片、实时画面失败卡片、网页插件提示和首页工具都能进入")
                    featureRow("车牌识别：拍照 / 相册选图，本机离线 OCR 识别蓝牌、黄牌、新能源 8 位绿牌 / 黄绿牌及警 / 学 / 挂 / 港 / 澳 / 领等特殊车牌；自动校验省份与车牌类型，支持手动输入校验、复制、最近 50 条车牌记录")
                    featureRow("车牌道闸识别：连 Wi-Fi 扫描局域网网页端口，按页面/端口指纹识别臻识、华夏智信、芊熠、信路通、中控智慧、海康、大华、科拓、捷顺等车牌相机、道闸与停车后台；列出常见默认 IP、端口和公开出厂默认账号，一键打开后台并自动尝试默认账号（支持 Basic/Digest 认证与普通登录表单，最多 3 个，遇验证码/锁定立即停止）")
                    featureRow("扫描记录自动保存（最近 20 次，可重扫、可点设备开网页）；两次记录对比新增/下线/端口变化；结果可导出分享")
                    featureRow("设备管理页自动探测（常见端口与登录路径、自签 HTTPS、账号密码登录框）")
                    featureRow("DNS 多服务器查询 / HTTP 检测 / 网站可用性 / Whois")
                    featureRow("我的 IP 与归属地查询")
                    featureRow("监控存储容量计算 / PoE 功率计算")
                    featureRow("WiFi 二维码 / Base64·URL·HEX·时间戳·JSON·JWT")
                    featureRow("端口、私有地址、掩码、WiFi 信道、DHCP 速查")
                }

                Section("数据与权限说明") {
                    Text("• 子网、VLSM、码率换算等计算全部在本机完成，不联网也能用。")
                    Text("• 局域网扫描需要授予“本地网络”权限；扫描先用 Ping 和 UDP 发现主机，再探测填写的 TCP 端口。iOS 不允许读取其他设备的 MAC 地址，因此只显示 IP、发现方式和开放端口。扫描结果只保存在本机，可随时在「记录」里删除或清空。")
                    Text("• 打开设备管理页时，App 会自动尝试常见网页端口和登录路径；摄像头/录像机没有本地网页管理页时，会自动识别其错误页并给出中文说明。检测到网页要求下载/安装浏览器插件时，会在页面底部弹出「改用 App 实时画面」按钮，一键切到原生 RTSP 预览（App 不会安装任何浏览器插件）。")
                    Text("• 摄像头识别会向局域网发送 ONVIF / 海康 SADP / 大华探测包（组播 + 广播 + 逐台单播兜底）；iOS 可能限制组播/广播发送，部分只响应组播的设备可能识别不到。RTSP 测试只做 OPTIONS / DESCRIBE 握手并解析 SDP，不拉取视频画面；实时画面通过 RTSP over TCP 拉取摄像头视频流并在本机解码显示，不录音、不录像、不上传，仅用于实时预览。实时画面与 RTSP 测试遇到需要登录或密码不对时，会在本机按识别到的品牌优先尝试密码库里成功率高的已验证密码，再尝试厂商公开的出厂默认账号（最多 3 个，每个只试一次）；请仅用于你自己拥有或已获授权的设备，如设备改过密码或开启了登录失败锁定，请直接填写正确密码。")
                    Text("• HTTP 快照通过摄像头 HTTP 管理端口请求公开的单帧抓拍接口（常见 ISAPI / CGI 路径），只读 GET、不修改设备配置，不录音、不录像、不上传；按品牌优先尝试密码库里成功率高的已验证密码，再尝试公开默认账号（最多 3 个），萤石/乐橙没有公开固定默认密码不盲试；截图只保存在当前页面内存，只有你点「保存到相册」或「分享」时才会写入相册或交给系统分享面板。连续失败可能触发设备锁定，请仅在自有或已获授权的设备上使用。")
                    Text("• 摄像头密码库：成功出画面后会把摄像头 IP、MAC（识别到才有）、账号、密码、RTSP 路径及验证成功次数只保存在本机 UserDefaults 中，用于下次扫描同一台摄像头时直接带入并自动连接，以及按品牌成功率优先尝试密码；不会上传服务器、不联网同步。可在首页「摄像头密码库」查看、单条删除或一键清空。")
                    Text("• 车牌识别使用系统 Vision 框架在本机离线完成，不联网、不上传照片；照片只在当前页面内存中处理，车牌记录只保存在本机，最多 50 条，可随时删除或清空。")
                    Text("• 车牌道闸识别只扫描局域网网页端口并发起只读 GET 页面请求，不会修改任何设备配置；公开默认账号仅来自厂商公开出厂/常见 IPC 值，仅在你点「打开后台并自动尝试默认账号」后用于登录当前页面，最多尝试 3 个，密码不落盘保存；请仅用于你自己拥有或已获授权的设备，失败多次可能触发设备锁定，可改用「仅打开后台」手动登录。")
                    Text("• 公网 IP、归属地、DNS、Whois 等功能需要联网，并使用公共接口（ipify、ipwho.is、RDAP、Cloudflare / 阿里 / DNSPod / Google DNS）。")
                    Text("• 所有探测只发起主动连接，不会修改任何设备配置。请仅用于你自己拥有或已获授权的网络与设备。")
                }
                .font(.footnote)

                Section("安装说明") {
                    Text("本包为未签名 IPA，请使用 SideStore / AltStore / Sideloadly 自签安装；免费开发者账号签名有效期 7 天，SideStore 可自动续签。")
                        .font(.footnote)
                }

                Section("数据来源") {
                    Text("OUI 厂商库：Wireshark manuf / IEEE OUI 注册表")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("关于")
        }
    }

    @ViewBuilder
    private func featureRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent).font(.footnote)
            Text(text).font(.footnote)
        }
    }
}