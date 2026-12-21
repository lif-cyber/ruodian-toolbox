import Foundation

// MARK: - 车牌识别 / 道闸设备厂商特征库与默认账号
//
// 仅整理各厂商公开的出厂/IPC 常见默认值与网页特征，用于用户在自己负责的
// 局域网设备上快速定位管理后台；不包含任何绕过权限的机制。

struct PlateGateCredential: Equatable, Hashable {
    let username: String
    let password: String

    var display: String {
        "\(username) / \(password.isEmpty ? "空密码" : password)"
    }
}

struct PlateGateVendor: Identifiable, Equatable {
    let id: String
    let name: String
    let keywords: [String]
    let ports: [UInt16]
    let defaultIPs: [String]
    let credentials: [PlateGateCredential]
    let loginPaths: [String]
    let hint: String
    let cloudURL: String?
}

struct PlateGateDevice: Identifiable, Equatable {
    let id: String
    let ip: String
    let port: UInt16
    let scheme: String
    let vendorKey: String
    let vendorName: String
    let title: String?
    let model: String?
    let server: String?
    let loginPath: String?
    let matchedBy: String
    let credentials: [PlateGateCredential]
    let hint: String

    var addressText: String {
        let suffix = (scheme == "http" && port == 80) || (scheme == "https" && port == 443) ? "" : ":\(port)"
        return "\(scheme)://\(ip)\(suffix)"
    }

    var loginURLText: String {
        let path = loginPath ?? "/"
        if path.hasPrefix("/") { return addressText + path }
        return addressText + "/" + path
    }
}

struct PlateGateMatch: Equatable {
    let vendorKey: String
    let vendorName: String
    let matchedBy: String
    let score: Int
    let loginPath: String?
    let model: String?
}

enum PlateGateVendors {

    static let maxCredentialAttempts = 3
    static let genericKey = "generic"
    static let genericName = "疑似车牌/道闸设备"

    /// 扫描车牌/道闸设备时默认探测的网页端口
    static let defaultPorts: [UInt16] = [80, 443, 8000, 8080, 81, 88, 8001, 8081, 19099, 8899]

    static let genericCredentials: [PlateGateCredential] = [
        PlateGateCredential(username: "admin", password: "admin"),
        PlateGateCredential(username: "admin", password: "123456"),
        PlateGateCredential(username: "admin", password: "12345")
    ]

    static let profiles: [PlateGateVendor] = [
        PlateGateVendor(
            id: "vz",
            name: "臻识 VZ",
            keywords: ["臻识", "vzenith", "visionzenith", "vz"],
            ports: [80, 19099, 8000, 8080],
            defaultIPs: ["192.168.1.100"],
            credentials: [
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456")
            ],
            loginPaths: [],
            hint: "臻识：常见默认 IP 192.168.1.100，出厂账号密码多为 admin / admin；部分新固件网页端口是 19099，网页登录密码与 ONVIF 密码可能不同。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "hxzx",
            name: "华夏智信 HXZX",
            keywords: ["华夏智信", "华夏", "intellidata", "hxzx", "智信"],
            ports: [80, 8000],
            defaultIPs: ["192.168.55.100"],
            credentials: [
                PlateGateCredential(username: "admin", password: "123456"),
                PlateGateCredential(username: "admin", password: "admin")
            ],
            loginPaths: [],
            hint: "华夏智信：V83-CV100 等常见默认 IP 192.168.55.100，账号 admin / 123456；旧配置工具相机端口 8000，ONVIF 默认关闭。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "qy",
            name: "芊熠 QY",
            keywords: ["芊熠", "千熠", "oeuvre", "qianyi", "qy"],
            ports: [80, 8000],
            defaultIPs: ["192.168.0.10"],
            credentials: [
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456")
            ],
            loginPaths: [],
            hint: "芊熠：常见出厂默认 IP 192.168.0.10，管理员账号 admin / admin；部分页面依赖 IE 控件，可改用厂商调试工具或云平台。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "xlt",
            name: "信路通 Signaltone",
            keywords: ["信路通", "signaltone", "ltfyun", "蜂晶", "xinlutong"],
            ports: [80, 8000],
            defaultIPs: [],
            credentials: [
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456")
            ],
            loginPaths: [],
            hint: "信路通：管理账号常见为 admin，不同批次固件密码不一致（未查到统一公开默认值），可先试常见组合；改过密码请以现场初始化密码或厂商云平台为准。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "zkteco",
            name: "中控智慧 ZKTeco",
            keywords: ["中控智慧", "zkteco", "熵基", "lpr-ipc", "zk-t"],
            ports: [80, 8000],
            defaultIPs: ["192.168.1.88"],
            credentials: [
                PlateGateCredential(username: "admin", password: "123456"),
                PlateGateCredential(username: "admin", password: "admin")
            ],
            loginPaths: [],
            hint: "中控智慧 LPR-IPC2300M 等：默认 IP 192.168.1.88，默认账号 admin / 123456；网页可能提示安装 ActiveX 控件。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "hik",
            name: "海康威视 / 海康停车",
            keywords: ["海康威视", "海康", "hikvision", "hik", "hilook"],
            ports: [80, 8000, 8080],
            defaultIPs: ["192.168.1.64"],
            credentials: [
                PlateGateCredential(username: "admin", password: "12345"),
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456")
            ],
            loginPaths: ["/doc/page/login.asp"],
            hint: "海康：老设备出厂常见 admin / 12345（旧机也可能是 admin / admin）；新设备首次使用需激活并设置密码，网页登录路径常见 /doc/page/login.asp。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "dahua",
            name: "大华 / 大华停车",
            keywords: ["大华", "dahua", "alhua"],
            ports: [80, 443, 8000],
            defaultIPs: ["192.168.1.108"],
            credentials: [
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456"),
                PlateGateCredential(username: "admin", password: "888888")
            ],
            loginPaths: [],
            hint: "大华：老设备出厂常见 admin / admin，部分型号 admin / 123456 或 admin / 888888；新设备首次使用需初始化密码。",
            cloudURL: nil
        ),
        PlateGateVendor(
            id: "keytop",
            name: "科拓 Keytop",
            keywords: ["科拓", "keytop", "kt_login", "kt-parking"],
            ports: [8080, 80],
            defaultIPs: [],
            credentials: [
                PlateGateCredential(username: "admin", password: "123123"),
                PlateGateCredential(username: "admin", password: "admin")
            ],
            loginPaths: ["/kt_login/index.aspx"],
            hint: "科拓：视频免取卡收费系统后台常见地址 http://服务器:8080/kt_login/index.aspx，旧版默认账号 admin / 123123（改过密码以现场为准）。",
            cloudURL: "https://www.keytop.cn"
        ),
        PlateGateVendor(
            id: "jieshun",
            name: "捷顺 Jieshun",
            keywords: ["捷顺", "jieshun", "jsdz"],
            ports: [80, 8080],
            defaultIPs: [],
            credentials: [
                PlateGateCredential(username: "admin", password: "admin"),
                PlateGateCredential(username: "admin", password: "123456")
            ],
            loginPaths: [],
            hint: "捷顺：停车场多通过岗亭 G3 软件或捷顺管理平台（admin.jieshun.cn）管理，本地网页较少；若设备有网页后台可先试常见 admin 组合，云端需单独账号。",
            cloudURL: "https://admin.jieshun.cn/"
        )
    ]

    static func profile(for key: String) -> PlateGateVendor? {
        profiles.first { $0.id == key }
    }

    static func displayName(for key: String) -> String {
        profile(for: key)?.name ?? (key == genericKey ? genericName : "未知设备")
    }

    static func credentials(for key: String) -> [PlateGateCredential] {
        let rows = profile(for: key)?.credentials ?? genericCredentials
        var seen = Set<String>()
        var out: [PlateGateCredential] = []
        for c in rows where out.count < maxCredentialAttempts {
            let id = "\(c.username)\n\(c.password)"
            if seen.insert(id).inserted { out.append(c) }
        }
        return out
    }

    static func hint(for key: String) -> String {
        if let p = profile(for: key) { return p.hint }
        return "未知品牌：仅尝试最常见的公开默认账号（最多 3 个）；具体账号密码请看机身标签或初始化时设置的密码，不要反复重试以免设备锁定。"
    }

    static func defaultPorts(for key: String) -> [UInt16] {
        profile(for: key)?.ports ?? defaultPorts
    }

    static func defaultIPs(for key: String) -> [String] {
        profile(for: key)?.defaultIPs ?? []
    }

    static func cloudURL(for key: String) -> String? {
        profile(for: key)?.cloudURL
    }

    /// 端口本身能强烈指向某个厂商的情况（如 19099 → 臻识）
    static func vendorKeyForPort(_ port: UInt16) -> String? {
        port == 19099 ? "vz" : nil
    }

    static func containsKeyword(_ haystack: String, _ keyword: String) -> Bool {
        let h = haystack.lowercased()
        let k = keyword.lowercased()
        guard !k.isEmpty else { return false }
        // 很短的纯英文缩写（vz / qy / hx / zk 等）按“独立词”匹配，避免命中其它单词内部
        let isShortASCII = k.count <= 3 && k.unicodeScalars.allSatisfy { $0.isASCII }
        if isShortASCII {
            let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: k) + "(?![a-z0-9])"
            return h.range(of: pattern, options: [.regularExpression]) != nil
        }
        return h.contains(k)
    }

    static let plateContextKeywords: [String] = [
        "车牌", "道闸", "停车场", "停车收费", "岗亭", "白名单", "月租车", "临停车",
        "lpr", "license plate", "plate recognition", "parking", "barrier gate", "vehicle recognition"
    ]

    static let loginContextKeywords: [String] = [
        "登录", "登陆", "login", "sign in", "signin", "password", "密码", "管理后台", "管理系统", "设备管理", "web"
    ]

    static func hasPlateContext(_ text: String) -> Bool {
        plateContextKeywords.contains { containsKeyword(text, $0) }
    }

    static func hasLoginContext(_ text: String) -> Bool {
        loginContextKeywords.contains { containsKeyword(text, $0) }
    }

    /// 从网页标题里提取型号（例如 C5R5L、V83、LPR-IPC2300M）
    static func extractModel(from title: String?) -> String? {
        guard let title = title, !title.isEmpty else { return nil }
        let patterns = [
            "(?<![A-Za-z0-9])(?:LPR|ZKT|ZK|HX|QY|EVX|VZ|C|R|V|P|H)[-_]?[0-9]{1,3}[A-Z0-9]{0,6}(?![A-Za-z0-9])",
            "(?<![A-Za-z0-9])[A-Z]{1,2}-[0-9]{2,4}[A-Z0-9-]{0,6}(?![A-Za-z0-9])"
        ]
        for p in patterns {
            guard let r = title.range(of: p, options: [.regularExpression]) else { continue }
            let s = String(title[r]).trimmingCharacters(in: .whitespaces)
            if s.count >= 2 && s.count <= 18 { return s }
        }
        return nil
    }

    static func loginPath(from url: URL?) -> String? {
        guard let url = url else { return nil }
        let path = url.path
        guard !path.isEmpty, path != "/" else { return nil }
        let ignored: Set<String> = ["/index.html", "/index.htm", "/index.php", "/index.asp", "/home", "/home.html"]
        if ignored.contains(path.lowercased()) { return nil }
        return path
    }

    /// 核心识别：标题 / 页面正文 / Server 头 / URL / 端口 共同判断厂商
    static func match(title: String?, body: String, server: String?, url: URL?, port: UInt16) -> PlateGateMatch? {
        let t = title ?? ""
        let s = server ?? ""
        let u = url?.absoluteString ?? ""
        let b = body
        let titleLower = t.lowercased()
        let serverLower = s.lowercased()
        let urlLower = u.lowercased()
        let bodyLower = b.lowercased()
        let combinedLower = titleLower + "\n" + serverLower + "\n" + urlLower + "\n" + bodyLower

        let plateContext = hasPlateContext(combinedLower)
        let loginContext = hasLoginContext(combinedLower)
        let hasMarkup = bodyLower.contains("<html") || bodyLower.contains("<!doctype") || bodyLower.contains("<form") || bodyLower.contains("<input") || bodyLower.contains("<script")

        struct Candidate {
            let profile: PlateGateVendor
            let score: Int
            let reasons: [String]
        }
        var candidates: [Candidate] = []

        for p in profiles {
            var score = 0
            var reasons: [String] = []
            var bodyHit = false
            for kw in p.keywords {
                if containsKeyword(titleLower, kw) {
                    score += 6
                    reasons.append("标题含“\(kw)”")
                }
                if containsKeyword(serverLower, kw) {
                    score += 5
                    reasons.append("Server 含“\(kw)”")
                }
                if containsKeyword(urlLower, kw) {
                    score += 5
                    reasons.append("地址含“\(kw)”")
                }
                if !bodyHit && containsKeyword(bodyLower, kw) {
                    score += 2
                    reasons.append("页面含“\(kw)”")
                    bodyHit = true
                }
            }
            if p.loginPaths.contains(where: { urlLower.contains($0.lowercased()) || bodyLower.contains($0.lowercased()) }) {
                score += 4
                reasons.append("登录路径匹配")
            }
            if vendorKeyForPort(port) == p.id {
                score += 5
                reasons.append("端口 \(port)（\(p.name)常见 Web 端口）")
            }
            // 只有正文里出现 1 次品牌词（2 分）时，必须有车牌语境或端口指向才认定
            let accepted = score >= 4 || (score >= 2 && (plateContext || vendorKeyForPort(port) == p.id))
            if accepted {
                candidates.append(Candidate(profile: p, score: score, reasons: reasons))
            }
        }

        if let best = candidates.sorted(by: { $0.score > $1.score }).first {
            let path = profileLoginPath(best.profile, url: url, body: bodyLower)
            return PlateGateMatch(
                vendorKey: best.profile.id,
                vendorName: best.profile.name,
                matchedBy: Array(best.reasons.prefix(2)).joined(separator: "；"),
                score: best.score,
                loginPath: path,
                model: extractModel(from: t)
            )
        }

        // 没命中具体品牌，但明显是车牌/道闸类设备的网页
        if plateContext && loginContext && hasMarkup {
            return PlateGateMatch(
                vendorKey: genericKey,
                vendorName: genericName,
                matchedBy: "页面含车牌/道闸关键词",
                score: 1,
                loginPath: loginPath(from: url),
                model: extractModel(from: t)
            )
        }
        return nil
    }

    private static func profileLoginPath(_ profile: PlateGateVendor, url: URL?, body: String) -> String? {
        if let p = loginPath(from: url) {
            if profile.loginPaths.contains(where: { $0.lowercased() == p.lowercased() }) { return p }
            if profile.id != "keytop" { return p }
        }
        if let first = profile.loginPaths.first {
            // 科拓常见入口固定在 /kt_login/index.aspx；其它设备如海康保留自动探测，不强行指定
            if profile.id == "keytop" { return first }
        }
        return nil
    }

    static func makeDevice(ip: String, port: UInt16, scheme: String, title: String?, server: String?, url: URL?, body: String) -> PlateGateDevice? {
        guard let m = match(title: title, body: body, server: server, url: url, port: port) else { return nil }
        let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return PlateGateDevice(
            id: "\(ip):\(port)",
            ip: ip,
            port: port,
            scheme: scheme,
            vendorKey: m.vendorKey,
            vendorName: m.vendorName,
            title: cleanTitle.isEmpty ? nil : cleanTitle,
            model: m.model,
            server: (server ?? "").trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            loginPath: m.loginPath,
            matchedBy: m.matchedBy,
            credentials: credentials(for: m.vendorKey),
            hint: hint(for: m.vendorKey)
        )
    }

    static func loginURLString(ip: String, port: UInt16, scheme: String, loginPath: String?) -> String {
        let suffix = (scheme == "http" && port == 80) || (scheme == "https" && port == 443) ? "" : ":\(port)"
        let path = loginPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if path.isEmpty || path == "/" { return "\(scheme)://\(ip)\(suffix)/" }
        return "\(scheme)://\(ip)\(suffix)" + (path.hasPrefix("/") ? path : "/" + path)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}