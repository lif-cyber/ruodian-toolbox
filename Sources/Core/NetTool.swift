import Foundation
import Network

// MARK: - 结果模型

struct TCPProbeResult: Identifiable {
    let id = UUID()
    let host: String
    let port: UInt16
    let open: Bool
    let ms: Int?
}

struct HTTPProbeResult {
    let requestURL: String
    let finalURL: String
    let statusCode: Int
    let statusText: String
    let timeMS: Int
    let byteCount: Int
    let headers: [(String, String)]
}

struct DNSAnswer: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let ttl: Int
    let data: String
}

struct DNSQueryResult {
    let provider: String
    let status: Int
    let answers: [DNSAnswer]
    let ms: Int
    let ad: Bool
}

enum DNSProvider: String, CaseIterable, Identifiable {
    case cloudflare = "Cloudflare"
    case aliyun = "阿里 DNS"
    case dnspod = "DNSPod"
    case google = "Google"

    var id: String { rawValue }

    var endpoint: String {
        switch self {
        case .cloudflare: return "https://cloudflare-dns.com/dns-query"
        case .aliyun: return "https://dns.alidns.com/resolve"
        case .dnspod: return "https://doh.pub/dns-query"
        case .google: return "https://dns.google/resolve"
        }
    }
}

struct IPGeoInfo {
    let ip: String
    let version: String
    let country: String
    let region: String
    let city: String
    let isp: String
    let org: String
    let asn: String
    let timezone: String
}

struct RDAPInfo {
    let rows: [(String, String)]
    let raw: String
}

enum NetError: LocalizedError {
    case badURL
    case badResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址格式不正确"
        case .badResponse: return "返回内容无法解析"
        case .server(let msg): return msg
        }
    }
}

// MARK: - 网络工具函数

enum NetTool {

    // MARK: 防止 continuation 被恢复两次

    private final class OnceFlag {
        private let lock = NSLock()
        private var done = false
        func trySet() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    // MARK: TCP 端口探测

    static func probeTCP(host: String, port: UInt16, timeout: TimeInterval = 1.5) async -> TCPProbeResult {
        let start = Date()
        let ok: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                cont.resume(returning: false)
                return
            }
            let flag = OnceFlag()
            let queue = DispatchQueue(label: "com.lifcyber.ruodian.tcpprobe")
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if flag.trySet() {
                        conn.cancel()
                        cont.resume(returning: true)
                    }
                case .failed(_), .waiting(_):
                    if flag.trySet() {
                        conn.cancel()
                        cont.resume(returning: false)
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if flag.trySet() {
                    conn.cancel()
                    cont.resume(returning: false)
                }
            }
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        return TCPProbeResult(host: host, port: port, open: ok, ms: ok ? ms : nil)
    }

    // MARK: 公网 IP

    static func fetchPublicIP(version: Int) async -> String? {
        let s = version == 6 ? "https://api6.ipify.org" : "https://api.ipify.org"
        guard let url = URL(string: s) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    // MARK: IP 归属地（ipwho.is）

    static func lookupIP(_ query: String = "") async throws -> IPGeoInfo {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = "https://ipwho.is/"
        if !q.isEmpty {
            guard let enc = q.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { throw NetError.badURL }
            s += enc
        }
        guard let url = URL(string: s) else { throw NetError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetError.badResponse }
        if let ok = obj["success"] as? Bool, ok == false {
            throw NetError.server((obj["message"] as? String) ?? "查询失败")
        }
        let conn = obj["connection"] as? [String: Any] ?? [:]
        let tz = obj["timezone"] as? [String: Any] ?? [:]
        return IPGeoInfo(
            ip: (obj["ip"] as? String) ?? q,
            version: (obj["type"] as? String) ?? "-",
            country: (obj["country"] as? String) ?? "-",
            region: (obj["region"] as? String) ?? "-",
            city: (obj["city"] as? String) ?? "-",
            isp: (conn["isp"] as? String) ?? "-",
            org: (conn["org"] as? String) ?? "-",
            asn: conn["asn"].map { "AS\($0)" } ?? "-",
            timezone: (tz["id"] as? String) ?? "-"
        )
    }

    // MARK: HTTP 检测

    static func normalizeURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        return URL(string: s)
    }

    static func probeHTTP(_ rawURL: String, timeout: TimeInterval = 12) async throws -> HTTPProbeResult {
        guard let url = normalizeURL(rawURL) else { throw NetError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) RuoDianToolbox/1.0", forHTTPHeaderField: "User-Agent")
        let start = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        guard let http = resp as? HTTPURLResponse else { throw NetError.badResponse }
        var headers: [(String, String)] = []
        for (k, v) in http.allHeaderFields {
            headers.append((String(describing: k), String(describing: v)))
        }
        headers.sort { $0.0.lowercased() < $1.0.lowercased() }
        return HTTPProbeResult(
            requestURL: url.absoluteString,
            finalURL: resp.url?.absoluteString ?? url.absoluteString,
            statusCode: http.statusCode,
            statusText: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
            timeMS: ms,
            byteCount: data.count,
            headers: headers
        )
    }

    // MARK: DNS over HTTPS 查询

    static func typeName(_ code: Int) -> String {
        switch code {
        case 1: return "A"
        case 2: return "NS"
        case 5: return "CNAME"
        case 6: return "SOA"
        case 12: return "PTR"
        case 15: return "MX"
        case 16: return "TXT"
        case 28: return "AAAA"
        case 33: return "SRV"
        case 43: return "DS"
        case 46: return "RRSIG"
        case 48: return "DNSKEY"
        case 52: return "TLSA"
        case 65: return "HTTPS"
        case 257: return "CAA"
        default: return "TYPE\(code)"
        }
    }

    static func statusText(_ code: Int) -> String {
        switch code {
        case 0: return "NOERROR 成功"
        case 1: return "FORMERR 格式错误"
        case 2: return "SERVFAIL 服务器故障"
        case 3: return "NXDOMAIN 域名不存在"
        case 5: return "REFUSED 被拒绝"
        default: return "状态码 \(code)"
        }
    }

    static func queryDNS(name: String, type: String, provider: DNSProvider, timeout: TimeInterval = 8) async throws -> DNSQueryResult {
        let domain = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty else { throw NetError.badURL }
        guard var comps = URLComponents(string: provider.endpoint) else { throw NetError.badURL }
        comps.queryItems = [
            URLQueryItem(name: "name", value: domain),
            URLQueryItem(name: "type", value: type)
        ]
        guard let url = comps.url else { throw NetError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        let start = Date()
        let (data, _) = try await URLSession.shared.data(for: req)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetError.badResponse }
        let status = (obj["Status"] as? Int) ?? -1
        let ad = (obj["AD"] as? Bool) ?? false
        var answers: [DNSAnswer] = []
        if let arr = obj["Answer"] as? [[String: Any]] {
            for a in arr {
                let n = (a["name"] as? String) ?? ""
                let t = (a["type"] as? Int) ?? 0
                let ttl = (a["TTL"] as? Int) ?? 0
                let d = a["data"].map { "\($0)" } ?? ""
                answers.append(DNSAnswer(name: n, type: typeName(t), ttl: ttl, data: d))
            }
        }
        return DNSQueryResult(provider: provider.rawValue, status: status, answers: answers, ms: ms, ad: ad)
    }

    // MARK: RDAP（Whois 的现代替代）

    static func rdapLookup(_ query: String) async throws -> RDAPInfo {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw NetError.badURL }
        let isIP = IPMath.parseIPv4(q) != nil || q.contains(":")
        var pathEnc = q
        if let enc = q.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) { pathEnc = enc }
        let s = isIP ? "https://rdap.org/ip/\(pathEnc)" : "https://rdap.org/domain/\(pathEnc)"
        guard let url = URL(string: s) else { throw NetError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("application/rdap+json, application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw NetError.server("未找到该域名/IP 的 RDAP 记录（HTTP \(http.statusCode)）")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetError.badResponse }
        var rows: [(String, String)] = []
        func add(_ k: String, _ v: String) {
            if !v.isEmpty { rows.append((k, v)) }
        }
        add("查询对象", q)
        if let name = obj["ldhName"] as? String { add("域名", name) }
        if let uname = obj["unicodeName"] as? String { add("Unicode 域名", uname) }
        if let handle = obj["handle"] as? String { add("Handle", handle) }
        if let name = obj["name"] as? String { add("名称", name) }
        if let type = obj["type"] as? String { add("类型", type) }
        if let start = obj["startAddress"] as? String { add("起始 IP", start) }
        if let end = obj["endAddress"] as? String { add("结束 IP", end) }
        if let country = obj["country"] as? String { add("国家/地区", country) }
        if let status = obj["status"] as? [String] {
            add("状态", status.joined(separator: "\n"))
        }
        var events: [String] = []
        if let evs = obj["events"] as? [[String: Any]] {
            for e in evs {
                let action = (e["eventAction"] as? String) ?? "event"
                let date = (e["eventDate"] as? String) ?? ""
                events.append("\(action): \(date)")
            }
        }
        if !events.isEmpty { add("事件", events.joined(separator: "\n")) }
        var nsList: [String] = []
        if let nss = obj["nameservers"] as? [[String: Any]] {
            for ns in nss {
                if let n = ns["ldhName"] as? String { nsList.append(n) }
            }
        }
        if !nsList.isEmpty { add("名称服务器", nsList.joined(separator: "\n")) }
        var entityNames: [String] = []
        if let ents = obj["entities"] as? [[String: Any]] {
            for ent in ents {
                let roles = (ent["roles"] as? [String]) ?? []
                var fn = ""
                if let vcard = ent["vcardArray"] as? [Any], vcard.count > 1,
                   let items = vcard[1] as? [Any] {
                    for it in items {
                        if let arr = it as? [Any], arr.count >= 4, (arr[0] as? String) == "fn" {
                            if let s = arr[3] as? String { fn = s }
                        }
                    }
                }
                if fn.isEmpty { fn = (ent["handle"] as? String) ?? "未知" }
                entityNames.append("\(roles.joined(separator: "/")): \(fn)")
            }
        }
        if !entityNames.isEmpty { add("相关方", entityNames.joined(separator: "\n")) }
        let raw = String(data: data, encoding: .utf8) ?? ""
        return RDAPInfo(rows: rows, raw: raw)
    }

    // MARK: 错误转中文提示

    static func describe(_ error: Error) -> String {
        if let e = error as? NetError { return e.localizedDescription }
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorTimedOut: return "请求超时"
        case NSURLErrorCannotFindHost: return "找不到主机（域名解析失败）"
        case NSURLErrorCannotConnectToHost: return "无法连接到主机（端口未开放或被拒绝）"
        case NSURLErrorNotConnectedToInternet: return "当前没有网络连接"
        case NSURLErrorNetworkConnectionLost: return "网络连接中断"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate: return "HTTPS 证书校验失败（自签证书或已过期）"
        default: return ns.localizedDescription
        }
    }
}