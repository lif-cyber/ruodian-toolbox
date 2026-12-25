import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - HTTP 快照兜底（RTSP 不通时抓单帧图片）
//
// 现场很多摄像头（尤其萤石/海康消费款、水星/TP-LINK 等）因为未开启 RTSP，
// 554 端口直接关闭；但它们的 HTTP 管理端口（80/8080 等）可能仍提供单帧抓拍接口。
// 这里用普通 HTTP GET 依次尝试对应品牌常见快照路径，支持 Basic / Digest 认证，
// 校验返回的确实是图片（JPEG/PNG/BMP/GIF/WebP），仅抓单帧、不拉流、不录像。

enum SnapshotImageKind: String, Equatable {
    case jpeg = "JPEG"
    case png = "PNG"
    case bmp = "BMP"
    case gif = "GIF"
    case webp = "WebP"

    static func detect(_ data: Data) -> SnapshotImageKind? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return .jpeg }
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47
            && b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A { return .png }
        if b[0] == 0x42 && b[1] == 0x4D { return .bmp }
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38 { return .gif }
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46
            && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 { return .webp }
        return nil
    }
}

struct SnapshotCandidate: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let isFullURL: Bool

    init(id: String, name: String, path: String, isFullURL: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.isFullURL = isFullURL
    }

    func urlString(ip: String, port: UInt16) -> String {
        if isFullURL { return path }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        var base = "http://\(ip)"
        if port != 80 { base += ":\(port)" }
        return base + p
    }
}

struct SnapshotRequest {
    var ip: String
    var port: UInt16 = 80
    var customPath: String = ""
    var username: String = ""
    var password: String = ""
    var vendor: String? = nil
    var model: String? = nil
    var source: String = ""
    var mac: String? = nil
    var timeout: TimeInterval = 4.2
    var maxCandidates: Int = 6
}

struct SnapshotAttempt: Identifiable {
    let id = UUID()
    let candidateName: String
    let path: String
    let url: String
    let status: Int?
    let ok: Bool
    let summary: String
    let detail: String
    let elapsed: TimeInterval
}

struct SnapshotSuccess {
    let data: Data
    let imageKind: SnapshotImageKind
    let candidate: SnapshotCandidate
    let url: String
    let status: Int
    let elapsed: TimeInterval
    let authMode: String
    let matchedCredential: String?
    let matchedUsername: String?
    let matchedPassword: String?
    let usedDefaultCredential: Bool
    /// 自动匹配的账号是否为公开出厂默认密码（false = 来自本机密码库的已验证密码）
    let matchedIsBuiltin: Bool
    let triedDefaultCredentials: [String]
    let fetchedAt: Date
}

struct SnapshotOutcome {
    let success: SnapshotSuccess?
    let attempts: [SnapshotAttempt]
    let message: String
    let brandKey: String
    let requiresLogin: Bool
}

enum SnapshotResponseKind: Equatable, Hashable {
    case image(SnapshotImageKind)
    case authRequired
    case forbidden
    case notFound
    case loginPage
    case notImage
    case empty
    case serverError
    case clientError
}

enum SnapshotPlanner {

    private static let brands: [String: [(String, String)]] = [
        "ezviz": [
            ("萤石 / 海康 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("萤石 / 海康 ISAPI · 主码流", "/ISAPI/Streaming/channels/101/picture"),
            ("萤石 / 海康 ISAPI · 子码流", "/ISAPI/Streaming/channels/102/picture"),
            ("海康旧路径 · 主码流", "/Streaming/channels/1/picture"),
            ("海康 ONVIF 快照", "/onvif-http/snapshot?Profile_1")
        ],
        "hik": [
            ("海康 ISAPI · 主码流", "/ISAPI/Streaming/channels/101/picture"),
            ("海康 ISAPI · 子码流", "/ISAPI/Streaming/channels/102/picture"),
            ("海康旧路径 · 主码流", "/Streaming/channels/1/picture"),
            ("海康 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("海康 ONVIF 快照", "/onvif-http/snapshot?Profile_1")
        ],
        "dahua": [
            ("大华 / 乐橙 CGI · 主码流", "/cgi-bin/snapshot.cgi?channel=1&subtype=0"),
            ("大华 / 乐橙 CGI · 子码流", "/cgi-bin/snapshot.cgi?channel=1&subtype=1"),
            ("大华 CGI · 通道1", "/cgi-bin/snapshot.cgi?channel=1"),
            ("大华 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture")
        ],
        "imou": [
            ("乐橙 / 大华 CGI · 主码流", "/cgi-bin/snapshot.cgi?channel=1&subtype=0"),
            ("乐橙 / 大华 CGI · 子码流", "/cgi-bin/snapshot.cgi?channel=1&subtype=1"),
            ("乐橙 / 大华 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture")
        ],
        "tplink": [
            ("水星 / TP-LINK CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("水星 / 通用 /snapshot", "/snapshot"),
            ("水星 / 通用 /snapshot.jpg", "/snapshot.jpg"),
            ("水星旧款 /img/snapshot.cgi", "/img/snapshot.cgi?size=2"),
            ("ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture")
        ],
        "uniview": [
            ("宇视 CGI 快照", "/cgi-bin/snapshot.cgi?channel=1"),
            ("宇视 CGI 快照（无参数）", "/cgi-bin/snapshot.cgi"),
            ("ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture"),
            ("通用 /snapshot", "/snapshot")
        ],
        "xm": [
            ("雄迈 / 乔安 /snapshot.cgi", "/snapshot.cgi"),
            ("雄迈 / 乔安 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("通用 /snapshot.jpg", "/snapshot.jpg")
        ],
        "topsee": [
            ("天视通 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("通用 /snapshot", "/snapshot"),
            ("海康 ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture")
        ],
        "tiandy": [
            ("天地伟业 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("通用 /snapshot", "/snapshot"),
            ("海康 ISAPI 兜底", "/ISAPI/Streaming/channels/101/picture")
        ],
        "gwell": [
            ("有看头 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("通用 /snapshot", "/snapshot"),
            ("通用 /snapshot.jpg", "/snapshot.jpg")
        ],
        "reolink": [
            ("Reolink CGI 快照", "/cgi-bin/api.cgi?cmd=Snap&channel=0&rs=snapshot"),
            ("Reolink /cgi-bin/snapshot.cgi", "/cgi-bin/snapshot.cgi"),
            ("通用 /snapshot", "/snapshot")
        ],
        "generic": [
            ("通用 CGI 快照", "/cgi-bin/snapshot.cgi"),
            ("海康 / 萤石 ISAPI · 主码流", "/ISAPI/Streaming/channels/101/picture"),
            ("大华 CGI · 主码流", "/cgi-bin/snapshot.cgi?channel=1&subtype=0"),
            ("通用 /snapshot.jpg", "/snapshot.jpg"),
            ("通用 /snapshot", "/snapshot"),
            ("通用 ONVIF 快照", "/onvif-http/snapshot?Profile_1")
        ]
    ]

    static func brandKey(vendor: String?, model: String?, source: String = "") -> String {
        RtspTemplates.brandKey(vendor: vendor, source: source, model: model)
    }

    static func candidates(for request: SnapshotRequest) -> [SnapshotCandidate] {
        let custom = request.customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            let lower = custom.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                return [SnapshotCandidate(id: "custom", name: "自定义地址", path: custom, isFullURL: true)]
            }
            let p = custom.hasPrefix("/") ? custom : "/" + custom
            return [SnapshotCandidate(id: "custom", name: "自定义路径", path: p)]
        }
        let key = brandKey(vendor: request.vendor, model: request.model, source: request.source)
        let rows = brands[key] ?? brands["generic"]!
        var seen = Set<String>()
        var out: [SnapshotCandidate] = []
        for (name, path) in rows where out.count < max(1, request.maxCandidates) {
            if seen.insert(path).inserted {
                out.append(SnapshotCandidate(id: "\(key).\(out.count)", name: name, path: path))
            }
        }
        return out
    }

    static func classify(status: Int, contentType: String?, data: Data) -> SnapshotResponseKind {
        if (200..<300).contains(status) {
            if let kind = SnapshotImageKind.detect(data) { return .image(kind) }
            if data.isEmpty { return .empty }
            let prefix = String(data: data.prefix(4096), encoding: .utf8) ?? ""
            let lower = prefix.lowercased()
            let ct = (contentType ?? "").lowercased()
            if lower.contains("<html") || lower.contains("<!doctype html") || ct.contains("html") {
                let loginWords = ["login", "password", "登录", "密码", "sign in", "登陆"]
                if loginWords.contains(where: { lower.contains($0) }) { return .loginPage }
                return .notImage
            }
            return .notImage
        }
        if status == 401 { return .authRequired }
        if status == 403 { return .forbidden }
        if status == 404 || status == 410 { return .notFound }
        if (500...599).contains(status) { return .serverError }
        return .clientError
    }

    static func pickChallenge(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let r = trimmed.range(of: "digest", options: [.caseInsensitive]) {
            return String(trimmed[r.lowerBound...])
        }
        if let r = trimmed.range(of: "basic", options: [.caseInsensitive]) {
            return String(trimmed[r.lowerBound...])
        }
        return trimmed
    }
}

// MARK: - 请求执行

private struct SnapshotCredential {
    let username: String
    let password: String
    let isDefault: Bool
    let isBuiltin: Bool

    var display: String {
        if username.isEmpty { return "未登录" }
        return "\(username) / \(password.isEmpty ? "空密码" : password)"
    }
}

private struct SnapshotHTTPResponse {
    let status: Int
    let contentType: String?
    let wwwAuthenticate: String?
    let data: Data
    let finalURL: String
}

enum SnapshotClient {

    private struct CredentialFailure {
        let credential: SnapshotCredential
        let status: Int?
        let kind: SnapshotResponseKind
        let authMode: String
        let detail: String
    }

    private struct CandidateFailure {
        let candidate: SnapshotCandidate
        let status: Int?
        let kind: SnapshotResponseKind
        let summary: String
        let detail: String
        let elapsed: TimeInterval
    }

    private enum RawResult {
        case response(SnapshotHTTPResponse)
        case timeout
        case network(String)
    }

    private enum SingleAttempt {
        case success(data: Data, kind: SnapshotImageKind, status: Int, authMode: String, finalURL: String)
        case authFailure(status: Int, kind: SnapshotResponseKind, authMode: String, detail: String)
        case pathFailure(status: Int?, kind: SnapshotResponseKind, summary: String, detail: String)
        case hardNetworkFailure(status: Int?, summary: String, detail: String)
        case forbidden(status: Int, detail: String)
    }

    static func fetch(_ request: SnapshotRequest) async -> SnapshotOutcome {
        let ip = request.ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let brandKey = SnapshotPlanner.brandKey(vendor: request.vendor, model: request.model, source: request.source)
        let candidates = SnapshotPlanner.candidates(for: request)
        let isFullURLCustom = candidates.count == 1 && candidates[0].isFullURL
        guard !ip.isEmpty || isFullURLCustom else {
            return SnapshotOutcome(success: nil, attempts: [], message: "请先填写摄像头 IP 地址。", brandKey: brandKey, requiresLogin: false)
        }
        guard !candidates.isEmpty else {
            return SnapshotOutcome(success: nil, attempts: [], message: "没有可用的快照接口，请填写自定义路径。", brandKey: brandKey, requiresLogin: false)
        }

        let enteredUser = request.username.trimmingCharacters(in: .whitespacesAndNewlines)
        // 只有密码或非默认用户名才算用户主动提供了凭据；预填的 admin + 空密码按“未填密码”处理，优先自动试品牌默认账号，萤石/乐橙只发一次不带密码的探测
        let userProvided = !request.password.isEmpty || (!enteredUser.isEmpty && enteredUser.lowercased() != "admin")
        var credentials: [SnapshotCredential] = []
        var triedDefaults: [String] = []

        let vaultCandidates = CameraCredentialVault.shared.candidates(brandKey: brandKey)
        if userProvided {
            let u = enteredUser.isEmpty ? "admin" : enteredUser
            credentials.append(SnapshotCredential(username: u, password: request.password, isDefault: false, isBuiltin: false))
            for c in vaultCandidates where credentials.count < RtspTemplates.maxDefaultCredentialAttempts + 1 {
                if c.username == u && c.password == request.password { continue }
                credentials.append(SnapshotCredential(username: c.username, password: c.password, isDefault: true, isBuiltin: c.isBuiltin))
            }
        } else if !vaultCandidates.isEmpty {
            for c in vaultCandidates {
                credentials.append(SnapshotCredential(username: c.username, password: c.password, isDefault: true, isBuiltin: c.isBuiltin))
            }
        } else {
            // 萤石 / 乐橙等没有公开固定默认密码，且密码库也无已验证密码：只发一次不带认证的请求，收到 401 就提示用户输入机身验证码，避免盲试锁定
            credentials.append(SnapshotCredential(username: "", password: "", isDefault: false, isBuiltin: false))
        }

        var attempts: [SnapshotAttempt] = []
        var lastCandidateFailure: CandidateFailure?
        var sawNotFound = false
        var sawLoginPage = false
        var sawNotImage = false
        var lastNetworkDetail: String?
        var lastForbiddenDetail: String?
        var lastAuthFailures: [CredentialFailure] = []

        for candidate in candidates {
            let started = Date()
            let urlString = candidate.urlString(ip: ip, port: request.port)
            guard let url = URL(string: urlString) else {
                attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                status: nil, ok: false, summary: "地址格式不对", detail: urlString,
                                                elapsed: 0))
                continue
            }

            var candidateAuthFailures: [CredentialFailure] = []
            var candidatePathFailure: CandidateFailure?
            var shouldStopAll = false

            for cred in credentials {
                let t0 = Date()
                let attemptRecorded = CameraCredentialVault.shared.recordAttempt(
                    brandKey: brandKey, username: cred.username, password: cred.password
                )
                let attempt = await performSingle(candidate: candidate, url: url, credential: cred, timeout: request.timeout)
                let took = Date().timeIntervalSince(t0)
                switch attempt {
                case .success(let data, let kind, let status, let authMode, let finalURL):
                    let matched = cred.isDefault ? cred.display : nil
                    var tried = triedDefaults
                    if cred.isDefault && !tried.contains(cred.display) { tried.append(cred.display) }
                    let hasCredential = !cred.username.isEmpty || !cred.password.isEmpty
                    if hasCredential {
                        let vault = CameraCredentialVault.shared
                        vault.recordCredentialSuccess(brandKey: brandKey, username: cred.username, password: cred.password,
                                                      countAttempt: !attemptRecorded)
                        let host = ip.isEmpty ? (URL(string: urlString)?.host ?? "") : ip
                        vault.recordCameraSuccess(
                            host: host, mac: request.mac, rtspURL: nil,
                            username: cred.username, password: cred.password,
                            vendor: request.vendor, model: request.model, source: request.source,
                            brandKey: brandKey, verifiedBy: "snapshot"
                        )
                    }
                    let success = SnapshotSuccess(
                        data: data, imageKind: kind, candidate: candidate, url: urlString, status: status,
                        elapsed: Date().timeIntervalSince(started), authMode: authMode,
                        matchedCredential: matched,
                        matchedUsername: cred.isDefault ? cred.username : nil,
                        matchedPassword: cred.isDefault ? cred.password : nil,
                        usedDefaultCredential: cred.isDefault,
                        matchedIsBuiltin: cred.isBuiltin,
                        triedDefaultCredentials: tried, fetchedAt: Date()
                    )
                    attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                    status: status, ok: true, summary: "成功（\(kind.rawValue)）",
                                                    detail: authDetail(authMode: authMode, cred: cred, finalURL: finalURL),
                                                    elapsed: took))
                    return SnapshotOutcome(success: success, attempts: attempts, message: "快照抓取成功。", brandKey: brandKey, requiresLogin: false)

                case .authFailure(let status, let kind, let authMode, let detail):
                    if cred.isDefault && !triedDefaults.contains(cred.display) { triedDefaults.append(cred.display) }
                    let f = CredentialFailure(credential: cred, status: status, kind: kind, authMode: authMode, detail: detail)
                    candidateAuthFailures.append(f)
                    lastAuthFailures = candidateAuthFailures

                case .pathFailure(let status, let kind, let summary, let detail):
                    candidatePathFailure = CandidateFailure(candidate: candidate, status: status, kind: kind,
                                                            summary: summary, detail: detail, elapsed: took)
                    if kind == .notFound { sawNotFound = true }
                    if kind == .loginPage { sawLoginPage = true }
                    if kind == .notImage || kind == .empty { sawNotImage = true }
                    break

                case .hardNetworkFailure(let status, let summary, let detail):
                    attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                    status: status, ok: false, summary: summary, detail: detail,
                                                    elapsed: took))
                    lastNetworkDetail = detail
                    shouldStopAll = true
                    break

                case .forbidden(let status, let detail):
                    attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                    status: status, ok: false, summary: "无权限或被拒绝（\(status)）",
                                                    detail: detail, elapsed: took))
                    lastForbiddenDetail = detail
                    shouldStopAll = true
                    break
                }
                if shouldStopAll { break }
                // 接口路径不对（404 / 不是图片）时不要再拿其他账号重复打同一个 URL
                if candidatePathFailure != nil { break }
            }

            if shouldStopAll { break }

            if let pf = candidatePathFailure {
                attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                status: pf.status, ok: false, summary: pf.summary, detail: pf.detail,
                                                elapsed: tookSince(started)))
                lastCandidateFailure = pf
                // 认证失败后不再换路径继续试密码，避免多次失败触发锁定
                if !candidateAuthFailures.isEmpty { break }
                continue
            }

            if !candidateAuthFailures.isEmpty {
                // 这个接口要求认证且所有可用账号都没通过：记录后停止（不再换路径继续试，降低锁定风险）
                let summary = authSummary(for: candidateAuthFailures)
                let detail = candidateAuthFailures.map { "\($0.credential.display) → \($0.detail)" }.joined(separator: "\n")
                attempts.append(SnapshotAttempt(candidateName: candidate.name, path: candidate.path, url: urlString,
                                                status: candidateAuthFailures.last?.status, ok: false,
                                                summary: summary, detail: detail, elapsed: tookSince(started)))
                lastCandidateFailure = CandidateFailure(candidate: candidate, status: candidateAuthFailures.last?.status,
                                                        kind: .authRequired, summary: summary, detail: detail,
                                                        elapsed: tookSince(started))
                break
            }
        }

        let message = buildFailureMessage(
            brandKey: brandKey, attempts: attempts, lastCandidateFailure: lastCandidateFailure,
            authFailures: lastAuthFailures, triedDefaults: triedDefaults,
            sawNotFound: sawNotFound, sawLoginPage: sawLoginPage, sawNotImage: sawNotImage,
            lastNetworkDetail: lastNetworkDetail, lastForbiddenDetail: lastForbiddenDetail,
            vendor: request.vendor, model: request.model, source: request.source
        )
        let requiresLogin = lastAuthFailures.contains { $0.kind == .authRequired || $0.kind == .loginPage } || sawLoginPage
        return SnapshotOutcome(success: nil, attempts: attempts, message: message, brandKey: brandKey, requiresLogin: requiresLogin)
    }

    private static func tookSince(_ start: Date) -> TimeInterval {
        Date().timeIntervalSince(start)
    }

    private static func authSummary(for failures: [CredentialFailure]) -> String {
        let kinds = Set(failures.map { $0.kind })
        if kinds.contains(.forbidden) { return "无权限或被拒绝（403）" }
        if kinds.contains(.loginPage) { return "返回登录页，需要登录" }
        return "需要登录 / 账号密码不对（401）"
    }

    private static func authDetail(authMode: String, cred: SnapshotCredential, finalURL: String) -> String {
        var parts: [String] = [authMode]
        if !cred.username.isEmpty { parts.append("账号 \(cred.display)") }
        if finalURL != "" { parts.append(finalURL) }
        return parts.joined(separator: " · ")
    }

    private static func buildFailureMessage(
        brandKey: String, attempts: [SnapshotAttempt], lastCandidateFailure: CandidateFailure?,
        authFailures: [CredentialFailure], triedDefaults: [String], sawNotFound: Bool,
        sawLoginPage: Bool, sawNotImage: Bool, lastNetworkDetail: String?, lastForbiddenDetail: String?,
        vendor: String?, model: String?, source: String
    ) -> String {
        var lines: [String] = []
        if lastForbiddenDetail != nil {
            lines.append("快照接口返回 403：账号无权限、被拒绝，或连续登录失败后设备已锁定。请先确认账号密码，不要反复重试，稍等几分钟再试。")
        } else if lastNetworkDetail != nil {
            lines.append("连不上 HTTP 端口：\(lastNetworkDetail ?? "网络错误")")
            lines.append("请确认 IP 地址正确、HTTP 端口填写的是管理端口（常见 80，水星/TP-LINK 也可能是 80/8080），并且手机和摄像头在同一局域网。")
        } else if !authFailures.isEmpty {
            let defaults = triedDefaults
            if !defaults.isEmpty {
                lines.append("需要登录，已自动尝试 \(defaults.count) 个公开默认/密码库账号（\(defaults.joined(separator: "、"))）仍被拒绝（401）。")
            } else {
                lines.append("接口需要登录（401），但没有可用的账号密码。")
            }
            if brandKey == "ezviz" || (model ?? "").lowercased().hasPrefix("cs-") {
                lines.append("萤石摄像头：用户名 admin，密码是机身标签上的 6 位大写验证码（不是萤石云账号密码）；并且通常需要先在「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里开启 RTSP / 本地服务。")
            } else {
                let hint = RtspTemplates.credentialHint(for: vendor, source: source, model: model)
                if !hint.isEmpty { lines.append(hint) }
            }
            if authFailures.contains(where: { $0.kind == .loginPage }) {
                lines.append("接口返回了登录网页而不是图片，可能是设备只支持网页表单登录，需要先在网页里登录或改用萤石云 App 查看。")
            }
        } else if sawLoginPage {
            lines.append("接口返回了登录页而不是快照图片：可能需要登录，或者这个路径不是快照接口。")
            if brandKey == "ezviz" {
                lines.append("萤石摄像头通常要先在萤石云 App 开启本地服务开关；如果找不到该开关，只能用萤石云 App 查看。")
            }
        } else if sawNotImage {
            lines.append("有接口返回了内容，但不是可识别的图片（可能是网页、JSON 或错误信息）。可以确认 HTTP 端口是否正确，或直接填写摄像头后台里的快照路径。")
        } else if sawNotFound || lastCandidateFailure?.kind == .notFound {
            lines.append("常见快照接口都返回 404：这台摄像头可能没有开放 HTTP 快照，或者需要先在后台/萤石云 App 里开启本地服务。")
            if brandKey == "ezviz" {
                lines.append("萤石 / CS- 型号：先在「萤石云视频」App → 我的 → 工具 → 局域网设备预览 → 设置 → 更多设置 → 本地服务开关里打开 RTSP（打开 RTSP 通常会同时开启 ONVIF/本地服务）；如果固件里没有这个开关，只能用萤石云 App 查看画面。")
            }
        } else if let last = lastCandidateFailure {
            lines.append("快照抓取失败：\(last.summary)。")
        } else {
            lines.append("快照抓取失败，没有拿到图片。")
        }
        if !attempts.isEmpty {
            lines.append("已尝试 \(attempts.count) 个接口/账号组合，详情见下方列表。")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 单接口 + 单账号

    private static func performSingle(candidate: SnapshotCandidate, url: URL, credential: SnapshotCredential, timeout: TimeInterval) async -> SingleAttempt {
        let first: RawResult
        if credential.username.isEmpty {
            first = await rawGET(url: url, authHeader: nil, timeout: timeout)
        } else {
            // 先不带认证请求，拿到 401 的 WWW-Authenticate 后再按 Basic / Digest 计算
            first = await rawGET(url: url, authHeader: nil, timeout: timeout)
        }

        switch first {
        case .timeout:
            return .hardNetworkFailure(status: nil, summary: "请求超时", detail: "等待设备响应超时（\(Int(timeout)) 秒），请确认 IP / HTTP 端口 / 同一局域网")
        case .network(let msg):
            return .hardNetworkFailure(status: nil, summary: "连接失败", detail: msg)
        case .response(let res):
            let kind = SnapshotPlanner.classify(status: res.status, contentType: res.contentType, data: res.data)
            switch kind {
            case .image(let k):
                return .success(data: res.data, kind: k, status: res.status, authMode: "无认证", finalURL: res.finalURL)
            case .authRequired, .forbidden:
                if res.status == 403 {
                    return .forbidden(status: 403, detail: "HTTP 403 Forbidden（无权限/账号被拒绝/登录失败锁定）")
                }
                // 401: 尝试认证一次
                guard !credential.username.isEmpty else {
                    return .authFailure(status: res.status, kind: .authRequired, authMode: "需要登录", detail: "HTTP 401 需要账号密码")
                }
                guard let rawChallenge = res.wwwAuthenticate, !rawChallenge.isEmpty else {
                    return .authFailure(status: res.status, kind: .authRequired, authMode: "需要登录", detail: "HTTP 401 没有返回认证方式")
                }
                let challenge = SnapshotPlanner.pickChallenge(rawChallenge) ?? rawChallenge
                let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                var uri = comps?.percentEncodedPath ?? url.path
                if uri.isEmpty { uri = "/" }
                if let q = comps?.percentEncodedQuery, !q.isEmpty { uri += "?" + q }
                let cnonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
                guard let auth = RtspAuth.make(from: challenge, username: credential.username, password: credential.password,
                                               method: "GET", uri: uri, cnonce: cnonce) else {
                    return .authFailure(status: res.status, kind: .authRequired, authMode: "需要登录", detail: "无法解析 WWW-Authenticate")
                }
                let authHeader = auth.headerValue
                let authMode = auth.modeName
                let second = await rawGET(url: url, authHeader: authHeader, timeout: timeout)
                switch second {
                case .timeout:
                    return .hardNetworkFailure(status: nil, summary: "认证后请求超时", detail: "带上账号密码重试时超时")
                case .network(let msg):
                    return .hardNetworkFailure(status: nil, summary: "认证后连接失败", detail: msg)
                case .response(let r2):
                    let k2 = SnapshotPlanner.classify(status: r2.status, contentType: r2.contentType, data: r2.data)
                    switch k2 {
                    case .image(let k):
                        return .success(data: r2.data, kind: k, status: r2.status, authMode: authMode, finalURL: r2.finalURL)
                    case .authRequired:
                        return .authFailure(status: r2.status, kind: .authRequired, authMode: authMode, detail: "HTTP 401 账号密码不对或需要更高权限")
                    case .forbidden:
                        return .forbidden(status: r2.status, detail: "认证后返回 HTTP 403（无权限/被拒绝/可能已锁定）")
                    case .loginPage:
                        return .authFailure(status: r2.status, kind: .loginPage, authMode: authMode, detail: "HTTP 200 返回登录页，账号未生效或需要网页表单登录")
                    case .notFound:
                        return .pathFailure(status: r2.status, kind: .notFound, summary: "接口不存在（404）", detail: "认证后接口返回 404")
                    case .notImage, .empty:
                        return .pathFailure(status: r2.status, kind: .notImage, summary: "返回内容不是图片", detail: "认证后返回内容不是图片（可能是网页/JSON）")
                    case .serverError, .clientError:
                        return .pathFailure(status: r2.status, kind: .serverError, summary: "设备返回错误（\(r2.status)）", detail: "HTTP \(r2.status)")
                    }
                }
            case .loginPage:
                // 未带认证就返回登录网页，可能是这个路径不是快照接口或重定向到了网页登录；换下一个候选路径再试
                return .pathFailure(status: res.status, kind: .loginPage, summary: "返回登录页，不是图片", detail: "HTTP 200 返回登录网页而不是快照图片")
            case .notFound:
                return .pathFailure(status: res.status, kind: .notFound, summary: "接口不存在（404）", detail: "HTTP 404 Not Found")
            case .notImage:
                return .pathFailure(status: res.status, kind: .notImage, summary: "返回内容不是图片", detail: "HTTP 200 返回内容不是图片（内容类型 \(res.contentType ?? "未知")）")
            case .empty:
                return .pathFailure(status: res.status, kind: .empty, summary: "返回空内容", detail: "HTTP \(res.status) 无内容")
            case .serverError, .clientError:
                return .pathFailure(status: res.status, kind: .serverError, summary: "设备返回错误（\(res.status)）", detail: "HTTP \(res.status)")
            }
        }
    }

    // MARK: 底层 HTTP GET（纯 Socket 实现，iOS / Linux 自测行为一致）

    private static func rawGET(url: URL, authHeader: String?, timeout: TimeInterval) async -> RawResult {
        await Task.detached(priority: .userInitiated) { () -> RawResult in
            guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let host = comps.host, !host.isEmpty else {
                return .network("快照地址格式不对")
            }
            let port: UInt16 = UInt16(max(0, min(65535, comps.port ?? 80)))
            var path = comps.percentEncodedPath
            if path.isEmpty { path = "/" }
            if let q = comps.percentEncodedQuery, !q.isEmpty { path += "?" + q }
            let deadline = Date().addingTimeInterval(timeout)
            do {
                let conn = try SnapshotHTTPConnection(host: host, port: port, timeout: timeout)
                defer { conn.close() }
                let res = try conn.request(path: path, host: host, port: port, authHeader: authHeader, deadline: deadline)
                return .response(res)
            } catch SnapshotSocketError.timeout {
                return .timeout
            } catch SnapshotSocketError.connect(let msg) {
                return .network(msg)
            } catch SnapshotSocketError.badHost(let h) {
                return .network("主机地址不是 IPv4：\(h)（目前支持 192.168.x.x 这类 IPv4 地址）")
            } catch let e as SnapshotSocketError {
                return .network(e.message)
            } catch {
                return .network(error.localizedDescription)
            }
        }.value
    }
}

private enum SnapshotSocketError: Error {
    case timeout
    case connect(String)
    case badHost(String)
    case protocolError(String)
    case tooLarge

    var message: String {
        switch self {
        case .timeout: return "连接或读取超时"
        case .connect(let m): return m
        case .badHost(let h): return "主机不是 IPv4 地址：\(h)"
        case .protocolError(let m): return "HTTP 响应解析失败：\(m)"
        case .tooLarge: return "返回内容过大，已停止读取"
        }
    }
}

private final class SnapshotHTTPConnection {
    private var fd: Int32 = -1
    private var buffer: [UInt8] = []
    private let host: String
    private let port: UInt16
    private let timeout: TimeInterval
    private let maxBodyBytes = 16 * 1024 * 1024

    init(host: String, port: UInt16, timeout: TimeInterval) throws {
        self.host = host
        self.port = port
        self.timeout = min(max(timeout, 1), 15)
        guard let ipVal = IPMath.parseIPv4(host) else { throw SnapshotSocketError.badHost(host) }
        let s = socket(AF_INET, RtspClientStream.streamType, 0)
        guard s >= 0 else { throw SnapshotSocketError.connect("创建连接失败：\(String(cString: strerror(errno)))") }
        fd = s
        var one: Int32 = 1
        #if canImport(Darwin)
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        _ = setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

        let fl = fcntl(fd, F_GETFL, 0)
        if fl >= 0 { _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK) }

        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: ipVal.bigEndian)

        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            if errno != EINPROGRESS {
                let e = errno
                close()
                throw SnapshotSocketError.connect(Self.connectMessage(host: host, port: port, err: e))
            }
            var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLOUT)), revents: 0)
            let pr = poll(&pfd, 1, Int32(max(1, self.timeout * 1000)))
            if pr <= 0 {
                let e = errno
                close()
                if pr == 0 { throw SnapshotSocketError.timeout }
                throw SnapshotSocketError.connect(Self.connectMessage(host: host, port: port, err: e))
            }
            var soErr: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
            if soErr != 0 {
                close()
                throw SnapshotSocketError.connect(Self.connectMessage(host: host, port: port, err: soErr))
            }
        }
        if fl >= 0 { _ = fcntl(fd, F_SETFL, fl) }
    }

    deinit { close() }

    func close() {
        if fd >= 0 {
            #if canImport(Darwin)
            _ = Darwin.close(fd)
            #else
            _ = Glibc.close(fd)
            #endif
            fd = -1
        }
    }

    private static func connectMessage(host: String, port: UInt16, err: Int32) -> String {
        switch err {
        case ECONNREFUSED: return "\(host):\(port) 拒绝连接（端口没开，或设备 HTTP 服务未开启）"
        case ETIMEDOUT: return "\(host):\(port) 连接超时（设备不在线或网络不通）"
        case EHOSTUNREACH, ENETUNREACH: return "\(host):\(port) 主机或网络不可达（确认同一局域网、IP 正确）"
        default: return "\(host):\(port) 连接失败：\(String(cString: strerror(err)))"
        }
    }

    private func writeAll(_ data: Data) throws {
        let deadline = Date().addingTimeInterval(timeout)
        try data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            let flags: Int32 = {
                #if canImport(Darwin)
                return 0
                #else
                return Int32(MSG_NOSIGNAL)
                #endif
            }()
            while sent < data.count {
                let n = send(fd, base + sent, data.count - sent, flags)
                if n > 0 { sent += n; continue }
                if n < 0 && errno == EINTR { continue }
                if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    let remain = deadline.timeIntervalSinceNow
                    if remain <= 0 { throw SnapshotSocketError.timeout }
                    var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLOUT)), revents: 0)
                    let pr = poll(&pfd, 1, Int32(max(1, remain * 1000)))
                    if pr > 0 { continue }
                    if pr == 0 { throw SnapshotSocketError.timeout }
                    throw SnapshotSocketError.connect("发送请求失败：\(String(cString: strerror(errno)))")
                }
                throw SnapshotSocketError.connect("发送请求失败：\(String(cString: strerror(errno)))")
            }
        }
    }

    /// 读取更多数据；返回 false 表示对端已关闭连接
    private func readMore(deadline: Date) throws -> Bool {
        let remain = deadline.timeIntervalSinceNow
        if remain <= 0 { throw SnapshotSocketError.timeout }
        var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)
        let pr = poll(&pfd, 1, Int32(max(1, min(remain * 1000, 60000))))
        if pr < 0 {
            if errno == EINTR { return try readMore(deadline: deadline) }
            throw SnapshotSocketError.connect("等待响应失败：\(String(cString: strerror(errno)))")
        }
        if pr == 0 { throw SnapshotSocketError.timeout }
        var chunk = [UInt8](repeating: 0, count: 16384)
        let n: Int = chunk.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return recv(fd, base, raw.count, 0)
        }
        if n > 0 {
            buffer.append(contentsOf: chunk[0..<n])
            return true
        }
        if n == 0 { return false }
        if errno == EINTR { return try readMore(deadline: deadline) }
        if errno == EAGAIN || errno == EWOULDBLOCK { return try readMore(deadline: deadline) }
        throw SnapshotSocketError.connect("读取响应失败：\(String(cString: strerror(errno)))")
    }

    private func findHeaderEnd() -> Int? {
        guard buffer.count >= 4 else { return nil }
        var i = 0
        while i + 3 < buffer.count {
            if buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10 {
                return i
            }
            i += 1
        }
        return nil
    }

    func request(path: String, host: String, port: UInt16, authHeader: String?, deadline: Date) throws -> SnapshotHTTPResponse {
        var lines: [String] = []
        lines.append("GET \(path) HTTP/1.1")
        lines.append("Host: \(port == 80 ? host : "\(host):\(port)")")
        lines.append("User-Agent: RuoDianToolbox/1.8.1")
        lines.append("Accept: image/jpeg,image/png,image/webp,image/*,*/*;q=0.8")
        lines.append("Accept-Encoding: identity")
        lines.append("Connection: close")
        if let a = authHeader, !a.isEmpty { lines.append("Authorization: \(a)") }
        lines.append("")
        lines.append("")
        let requestText = lines.joined(separator: "\r\n")
        try writeAll(Data(requestText.utf8))

        while findHeaderEnd() == nil {
            if buffer.count > 256 * 1024 { throw SnapshotSocketError.protocolError("响应头过大") }
            let more = try readMore(deadline: deadline)
            if !more { throw SnapshotSocketError.protocolError("连接在返回响应头前关闭") }
        }
        let headEnd = findHeaderEnd()!
        let headBytes = Array(buffer[0..<headEnd])
        buffer.removeFirst(headEnd + 4)
        let head = String(decoding: headBytes, as: UTF8.self)
        let headerLines = head.components(separatedBy: "\r\n")
        guard let statusLine = headerLines.first else { throw SnapshotSocketError.protocolError("缺少状态行") }
        let parts = statusLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let status = Int(parts[1]) else {
            throw SnapshotSocketError.protocolError("状态行无法识别：\(statusLine)")
        }
        var headers: [String: String] = [:]
        for line in headerLines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let old = headers[key] {
                headers[key] = old + ", " + val
            } else {
                headers[key] = val
            }
        }

        let body: Data
        if status == 204 || status == 304 {
            body = Data()
        } else if let te = headers["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            body = try readChunked(deadline: deadline)
        } else if let lenText = headers["content-length"], let len = Int(lenText) {
            if len < 0 { throw SnapshotSocketError.protocolError("Content-Length 非法") }
            if len > maxBodyBytes { throw SnapshotSocketError.tooLarge }
            while buffer.count < len {
                let more = try readMore(deadline: deadline)
                if !more { break }
            }
            if buffer.count < len { throw SnapshotSocketError.protocolError("响应正文不完整") }
            body = Data(buffer[0..<len])
        } else {
            while true {
                let more = try readMore(deadline: deadline)
                if !more { break }
                if buffer.count > maxBodyBytes { throw SnapshotSocketError.tooLarge }
            }
            body = Data(buffer)
        }

        return SnapshotHTTPResponse(
            status: status,
            contentType: headers["content-type"],
            wwwAuthenticate: headers["www-authenticate"],
            data: body,
            finalURL: "http://\(host)\(port == 80 ? "" : ":\(port)")\(path)"
        )
    }

    private func readChunked(deadline: Date) throws -> Data {
        var out = Data()
        var cursor = 0
        while true {
            // 找 chunk-size 行
            var lineEnd: Int? = nil
            var i = cursor
            while i + 1 < buffer.count {
                if buffer[i] == 13 && buffer[i + 1] == 10 { lineEnd = i; break }
                i += 1
            }
            if lineEnd == nil {
                if try !readMore(deadline: deadline) { throw SnapshotSocketError.protocolError("chunked 正文提前结束") }
                continue
            }
            let le = lineEnd!
            let sizeText = String(decoding: buffer[cursor..<le], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                throw SnapshotSocketError.protocolError("chunk 长度无法识别")
            }
            cursor = le + 2
            if size == 0 {
                // 0\r\n 后面跟 trailer 结束空行
                while true {
                    if cursor + 1 < buffer.count {
                        if buffer[cursor] == 13 && buffer[cursor + 1] == 10 { break }
                    }
                    if try !readMore(deadline: deadline) { break }
                }
                break
            }
            if out.count + size > maxBodyBytes { throw SnapshotSocketError.tooLarge }
            while buffer.count < cursor + size + 2 {
                if try !readMore(deadline: deadline) { throw SnapshotSocketError.protocolError("chunk 数据不完整") }
            }
            out.append(contentsOf: buffer[cursor..<(cursor + size)])
            cursor += size + 2
        }
        return out
    }
}