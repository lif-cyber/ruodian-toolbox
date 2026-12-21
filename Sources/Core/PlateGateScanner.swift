import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CoreFoundation)
import CoreFoundation
#endif

struct PlateGateScanOutcome {
    let devices: [PlateGateDevice]
    let notes: [String]
    let scannedHosts: Int
    let openPortCount: Int
}

#if canImport(Darwin)
private final class PlateGateTrustDelegate: NSObject, URLSessionDelegate {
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

private struct PlateGatePortHit: Sendable {
    let ip: String
    let port: UInt16
}

private struct PlateGateFetchedPage {
    let status: Int
    let server: String?
    let finalURL: URL?
    let body: String
    let contentType: String?
}

enum PlateGateScanner {

    private static let hostBatchSize = 28
    private static let webBatchSize = 24

    private static let webSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.4
        config.timeoutIntervalForResource = 3.4
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        #if canImport(Darwin)
        return URLSession(configuration: config, delegate: PlateGateTrustDelegate(), delegateQueue: nil)
        #else
        return URLSession(configuration: config)
        #endif
    }()

    /// 扫描一段 IP 范围内的网页端口，并按页面/端口特征识别车牌识别相机、道闸或停车管理后台
    static func scan(hosts: [String], ports: [UInt16], progress: @escaping @MainActor (Double, String) -> Void) async -> PlateGateScanOutcome {
        var uniquePorts: [UInt16] = []
        for p in ports where p > 0 && !uniquePorts.contains(p) { uniquePorts.append(p) }
        let scanPorts = uniquePorts.isEmpty ? PlateGateVendors.defaultPorts : uniquePorts
        let totalHosts = hosts.count
        guard totalHosts > 0 else {
            return PlateGateScanOutcome(devices: [], notes: ["扫描范围为空，请检查起始/结束 IP。"], scannedHosts: 0, openPortCount: 0)
        }

        // 第 1 步：TCP 端口探测
        var hits: [PlateGatePortHit] = []
        var idx = 0
        while idx < totalHosts {
            let upper = min(idx + hostBatchSize, totalHosts)
            let batch = Array(hosts[idx..<upper])
            let portList = scanPorts
            let found: [PlateGatePortHit] = await withTaskGroup(of: PlateGatePortHit?.self) { group in
                for ip in batch {
                    for p in portList {
                        group.addTask {
                            let r = await NetTool.probeTCP(host: ip, port: p, timeout: 0.75)
                            return r.open ? PlateGatePortHit(ip: ip, port: p) : nil
                        }
                    }
                }
                var arr: [PlateGatePortHit] = []
                for await item in group {
                    if let h = item { arr.append(h) }
                }
                return arr
            }
            hits.append(contentsOf: found)
            idx = upper
            let frac = 0.55 * Double(idx) / Double(totalHosts)
            await progress(frac, "第 1/2 步：扫描网页端口（\(idx)/\(totalHosts) 台）…")
        }

        if hits.isEmpty {
            return PlateGateScanOutcome(
                devices: [],
                notes: ["扫描了 \(totalHosts) 台设备的 \(scanPorts.count) 个网页端口，没有发现开放端口。请确认手机和道闸/车牌相机在同一网段，或把设备实际管理端口填进「探测端口」再扫一次。"],
                scannedHosts: totalHosts,
                openPortCount: 0
            )
        }

        // 按 IP 数值、端口顺序排序；同 IP 同端口去重
        var seenHit = Set<String>()
        let uniqueHits = hits.filter { seenHit.insert("\($0.ip):\($0.port)").inserted }
        let sortedHits = uniqueHits.sorted { a, b in
            let ia = IPMath.parseIPv4(a.ip) ?? UInt32.max
            let ib = IPMath.parseIPv4(b.ip) ?? UInt32.max
            if ia != ib { return ia < ib }
            return a.port < b.port
        }

        // 第 2 步：抓取网页并识别厂家
        var devices: [PlateGateDevice] = []
        var wIdx = 0
        while wIdx < sortedHits.count {
            let upper = min(wIdx + webBatchSize, sortedHits.count)
            let batch = Array(sortedHits[wIdx..<upper])
            let found: [PlateGateDevice] = await withTaskGroup(of: PlateGateDevice?.self) { group in
                for h in batch {
                    group.addTask { await probeWeb(ip: h.ip, port: h.port) }
                }
                var arr: [PlateGateDevice] = []
                for await item in group {
                    if let d = item { arr.append(d) }
                }
                return arr
            }
            devices.append(contentsOf: found)
            wIdx = upper
            let frac = 0.55 + 0.45 * Double(wIdx) / Double(sortedHits.count)
            await progress(frac, "第 2/2 步：识别车牌/道闸厂家（\(wIdx)/\(sortedHits.count) 个网页服务）…")
        }

        // 去重（同一 IP 多端口都识别为设备时保留先出现的；同 id 只留一条）
        var seenDev = Set<String>()
        let uniqueDevices = devices.filter { seenDev.insert($0.id).inserted }
        let ordered = uniqueDevices.sorted { a, b in
            let ia = IPMath.parseIPv4(a.ip) ?? UInt32.max
            let ib = IPMath.parseIPv4(b.ip) ?? UInt32.max
            if ia != ib { return ia < ib }
            return a.port < b.port
        }

        var notes: [String] = []
        if ordered.isEmpty {
            notes.append("扫到 \(sortedHits.count) 个开放网页端口，但没有识别出车牌识别/道闸设备。可能原因：设备网页是纯 JS/插件页、没有暴露厂商字样，或端口不是常见网页端口。可以先点「仅打开后台」手动查看，或把实际管理端口填入后再扫。")
        } else {
            notes.append("已按网页标题、正文关键词、Server 头和常见端口识别厂家；同一台设备若有多个网页端口会分别列出，点进去后如页面不对可在地址菜单里换地址。")
        }
        return PlateGateScanOutcome(devices: ordered, notes: notes, scannedHosts: totalHosts, openPortCount: sortedHits.count)
    }

    // MARK: - 网页抓取与识别

    private static func scheme(for port: UInt16) -> String {
        (port == 443 || port == 8443) ? "https" : "http"
    }

    private static func fetchPage(url: URL) async -> PlateGateFetchedPage? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 2.4
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) RuoDianToolbox/1.8 PlateGateScan", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await webSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            let prefix = data.prefix(96 * 1024)
            let ct = http.value(forHTTPHeaderField: "Content-Type")
            let body = decodeBody(Data(prefix), contentType: ct)
            return PlateGateFetchedPage(
                status: http.statusCode,
                server: http.value(forHTTPHeaderField: "Server"),
                finalURL: resp.url ?? url,
                body: body,
                contentType: ct
            )
        } catch {
            return nil
        }
    }

    private static func decodeBody(_ data: Data, contentType: String?) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let ct = (contentType ?? "").lowercased()
        #if canImport(CoreFoundation)
        let gbRaw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if ct.contains("gbk") || ct.contains("gb2312") || ct.contains("gb18030") {
            if let s = String(data: data, encoding: String.Encoding(rawValue: gbRaw)) { return s }
        }
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbRaw)) { return s }
        #endif
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    private static func looksLikeHTML(_ page: PlateGateFetchedPage) -> Bool {
        let ct = (page.contentType ?? "").lowercased()
        let b = page.body.lowercased()
        if ct.contains("html") || ct.contains("xhtml") { return true }
        return b.contains("<html") || b.contains("<!doctype html") || b.contains("<form") || b.contains("<input") || b.contains("<script") || b.contains("<body")
    }

    private static func probeWeb(ip: String, port: UInt16) async -> PlateGateDevice? {
        let sch = scheme(for: port)
        guard let baseURL = URL(string: "\(sch)://\(ip):\(port)/") else { return nil }
        var page = await fetchPage(url: baseURL)

        // 有些停车管理平台根路径是 404，但 /kt_login/index.aspx 是登录页
        if port == 8080 {
            let rootBody = page?.body.lowercased() ?? ""
            if page == nil || (!rootBody.contains("kt_login") && !rootBody.contains("科拓") && !rootBody.contains("车牌")) {
                if let ktURL = URL(string: "http://\(ip):\(port)/kt_login/index.aspx"), let kt = await fetchPage(url: ktURL) {
                    let ktBody = kt.body.lowercased()
                    if ktBody.contains("kt_login") || ktBody.contains("科拓") || ktBody.contains("keytop") {
                        page = kt
                    }
                }
            }
        }

        guard let p = page, looksLikeHTML(p), !p.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard p.status < 500 else { return nil }
        let title = WebPageClassifier.title(in: p.body)
        if let dev = PlateGateVendors.makeDevice(ip: ip, port: port, scheme: sch, title: title, server: p.server, url: p.finalURL, body: p.body) {
            return dev
        }
        return nil
    }
}