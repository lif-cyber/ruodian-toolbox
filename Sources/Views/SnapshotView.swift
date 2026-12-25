import SwiftUI
import UIKit

// MARK: - 快照页面入口参数

struct SnapshotPrefill: Identifiable {
    let id = UUID()
    var ip: String
    var port: UInt16 = 80
    var username: String = "admin"
    var password: String = ""
    var vendor: String? = nil
    var model: String? = nil
    var source: String = ""
    var mac: String? = nil
    var autoStart: Bool = false
    var originNote: String? = nil
}

// MARK: - HTTP 快照页面（RTSP 不通时的单帧兜底）

struct SnapshotView: View {
    @State private var ipText: String
    @State private var portText: String
    @State private var username: String
    @State private var password: String
    @State private var customPath: String = ""
    @State private var showPassword = false
    @State private var didAutoStart = false
    @State private var fetching = false
    @State private var outcome: SnapshotOutcome?
    @State private var image: UIImage?
    @State private var errorText: String?
    @State private var savedAlert = false

    private let prefillVendor: String?
    private let prefillModel: String?
    private let prefillSource: String
    private let prefillMAC: String?
    private let originNote: String?
    private let autoStart: Bool

    init(prefill: SnapshotPrefill = SnapshotPrefill(ip: ""), autoStart: Bool? = nil) {
        _ipText = State(initialValue: prefill.ip)
        _portText = State(initialValue: String(prefill.port))
        _username = State(initialValue: prefill.username)
        _password = State(initialValue: prefill.password)
        self.prefillVendor = prefill.vendor
        self.prefillModel = prefill.model
        self.prefillSource = prefill.source
        self.prefillMAC = prefill.mac
        self.originNote = prefill.originNote
        self.autoStart = autoStart ?? prefill.autoStart
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                resultArea
                if let e = errorText { ErrorNote(text: e) }
                inputCard
                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("HTTP 快照")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            guard autoStart, !didAutoStart, !ipText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            didAutoStart = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if outcome == nil && !fetching { runFetch() }
            }
        }
        .alert("已保存到相册", isPresented: $savedAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("这是一张 HTTP 单帧快照，不是实时视频。")
        }
    }

    // MARK: 结果区域

    @ViewBuilder
    private var resultArea: some View {
        if fetching {
            loadingCard
        } else if let o = outcome, let img = image, let s = o.success {
            snapshotCard(img: img, success: s)
        } else if let o = outcome {
            failureCard(o)
        } else {
            heroCard
        }
    }

    private var heroCard: some View {
        ZStack {
            Color.black
            VStack(spacing: 8) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Text("HTTP 快照")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("RTSP 不通时的单帧兜底：输入 IP 和 HTTP 端口，点下方「抓取快照」")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 26)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 186)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var loadingCard: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("正在抓取 HTTP 快照…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                Text("依次尝试常见快照路径并处理登录认证，通常 1～5 秒")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 26)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 186)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func snapshotCard(img: UIImage, success: SnapshotSuccess) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 320)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Image(systemName: "camera.fill").font(.caption2)
                    Text("HTTP 快照 · 单帧").font(.system(.caption2, design: .monospaced).weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.6), in: Capsule())
                .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(Self.timeFormatter.string(from: success.fetchedAt))
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(10)
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(AppTheme.green)
                Text("快照获取成功").font(.headline).foregroundStyle(AppTheme.green)
                Spacer()
                Text(String(format: "%.1f 秒", success.elapsed))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            KVRow(k: "使用接口", v: success.candidate.name)
            KVRow(k: "图片格式", v: "\(success.imageKind.rawValue) · \(resolutionText(img))")
            KVRow(k: "认证方式", v: authDescription(success))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("接口地址").font(.subheadline).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Spacer()
                    CopyButton(value: success.url)
                }
                Text(success.url)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if success.usedDefaultCredential, let m = success.matchedCredential {
                let builtin = success.matchedIsBuiltin
                let tone = builtin ? AppTheme.orange : AppTheme.green
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: builtin ? "key.fill" : "checkmark.shield.fill").foregroundStyle(tone)
                        Text(builtin ? "已自动匹配出厂默认账号：\(m)" : "已自动匹配密码库已验证账号：\(m)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(tone)
                    }
                    Text(builtin
                         ? "这台摄像头仍在使用公开的默认密码，建议尽快在摄像头后台修改密码。"
                         : "该账号密码来自本机密码库，按品牌成功率优先尝试；下次扫描这台摄像头会自动带入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tone.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if success.authMode.trimmingCharacters(in: .whitespacesAndNewlines) != "无认证" {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.green)
                    Text("已记住账号密码并计入密码库，下次识别到同一台摄像头会自动带入并优先尝试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Text("这是单帧抓拍，不是实时视频；画面不会自动刷新，需要最新画面请点「重新抓拍」。")
                .font(.caption)
                .foregroundStyle(.secondary)

            ActionButton(title: "重新抓拍", icon: "arrow.clockwise") { runFetch() }

            HStack(spacing: 10) {
                Button {
                    UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                    savedAlert = true
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                ShareLink(item: Image(uiImage: img), preview: SharePreview("摄像头 HTTP 快照", image: Image(uiImage: img))) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .card()
    }

    private func failureCard(_ o: SnapshotOutcome) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(AppTheme.red)
                Text("没抓到快照").font(.headline).foregroundStyle(AppTheme.red)
            }
            ErrorNote(text: o.message)

            if o.brandKey == "ezviz" || (prefillModel ?? "").lowercased().hasPrefix("cs-") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(AppTheme.accent)
                    Text("萤石云视频 App 可以直接看实时画面，不依赖局域网 554/HTTP 快照；要让弱电工具箱取流，先在萤石云 App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开 RTSP。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !o.attempts.isEmpty {
                Text("尝试记录")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(o.attempts) { a in
                        if a.id != o.attempts.first?.id { Divider() }
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: a.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(a.ok ? AppTheme.green : AppTheme.red)
                                .font(.footnote)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(a.candidateName)
                                        .font(.footnote.weight(.medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if let st = a.status {
                                        Text("HTTP \(st)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(a.summary)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(a.ok ? AppTheme.green : AppTheme.red)
                                        .lineLimit(1)
                                }
                                Text(a.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(a.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            ActionButton(title: "再试一次", icon: "arrow.clockwise") { runFetch() }
        }
        .card()
    }

    // MARK: 输入区域

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = originNote, !note.isEmpty {
                Text("已带入摄像头信息：\(note)。确认 IP 和 HTTP 端口后点「抓取快照」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 10) {
                InputField(title: "摄像头 IP（IPv4）", placeholder: "192.168.3.103", text: $ipText, keyboard: .numbersAndPunctuation)
                InputField(title: "HTTP 端口", placeholder: "80", text: $portText, keyboard: .numberPad)
                    .frame(width: 108)
            }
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
            InputField(title: "自定义快照路径（可选）", placeholder: "留空自动试常见路径，如 /ISAPI/Streaming/channels/101/picture", text: $customPath, keyboard: .URL)
            ActionButton(title: fetching ? "抓取中…" : "抓取快照", icon: "camera.fill", disabled: fetching) {
                runFetch()
            }
            Text("留空账号密码时，会按品牌最多自动尝试 3 个公开的出厂默认账号（萤石/乐橙没有固定默认密码，需填机身验证码或 App 里设置的 RTSP 密码）；连续失败不要反复点，以免设备锁定。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("HTTP 快照是什么？")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("快照是向摄像头 HTTP 管理端口（通常是 80）请求一张 JPEG/PNG 单帧图片。它不依赖 RTSP 554 端口，适合实时画面报 Connection refused（554 未开放）、RTSP 模板不对或只想快速确认镜头画面时使用；缺点是只有一张图，不会连续播放。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("常见品牌快照路径")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text("• 海康 / 萤石：/ISAPI/Streaming/channels/101/picture、/cgi-bin/snapshot.cgi\n• 大华 / 乐橙：/cgi-bin/snapshot.cgi?channel=1&subtype=0\n• 水星 / TP-LINK：/cgi-bin/snapshot.cgi、/snapshot\n• 其余品牌：按内置模板依次尝试，也可以在上方直接填自定义路径。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("萤石特别提示")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text("萤石/CS- 型号默认关闭 RTSP，也可能关闭 HTTP 快照接口：先在「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开本地服务；如果固件没有这个开关，只能通过萤石云 App 查看实时画面。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 快照只在本机请求和显示，不录音、不录像、不上传；只用于自己负责或已获授权的设备。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: 操作

    private func runFetch() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        errorText = nil

        var host = ipText.trimmingCharacters(in: .whitespacesAndNewlines)
        var port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 80
        if host.lowercased().hasPrefix("http://") || host.lowercased().hasPrefix("https://") {
            if let c = URLComponents(string: host), let h = c.host {
                host = h
                if let p = c.port { port = UInt16(clamping: p) }
            }
        }
        let custom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFullURLCustom = custom.lowercased().hasPrefix("http://") || custom.lowercased().hasPrefix("https://")
        if !isFullURLCustom {
            guard IPMath.parseIPv4(host) != nil else {
                errorText = "请填写正确的 IPv4 地址，例如 192.168.3.103（不支持域名或 IPv6）；也可以在「自定义快照路径」里直接填完整 http:// 地址。"
                return
            }
            guard port >= 1 else {
                errorText = "HTTP 端口不正确，常见为 80、8080 或 8000。"
                return
            }
        }
        if host != ipText { ipText = host }
        if String(port) != portText { portText = String(port) }

        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let req = SnapshotRequest(
            ip: host,
            port: port,
            customPath: custom,
            username: u.isEmpty ? "admin" : u,
            password: password,
            vendor: prefillVendor,
            model: prefillModel,
            source: prefillSource,
            mac: prefillMAC,
            timeout: 4.2
        )

        fetching = true
        outcome = nil
        image = nil
        Task {
            let result = await SnapshotClient.fetch(req)
            await MainActor.run {
                fetching = false
                outcome = result
                if let s = result.success {
                    if let img = UIImage(data: s.data) {
                        image = img
                    } else {
                        image = nil
                        errorText = "接口返回了 \(s.imageKind.rawValue) 数据，但图片无法解码显示（\(s.data.count) 字节）。"
                    }
                    if let su = s.matchedUsername, let sp = s.matchedPassword, s.usedDefaultCredential {
                        username = su
                        password = sp
                    }
                } else {
                    image = nil
                }
            }
        }
    }

    // MARK: 辅助

    private func resolutionText(_ img: UIImage) -> String {
        if let cg = img.cgImage {
            return "\(cg.width)×\(cg.height)"
        }
        return "\(Int(img.size.width))×\(Int(img.size.height))"
    }

    private func authDescription(_ s: SnapshotSuccess) -> String {
        if s.usedDefaultCredential, let m = s.matchedCredential {
            return "\(s.authMode) · \(s.matchedIsBuiltin ? "自动匹配默认" : "自动匹配密码库") \(m)"
        }
        if s.authMode == "无认证" { return "无认证" }
        return s.authMode
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}