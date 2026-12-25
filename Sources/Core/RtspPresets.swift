import Foundation

/// 常见监控摄像头品牌的 RTSP 取流模板。
/// 重点覆盖网页后台依赖 ActiveX/OCX 插件的常见国产型号（海康、大华、水星/TP-LINK、宇视、萤石、乐橙、雄迈、乔安等）。
struct RtspPreset: Identifiable, Equatable {
    enum Role: String {
        case main
        case sub
        case alt
    }

    let id: String
    let brand: String
    let title: String
    let path: String
    let role: Role
    let quick: Bool
}

/// 厂商公开的出厂默认账号密码（用于自己的设备快速排查，每个品牌最多试 3 个，避免触发锁定）
struct RtspDefaultCredential: Equatable {
    let username: String
    let password: String

    var display: String {
        "\(username) / \(password.isEmpty ? "空密码" : password)"
    }
}

enum RtspTemplates {

    /// 自动尝试默认账号的最大次数（刻意保持很少，降低设备锁定风险）
    static let maxDefaultCredentialAttempts = 3

    struct BrandGroup: Identifiable {
        let id: String
        let name: String
        let presets: [RtspPreset]
    }

    private static func makeGroup(_ id: String, _ name: String, _ rows: [(String, String, RtspPreset.Role, Bool)]) -> BrandGroup {
        let presets = rows.enumerated().map { idx, row in
            RtspPreset(id: "\(id).\(idx)", brand: id, title: row.0, path: row.1, role: row.2, quick: row.3)
        }
        return BrandGroup(id: id, name: name, presets: presets)
    }

    static let groups: [BrandGroup] = [
        makeGroup("hik", "海康 / HiLook / Annke", [
            ("海康 · 主码流", "/Streaming/Channels/101", .main, true),
            ("海康 · 子码流", "/Streaming/Channels/102", .sub, true),
            ("海康旧固件 · 主码流", "/h264/ch1/main/av_stream", .alt, false),
            ("海康旧固件 · 子码流", "/h264/ch1/sub/av_stream", .alt, false)
        ]),
        makeGroup("dahua", "大华 / Dahua", [
            ("大华 · 主码流", "/cam/realmonitor?channel=1&subtype=0", .main, true),
            ("大华 · 子码流", "/cam/realmonitor?channel=1&subtype=1", .sub, true)
        ]),
        makeGroup("tplink", "水星 / TP-LINK / Mercusys", [
            ("水星/TP-LINK · 主码流", "/stream1", .main, true),
            ("水星/TP-LINK · 子码流", "/stream2", .sub, true),
            ("水星双摄 · 通道1主码流", "/stream1&channel=1", .alt, false),
            ("水星双摄 · 通道2主码流", "/stream1&channel=2", .alt, false),
            ("水星双摄 · 通道2子码流", "/stream2&channel=2", .alt, false)
        ]),
        makeGroup("uniview", "宇视 / Uniview (UNV)", [
            ("宇视 IPC · 主码流", "/media/video1", .main, false),
            ("宇视 IPC · 子码流", "/media/video2", .sub, false),
            ("宇视 NVR · 通道1主码流", "/unicast/c1/s0/live", .alt, false),
            ("宇视 NVR · 通道1子码流", "/unicast/c1/s1/live", .alt, false)
        ]),
        makeGroup("ezviz", "萤石 / EZVIZ", [
            ("萤石 · 主码流", "/h264/ch1/main/av_stream", .main, false),
            ("萤石 · 子码流", "/h264/ch1/sub/av_stream", .sub, false),
            ("萤石部分型号 · 主码流", "/Streaming/Channels/101", .alt, false),
            ("萤石部分型号 · 子码流", "/Streaming/Channels/102", .alt, false)
        ]),
        makeGroup("imou", "乐橙 / Imou（大华）", [
            ("乐橙 · 主码流", "/cam/realmonitor?channel=1&subtype=0", .main, false),
            ("乐橙 · 子码流", "/cam/realmonitor?channel=1&subtype=1", .sub, false),
            ("乐橙 WiFi 款 · 主码流", "/av0_0", .alt, false),
            ("乐橙 WiFi 款 · 子码流", "/av0_1", .alt, false)
        ]),
        makeGroup("xm", "雄迈 / 乔安（XM 方案）", [
            ("雄迈/乔安 · 主码流", "/user={user}&password={pass}&channel=1&stream=0.sdp?real_stream", .main, false),
            ("雄迈/乔安 · 子码流", "/user={user}&password={pass}&channel=1&stream=1.sdp?real_stream", .sub, false)
        ]),
        makeGroup("topsee", "天视通 / Topsee", [
            ("天视通 · 主码流", "/mpeg4", .main, false),
            ("天视通 · 子码流", "/mpeg4cif", .sub, false)
        ]),
        makeGroup("tiandy", "天地伟业 / Tiandy", [
            ("天地伟业 · 主码流", "/h264/ch01/main/av_stream", .main, false),
            ("天地伟业 · 子码流", "/h264/ch01/sub/av_stream", .sub, false)
        ]),
        makeGroup("gwell", "有看头 / Yoosee / 通用 ONVIF", [
            ("有看头/ONVIF · 主码流", "/onvif1", .main, false),
            ("有看头/ONVIF · 子码流", "/onvif2", .sub, false)
        ]),
        makeGroup("reolink", "Reolink", [
            ("Reolink · 主码流", "/h264Preview_01_main", .main, false),
            ("Reolink · 子码流", "/h264Preview_01_sub", .sub, false)
        ])
    ]

    static let allPresets: [RtspPreset] = groups.flatMap { $0.presets }

    static func group(for key: String) -> BrandGroup? {
        groups.first { $0.id == key }
    }

    /// 根据 ONVIF / SADP / 型号字符串判断品牌。子品牌要先于母品牌判断（萤石不是普通海康、乐橙不是普通大华）。
    static func brandKey(vendor: String?, source: String, model: String? = nil) -> String {
        let v = ((vendor ?? "") + " " + source + " " + (model ?? "")).lowercased()
        let rawModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func has(_ keys: [String]) -> Bool { keys.contains { v.contains($0) } }

        // 萤石型号普遍以 CS- 开头（如 CS-E3-X-8A3WF），ONVIF 往往只返回型号不返回厂商名
        if has(["ezviz", "萤石"]) || rawModel.hasPrefix("cs-") || rawModel.hasPrefix("cs_") { return "ezviz" }
        if has(["imou", "乐橙"]) { return "imou" }
        if has(["mercury", "mercusys", "水星", "tp-link", "tp link", "tplink", "tapo", "普联", "mipc", "tl-ipc"]) { return "tplink" }
        if has(["uniview", "unv", "宇视"]) { return "uniview" }
        if has(["xiongmai", "xmeye", "雄迈", "jooan", "乔安"]) { return "xm" }
        if has(["topsee", "天视通", "seetong"]) { return "topsee" }
        if has(["tiandy", "天地伟业"]) { return "tiandy" }
        if has(["gwell", "yoosee", "有看头", "v380"]) { return "gwell" }
        if has(["reolink"]) { return "reolink" }
        if has(["dahua", "大华"]) { return "dahua" }
        if has(["hikvision", "hik", "海康", "hilook", "annke"]) { return "hik" }
        return "generic"
    }

    /// 按品牌返回公开的出厂默认账号密码（常见老设备默认值）。萤石 / 乐橙没有固定默认密码，返回空列表。
    static func defaultCredentials(vendor: String?, source: String = "", model: String? = nil) -> [RtspDefaultCredential] {
        defaultCredentials(forBrand: brandKey(vendor: vendor, source: source, model: model))
    }

    /// 已知品牌标识（brandKey）对应的公开出厂默认账号；密码库会在此基础上按成功率排序并补充已验证密码。
    static func defaultCredentials(forBrand key: String) -> [RtspDefaultCredential] {
        let rows: [(String, String)]
        switch key {
        case "hik":
            rows = [("admin", "12345"), ("admin", "admin"), ("admin", "123456")]
        case "dahua":
            rows = [("admin", "admin"), ("admin", "123456"), ("admin", "888888")]
        case "tplink":
            rows = [("admin", "admin"), ("admin", "123456")]
        case "uniview":
            rows = [("admin", "123456"), ("admin", "admin")]
        case "ezviz", "imou":
            rows = []
        case "xm":
            rows = [("admin", ""), ("admin", "admin"), ("admin", "123456")]
        case "topsee":
            rows = [("admin", ""), ("admin", "123456"), ("admin", "admin")]
        case "tiandy":
            rows = [("admin", "111111"), ("admin", "123456"), ("admin", "admin")]
        case "gwell":
            rows = [("admin", "123456"), ("admin", "admin")]
        case "reolink":
            rows = [("admin", ""), ("admin", "admin")]
        default:
            rows = [("admin", "admin"), ("admin", "12345"), ("admin", "123456")]
        }
        var seen = Set<String>()
        var out: [RtspDefaultCredential] = []
        for r in rows where out.count < maxDefaultCredentialAttempts {
            let id = "\(r.0)\n\(r.1)"
            if seen.insert(id).inserted {
                out.append(RtspDefaultCredential(username: r.0, password: r.1))
            }
        }
        return out
    }

    /// 品牌默认密码提示（自动尝试失败后展示给用户）
    static func credentialHint(for vendor: String?, source: String = "", model: String? = nil) -> String {
        let key = brandKey(vendor: vendor, source: source, model: model)
        switch key {
        case "hik":
            return "海康：老设备出厂默认多为 admin / 12345；新设备首次使用需在网页或 SADP 工具里激活并设置密码。"
        case "dahua":
            return "大华：老设备出厂默认多为 admin / admin；新设备首次使用需初始化密码。"
        case "tplink":
            return "水星/TP-LINK：密码通常是首次配置时设置的管理密码（用户名 admin），只有老款出厂默认才是 admin / admin。可在「水星安防」App 里重置。"
        case "ezviz":
            return "萤石没有固定默认密码：用户名 admin，密码是机身标签上的 6 位验证码（不是萤石云登录密码），并需在萤石云 App 里开启本地服务的 RTSP。"
        case "imou":
            return "乐橙没有固定默认密码：密码是 Imou Life 里「高级设置 → RTSP 密码」设置的密码，或机身标签上的安全码。"
        case "uniview":
            return "宇视：出厂默认多为 admin / 123456（首次登录会要求改密码）。"
        case "xm":
            return "雄迈/乔安：出厂默认多为 admin + 空密码 或 admin / admin，可在「XMEye / 有看头」App 里确认。"
        case "topsee":
            return "天视通：出厂默认多为 admin + 空密码 或 admin / 123456，可在「Seetong」App 里确认。"
        case "tiandy":
            return "天地伟业：出厂默认多为 admin / 111111 或 admin / 123456。"
        case "gwell":
            return "有看头/Yoosee：出厂默认多为 admin / 123456 或 admin / admin，改过密码后以 App 里设置的为准。"
        case "reolink":
            return "Reolink：首次使用需自己设置密码；老设备出厂可能是 admin + 空密码。"
        default:
            return "未知品牌只尝试了最常见的 admin 组合（最多 3 个）；具体密码请看机身标签或摄像头初始化时设置的密码，不要反复重试以免设备锁定。"
        }
    }

    static func brandLabel(_ key: String) -> String {
        switch key {
        case "hik": return "海康"
        case "dahua": return "大华"
        case "tplink": return "水星/TP-LINK"
        case "uniview": return "宇视"
        case "ezviz": return "萤石"
        case "imou": return "乐橙"
        case "xm": return "雄迈/乔安"
        case "topsee": return "天视通"
        case "tiandy": return "天地伟业"
        case "gwell": return "有看头/ONVIF"
        case "reolink": return "Reolink"
        default: return "通用"
        }
    }

    /// 已识别品牌的首选主码流路径；未知品牌沿用海康路径（连不上会自动尝试其他品牌路径）。
    static func path(for vendor: String?, source: String, model: String? = nil) -> String {
        let key = brandKey(vendor: vendor, source: source, model: model)
        if let g = group(for: key), let main = g.presets.first(where: { $0.role == .main }) {
            return main.path
        }
        return "/Streaming/Channels/101"
    }

    static func name(for vendor: String?, source: String, model: String? = nil) -> String {
        let key = brandKey(vendor: vendor, source: source, model: model)
        if key == "generic" { return "通用模板（会自动尝试常见地址）" }
        return "\(brandLabel(key))模板"
    }

    /// 把路径里的 {user} / {pass} 占位符换成实际账号密码（URL 编码）。
    static func applyPlaceholders(_ path: String, username: String, password: String) -> String {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveUser = u.isEmpty ? "admin" : u
        var out = path
        out = out.replacingOccurrences(of: "{user}", with: queryEncode(effectiveUser))
        out = out.replacingOccurrences(of: "{pass}", with: queryEncode(password))
        return out
    }

    /// 用户输入账号密码后，把雄迈/乔安这类把账号密码放在 URL 查询串里的地址同步更新。
    static func patchCredentialsInURL(_ url: String, username: String, password: String) -> String {
        var out = url
        if out.contains("{user}") || out.contains("{pass}") {
            out = applyPlaceholders(out, username: username, password: password)
        }
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.isEmpty {
            out = replaceQueryValue(out, key: "user", value: queryEncode(u))
        }
        // 密码留空也要把查询串里的旧密码清掉（雄迈/乔安等把密码放在 URL 里）
        out = replaceQueryValue(out, key: "password", value: queryEncode(password))
        return out
    }

    static func pathOfURL(_ url: String) -> String? {
        guard let p = RtspClient.normalizeURL(url) else { return nil }
        let uri = p.uri
        if let r = uri.range(of: "rtsp://") {
            let after = uri[r.upperBound...]
            if let slash = after.firstIndex(of: "/") {
                return String(after[slash...])
            }
        }
        return nil
    }

    /// 生成“模板连不上时自动尝试”的候选地址（不含当前已试地址），按品牌常见程度排序。
    static func autoCandidates(currentURL: String, username: String, password: String,
                               vendor: String?, model: String? = nil, source: String = "") -> [String] {
        guard let parsed = RtspClient.normalizeURL(currentURL) else { return [] }
        let key = brandKey(vendor: vendor, source: source, model: model)
        let currentPath = pathOfURL(parsed.full) ?? ""
        let base = "rtsp://\(parsed.host):\(parsed.port)"
        var paths: [String] = []
        var seen = Set<String>()

        func addPath(_ raw: String) {
            let resolved = applyPlaceholders(raw, username: username, password: password)
            if resolved == currentPath { return }
            if seen.insert(resolved).inserted { paths.append(resolved) }
        }

        // 1) 已识别品牌的全部模板（主/子/备用）
        if let g = group(for: key) {
            for p in g.presets { addPath(p.path) }
        }
        // 2) 其他品牌的主码流（常见品牌优先）
        let mainOrder = ["hik", "dahua", "tplink", "uniview", "ezviz", "imou", "xm", "topsee", "tiandy", "gwell", "reolink"]
        for gid in mainOrder where gid != key {
            if let g = group(for: gid) {
                for p in g.presets where p.role == .main { addPath(p.path) }
            }
        }
        // 3) 其他品牌的子码流兜底
        for gid in mainOrder where gid != key {
            if let g = group(for: gid) {
                for p in g.presets where p.role == .sub { addPath(p.path) }
            }
        }
        // 4) 通用 ONVIF 路径
        addPath("/onvif1")
        addPath("/onvif2")

        let currentFull = RtspTemplates.patchCredentialsInURL(parsed.full, username: username, password: password)
        return paths.map { base + $0 }.filter { $0 != currentFull }
    }

    private static func queryEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func replaceQueryValue(_ url: String, key: String, value: String) -> String {
        let pattern = "([?&]" + NSRegularExpression.escapedPattern(for: key) + "=)([^&#]*)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return url }
        let range = NSRange(location: 0, length: (url as NSString).length)
        return regex.stringByReplacingMatches(in: url, options: [], range: range, withTemplate: "$1" + value)
    }
}