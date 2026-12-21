import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

// MARK: - 设备管理页自动探测
//
// 很多摄像头 / 录像机虽然开着 80 端口，但根路径会返回嵌入式服务器的
// “Access Error: Site or Page Not Found / Cannot open URL”错误页；
// 这里用普通 HTTP 请求先探一遍：常见网页端口 → 常见登录路径，
// 把真正能打开管理页的地址排在最前面，找不到时给出中文诊断。

enum WebPageKind: String {
    case ok
    case authRequired
    case errorPage
    case notFound
    case serverError
    case nonHTML
    case empty
    case unreachable
}

struct WebProbeOutcome {
    let url: URL
    let finalURL: URL
    let status: Int?
    let kind: WebPageKind
    let server: String?
    let title: String?
}

struct WebDiscovery {
    let rankedURLs: [URL]
    let goodURL: URL?
    let reachable: Bool
    let server: String?
    let bestErrorKind: WebPageKind?
    let triedPaths: [URL]
}

enum WebPageClassifier {

    static func collapse(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 识别摄像头 / NVR 常见的嵌入式 404 页
    static func isEmbeddedErrorPage(title: String, text: String) -> Bool {
        let compact = collapse(title + " " + text)
        if compact.isEmpty { return false }
        let strong = [
            "access error: site or page not found",
            "cannot open url",
            "site or page not found",
            "access error",
            "404 not found",
            "the requested url was not found",
            "file not found"
        ]
        if strong.contains(where: { compact.contains($0) }) { return true }
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("404") || t == "page not found" || t == "not found" || t.contains("error 404") {
            return text.count < 600
        }
        return false
    }

    /// 识别摄像头网页后台的“需要安装浏览器插件才能预览”提示页
    /// 例如水星 / TP-LINK 的“点击此处下载浏览器插件，安装后请重新进入该页面”
    static func requiresPlugin(title: String, text: String) -> Bool {
        let compact = collapse(title + " " + text)
        if compact.isEmpty { return false }
        let strong = [
            "浏览器插件",
            "下载插件",
            "安装插件",
            "插件下载",
            "请下载插件",
            "请安装插件",
            "安装后请重新进入",
            "点击此处下载浏览器",
            "download plugin",
            "install plugin",
            "browser plugin",
            "plugin required",
            "requires plugin",
            "please install the plugin",
            "activex control",
            "download the plugin"
        ]
        if strong.contains(where: { compact.contains($0) }) { return true }
        let hasPlugin = compact.contains("插件") || compact.contains("plugin")
        let hasAction = compact.contains("下载") || compact.contains("安装") || compact.contains("浏览器")
            || compact.contains("download") || compact.contains("install") || compact.contains("browser")
        return hasPlugin && hasAction
    }

    static func title(in html: String) -> String? {
        guard let r = html.range(of: "<title[^>]*>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        var s = String(html[r])
        s = s.replacingOccurrences(of: "<title[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</title>", with: "", options: [.caseInsensitive])
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    static func classify(status: Int, contentType: String?, body: String, wwwAuthenticate: String? = nil) -> WebPageKind {
        if status == 401 { return .authRequired }
        if status == 403 { return .errorPage }
        if status == 404 || status == 410 { return .notFound }
        if (500...599).contains(status) { return .serverError }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 16 { return .empty }
        let lower = trimmed.lowercased()
        let ct = (contentType ?? "").lowercased()
        let looksHTML = ct.contains("html") || lower.contains("<html") || lower.contains("<!doctype html") || lower.contains("<body")
        if !ct.isEmpty && !ct.contains("html") && !ct.contains("text/plain") && !looksHTML {
            return .nonHTML
        }
        let title = title(in: trimmed) ?? ""
        if isEmbeddedErrorPage(title: title, text: String(trimmed.prefix(6000))) { return .errorPage }
        if status >= 400 { return .notFound }
        if trimmed.count < 40 && !lower.contains("<script") && !lower.contains("<meta") { return .empty }
        return .ok
    }
}

#if canImport(Darwin)
private final class TrustAllDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
#endif

enum WebEntryFinder {

    /// 常见 Web 管理端口，按可能性排序
    static let webPortOrder: [(port: UInt16, scheme: String)] = [
        (80, "http"), (443, "https"), (8080, "http"), (8443, "https"),
        (8001, "http"), (8081, "http"), (81, "http"), (88, "http"),
        (8899, "http"), (8000, "http")
    ]

    /// 根路径打不开时，再试的常见登录页路径（海康 / 通用嵌入式设备等）
    static let loginPaths: [String] = [
        "/doc/page/login.asp",
        "/kt_login/index.aspx",
        "/index.html",
        "/index.htm",
        "/login.asp",
        "/login.html",
        "/web/index.html",
        "/doc/index.html"
    ]

    static func baseCandidates(ip: String, openPorts: [UInt16]) -> [URL] {
        var urls: [URL] = []
        func add(_ scheme: String, _ port: UInt16) {
            var s = "\(scheme)://\(ip)"
            if !(scheme == "http" && port == 80) && !(scheme == "https" && port == 443) {
                s += ":\(port)"
            }
            if let u = URL(string: s), !urls.contains(u) { urls.append(u) }
        }
        for item in webPortOrder where openPorts.contains(item.port) {
            add(item.scheme, item.port)
        }
        // SADP / ONVIF 报出来的自定义 HTTP 端口（不在常见列表里）也要直接尝试
        for p in openPorts where p > 0 && !webPortOrder.contains(where: { $0.port == p }) {
            add("http", p)
        }
        add("http", 80)
        add("https", 443)
        return Array(urls.prefix(8))
    }

    private static func probe(url: URL, session: URLSession) async -> WebProbeOutcome {
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.2
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) RuoDianToolbox/1.3", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return WebProbeOutcome(url: url, finalURL: url, status: nil, kind: .unreachable, server: nil, title: nil)
            }
            let prefix = data.prefix(65536)
            let body = String(data: prefix, encoding: .utf8)
                ?? String(data: prefix, encoding: .isoLatin1)
                ?? ""
            let ct = http.value(forHTTPHeaderField: "Content-Type")
            let wwwAuth = http.value(forHTTPHeaderField: "WWW-Authenticate")
            let kind = WebPageClassifier.classify(status: http.statusCode, contentType: ct, body: body, wwwAuthenticate: wwwAuth)
            let finalURL = resp.url ?? url
            return WebProbeOutcome(
                url: url,
                finalURL: finalURL,
                status: http.statusCode,
                kind: kind,
                server: http.value(forHTTPHeaderField: "Server"),
                title: WebPageClassifier.title(in: body)
            )
        } catch {
            return WebProbeOutcome(url: url, finalURL: url, status: nil, kind: .unreachable, server: nil, title: nil)
        }
    }

    private static func isGood(_ kind: WebPageKind) -> Bool {
        kind == .ok || kind == .authRequired
    }

    static func discover(ip: String, openPorts: [UInt16], preferredPaths: [String] = []) async -> WebDiscovery {
        let bases = baseCandidates(ip: ip, openPorts: openPorts)
        guard !bases.isEmpty else {
            let fallback = URL(string: "http://\(ip)")!
            return WebDiscovery(rankedURLs: [fallback], goodURL: nil, reachable: false, server: nil, bestErrorKind: nil, triedPaths: [])
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.2
        config.timeoutIntervalForResource = 3.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        #if canImport(Darwin)
        let delegate = TrustAllDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        #else
        let session = URLSession(configuration: config)
        #endif
        defer { session.finishTasksAndInvalidate() }

        // 第一步：并发探测所有候选 base 地址
        let outcomes: [WebProbeOutcome] = await withTaskGroup(of: WebProbeOutcome.self) { group in
            for u in bases {
                group.addTask { await probe(url: u, session: session) }
            }
            var arr: [WebProbeOutcome] = []
            for await o in group { arr.append(o) }
            return arr
        }
        let byURL = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.url.absoluteString, $0) })
        let ordered = bases.compactMap { byURL[$0.absoluteString] }

        var good: [URL] = []
        var ranked: [URL] = []
        var reachable = false
        var server: String?
        var bestErrorKind: WebPageKind?
        var triedPaths: [URL] = []

        for o in ordered {
            if o.status != nil { reachable = true }
            if server == nil, let s = o.server, !s.isEmpty { server = s }
            if isGood(o.kind), !good.contains(o.finalURL) { good.append(o.finalURL) }
        }

        // 第二步：根路径返回找不到页面时，再试常见登录路径
        if good.isEmpty,
           let target = ordered.first(where: { $0.kind == .errorPage || $0.kind == .notFound || $0.kind == .empty }) {
            var orderedPaths: [String] = []
            for p in preferredPaths + loginPaths where !orderedPaths.contains(p) { orderedPaths.append(p) }
            let pathURLs: [URL] = orderedPaths.compactMap { p in
                guard var comps = URLComponents(url: target.url, resolvingAgainstBaseURL: false) else { return nil }
                comps.path = p
                comps.query = nil
                return comps.url
            }
            triedPaths = pathURLs
            let pathOutcomes: [WebProbeOutcome] = await withTaskGroup(of: WebProbeOutcome.self) { group in
                for u in pathURLs {
                    group.addTask { await probe(url: u, session: session) }
                }
                var arr: [WebProbeOutcome] = []
                for await o in group { arr.append(o) }
                return arr
            }
            let pathByURL = Dictionary(uniqueKeysWithValues: pathOutcomes.map { ($0.url.absoluteString, $0) })
            for u in pathURLs {
                if let o = pathByURL[u.absoluteString], isGood(o.kind), !good.contains(o.finalURL) {
                    good.append(o.finalURL)
                }
            }
        }

        if good.isEmpty,
           let bad = ordered.first(where: { $0.kind == .errorPage || $0.kind == .notFound || $0.kind == .serverError || $0.kind == .nonHTML || $0.kind == .empty }) {
            bestErrorKind = bad.kind
        }

        for u in good where !ranked.contains(u) { ranked.append(u) }
        for o in ordered where !ranked.contains(o.url) { ranked.append(o.url) }
        for u in triedPaths where !ranked.contains(u) { ranked.append(u) }
        let fallback = URL(string: "http://\(ip)")!
        if !ranked.contains(fallback) { ranked.append(fallback) }

        return WebDiscovery(
            rankedURLs: Array(ranked.prefix(18)),
            goodURL: good.first,
            reachable: reachable,
            server: server,
            bestErrorKind: bestErrorKind,
            triedPaths: triedPaths
        )
    }
}