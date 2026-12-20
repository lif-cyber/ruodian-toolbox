import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - 摄像头专属识别（ONVIF / 海康 SADP / 大华 DHDiscover）

struct CameraDevice: Identifiable, Hashable {
    var id: String
    var ip: String
    var source: String
    var mac: String?
    var model: String?
    var vendor: String?
    var httpPort: UInt16?
    var rtspPort: UInt16?
    var servicePort: UInt16?
    var firmware: String?
    var serviceURL: String?
}

struct CameraDiscoveryOutcome {
    let devices: [CameraDevice]
    let notes: [String]
    let sentCount: Int
    let sendErrors: Int
}

enum CameraXML {
    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        let results = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        return results.compactMap { m in
            guard m.numberOfRanges > 1 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        matches(pattern, in: text).first
    }

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: "&amp;", with: "&")
        t = t.replacingOccurrences(of: "&lt;", with: "<")
        t = t.replacingOccurrences(of: "&gt;", with: ">")
        t = t.replacingOccurrences(of: "&quot;", with: "\"")
        return t
    }

    static func tag(_ name: String, in text: String) -> String? {
        guard let raw = firstMatch("<\(name)(?:\\s[^>]*)?>(.*?)</\(name)>", in: text) else { return nil }
        let v = clean(raw)
        return v.isEmpty ? nil : v
    }
}

enum OnvifParser {
    static func parse(_ data: Data, senderIP: String) -> [CameraDevice] {
        let xml = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let blocks = CameraXML.matches("<(?:[A-Za-z0-9]+:)?ProbeMatch[^>]*>(.*?)</(?:[A-Za-z0-9]+:)?ProbeMatch>", in: xml)
        guard !blocks.isEmpty else { return [] }
        var out: [CameraDevice] = []
        for block in blocks {
            let xaddrsRaw = CameraXML.tag("(?:[A-Za-z0-9]+:)?XAddrs", in: block) ?? ""
            let xaddrs = xaddrsRaw.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
            let firstURL = xaddrs.first(where: { $0.lowercased().hasPrefix("http") })
            var ip = senderIP
            var httpPort: UInt16? = nil
            if let s = firstURL, let comps = URLComponents(string: s), let host = comps.host {
                if IPMath.parseIPv4(host) != nil { ip = host }
                if comps.scheme?.lowercased() == "http" {
                    httpPort = UInt16(comps.port ?? 80)
                }
            }
            if ip.isEmpty { continue }
            let scopesRaw = CameraXML.tag("(?:[A-Za-z0-9]+:)?Scopes", in: block) ?? ""
            let scopes = scopesRaw.split(whereSeparator: { $0 == " " || $0 == "\n" }).map { String($0).removingPercentEncoding ?? String($0) }
            var vendor: String? = nil
            var name: String? = nil
            var hardware: String? = nil
            for sc in scopes {
                if sc.contains("/manufacturer/") { vendor = sc.components(separatedBy: "/manufacturer/").last }
                else if sc.contains("/hardware/") { hardware = sc.components(separatedBy: "/hardware/").last }
                else if sc.contains("/name/") { name = sc.components(separatedBy: "/name/").last }
            }
            if vendor == nil {
                let lower = scopesRaw.lowercased()
                if lower.contains("hikvision") { vendor = "海康" }
                else if lower.contains("dahua") { vendor = "大华" }
            }
            let model = hardware ?? name
            let endpoint = CameraXML.tag("(?:[A-Za-z0-9]+:)?Address", in: block)
            out.append(CameraDevice(
                id: "\(ip)|ONVIF",
                ip: ip,
                source: "ONVIF",
                mac: nil,
                model: model,
                vendor: vendor,
                httpPort: httpPort,
                rtspPort: nil,
                servicePort: nil,
                firmware: nil,
                serviceURL: firstURL ?? endpoint
            ))
        }
        return out
    }
}

enum SadpParser {
    static func normalizeMAC(_ s: String) -> String? {
        let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: ":")
            .uppercased()
        guard cleaned.filter({ $0 == ":" }).count == 5 else { return nil }
        return cleaned
    }

    static func parse(_ data: Data) -> [CameraDevice] {
        let xml = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var blocks = CameraXML.matches("<ProbeMatch[^>]*>(.*?)</ProbeMatch>", in: xml)
        if blocks.isEmpty && xml.lowercased().contains("ipv4address") { blocks = [xml] }
        var out: [CameraDevice] = []
        for block in blocks {
            guard let ip = CameraXML.tag("IPv4Address", in: block), IPMath.parseIPv4(ip) != nil else { continue }
            let mac = CameraXML.tag("MAC", in: block).flatMap { normalizeMAC($0) }
            let model = CameraXML.tag("DeviceDescription", in: block)
            let httpPort = CameraXML.tag("HttpPort", in: block).flatMap { UInt16($0) }
            let cmdPort = CameraXML.tag("CommandPort", in: block).flatMap { UInt16($0) }
            let rtspPort = CameraXML.tag("RtspPort", in: block).flatMap { UInt16($0) }
            let firmware = CameraXML.tag("SoftwareVersion", in: block)
            out.append(CameraDevice(
                id: "\(ip)|SADP",
                ip: ip,
                source: "SADP",
                mac: mac,
                model: model,
                vendor: "海康",
                httpPort: httpPort,
                rtspPort: rtspPort,
                servicePort: cmdPort,
                firmware: firmware,
                serviceURL: nil
            ))
        }
        return out
    }
}

enum DahuaParser {
    static func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func parse(_ data: Data, senderIP: String) -> [CameraDevice] {
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end else { return [] }
        let jsonStr = String(text[start...end])
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8))) as? [String: Any] else { return [] }
        let params = obj["params"] as? [String: Any] ?? [:]
        let info = params["deviceInfo"] as? [String: Any] ?? obj
        var ip = senderIP
        if let ipv4 = info["IPv4Address"] as? [String: Any], let s = ipv4["IPAddress"] as? String, IPMath.parseIPv4(s) != nil {
            ip = s
        }
        guard !ip.isEmpty else { return [] }
        var mac: String? = nil
        for key in ["MacAddress", "MAC", "Mac"] {
            if let s = info[key] as? String, let m = SadpParser.normalizeMAC(s) { mac = m; break }
        }
        if mac == nil, let s = obj["mac"] as? String, let m = SadpParser.normalizeMAC(s) { mac = m }
        let model = (info["DeviceType"] as? String) ?? (info["MachineName"] as? String)
        let httpPort = intValue(info["HttpPort"]).flatMap { UInt16(exactly: $0) }
        let rtspPort = intValue(info["RtspPort"]).flatMap { UInt16(exactly: $0) }
        let svcPort = intValue(info["Port"]).flatMap { UInt16(exactly: $0) }
        let version = info["Version"] as? String
        let manufacturer = (info["Manufacturer"] as? String) ?? "大华"
        return [CameraDevice(
            id: "\(ip)|DH",
            ip: ip,
            source: "大华",
            mac: mac,
            model: model,
            vendor: manufacturer,
            httpPort: httpPort,
            rtspPort: rtspPort,
            servicePort: svcPort,
            firmware: version,
            serviceURL: nil
        )]
    }
}

// MARK: - 探测引擎

enum CameraDiscoveryEngine {

    private static let dgramType: Int32 = {
        #if canImport(Darwin)
        return SOCK_DGRAM
        #else
        return Int32(SOCK_DGRAM.rawValue)
        #endif
    }()

    static let onvifProbeXML: String = {
        let uuid = UUID().uuidString
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl"><e:Header><w:MessageID>uuid:\(uuid)</w:MessageID><w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To><w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header><e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>
        """
    }()

    static let sadpProbeXML: String = {
        let uuid = UUID().uuidString
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?><Probe><Uuid>\(uuid)</Uuid><Types>inquiry</Types></Probe>"
    }()

    /// 合并同一 IP 的多个来源结果
    static func merge(_ list: [CameraDevice]) -> [CameraDevice] {
        var order: [String] = []
        var map: [String: CameraDevice] = [:]
        for d in list {
            let key = d.ip.isEmpty ? (d.mac ?? d.id) : d.ip
            if var e = map[key] {
                if e.mac == nil { e.mac = d.mac }
                if e.model == nil || (e.model?.isEmpty ?? true) { e.model = d.model }
                if e.vendor == nil || (e.vendor?.isEmpty ?? true) { e.vendor = d.vendor }
                if e.httpPort == nil { e.httpPort = d.httpPort }
                if e.rtspPort == nil { e.rtspPort = d.rtspPort }
                if e.servicePort == nil { e.servicePort = d.servicePort }
                if e.firmware == nil { e.firmware = d.firmware }
                if e.serviceURL == nil { e.serviceURL = d.serviceURL }
                if !e.source.contains(d.source) { e.source = e.source + " + " + d.source }
                map[key] = e
            } else {
                map[key] = d
                order.append(key)
            }
        }
        return order.compactMap { map[$0] }.sorted { ipNum($0.ip) < ipNum($1.ip) }
    }

    private static func ipNum(_ s: String) -> UInt32 {
        IPMath.parseIPv4(s) ?? UInt32.max
    }

    static func discover(hosts: [String], broadcastIPs: [String], timeout: TimeInterval = 2.6) async -> CameraDiscoveryOutcome {
        await Task.detached(priority: .userInitiated) {
            run(hosts: hosts, broadcastIPs: broadcastIPs, timeout: timeout)
        }.value
    }

    private static func bindSocket(port: UInt16) -> Int32 {
        let fd = socket(AF_INET, dgramType, 0)
        guard fd >= 0 else { return -1 }
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: 0)
        let brc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if brc != 0 {
            close(fd)
            return -1
        }
        let fl = fcntl(fd, F_GETFL, 0)
        if fl >= 0 { _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK) }
        return fd
    }

    private static func sendUDP(fd: Int32, host: String, port: UInt16, payload: [UInt8]) -> Bool {
        guard fd >= 0, let ipVal = IPMath.parseIPv4(host) else { return false }
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: ipVal.bigEndian)
        let sent = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, payload, payload.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return sent > 0
    }

    private static func run(hosts: [String], broadcastIPs: [String], timeout: TimeInterval) -> CameraDiscoveryOutcome {
        var devices: [CameraDevice] = []
        var notes: [String] = []
        var sentCount = 0
        var sendErrors = 0

        // 用系统分配的临时源端口收发：设备会把应答发回请求的源地址，避免占用固定端口冲突
        let onvifFD = bindSocket(port: 0)
        if onvifFD < 0 { notes.append("无法创建 ONVIF 探测套接字") }

        let sadpFD = bindSocket(port: 0)

        let dahuaFD = bindSocket(port: 0)

        defer {
            if onvifFD >= 0 { close(onvifFD) }
            if sadpFD >= 0 { close(sadpFD) }
            if dahuaFD >= 0 { close(dahuaFD) }
        }

        let onvifTargets = Array(Set(["239.255.255.250"] + broadcastIPs + hosts))
        let sadpTargets = Array(Set(["239.255.255.250"] + broadcastIPs + hosts))
        let dahuaTargets = Array(Set(broadcastIPs + hosts))

        let onvifBytes = Array(onvifProbeXML.utf8)
        let sadpBytes = Array(sadpProbeXML.utf8)
        let dahuaBytes: [UInt8] = [0xFF]

        func blastAll() {
            for h in onvifTargets {
                sentCount += 1
                if !sendUDP(fd: onvifFD, host: h, port: 3702, payload: onvifBytes) { sendErrors += 1 }
            }
            for h in sadpTargets {
                sentCount += 1
                if !sendUDP(fd: sadpFD, host: h, port: 37020, payload: sadpBytes) { sendErrors += 1 }
            }
            for h in dahuaTargets {
                sentCount += 1
                if !sendUDP(fd: dahuaFD, host: h, port: 37810, payload: dahuaBytes) { sendErrors += 1 }
            }
        }

        blastAll()
        let deadline = Date().addingTimeInterval(timeout)
        var resent = false
        var buf = [UInt8](repeating: 0, count: 16384)

        func drain(fd: Int32, proto: Int) {
            guard fd >= 0 else { return }
            while true {
                var src = sockaddr_in()
                var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = buf.withUnsafeMutableBytes { raw -> Int in
                    withUnsafeMutablePointer(to: &src) { sp in
                        sp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &srcLen)
                        }
                    }
                }
                if n <= 0 { break }
                let data = Data(buf[0..<n])
                let srcIP = IPMath.ipString(UInt32(bigEndian: src.sin_addr.s_addr))
                switch proto {
                case 0:
                    devices.append(contentsOf: OnvifParser.parse(data, senderIP: srcIP))
                case 1:
                    devices.append(contentsOf: SadpParser.parse(data))
                default:
                    devices.append(contentsOf: DahuaParser.parse(data, senderIP: srcIP))
                }
            }
        }

        while Date() < deadline {
            if !resent && deadline.timeIntervalSinceNow < timeout / 2 {
                resent = true
                blastAll()
            }
            var pfds: [pollfd] = []
            var protos: [Int] = []
            if onvifFD >= 0 { pfds.append(pollfd(fd: onvifFD, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)); protos.append(0) }
            if sadpFD >= 0 { pfds.append(pollfd(fd: sadpFD, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)); protos.append(1) }
            if dahuaFD >= 0 { pfds.append(pollfd(fd: dahuaFD, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)); protos.append(2) }
            if pfds.isEmpty { break }
            let remain = Int(deadline.timeIntervalSinceNow * 1000)
            let waitMs = Int32(max(1, min(120, remain)))
            let r = poll(&pfds, nfds_t(pfds.count), waitMs)
            if r > 0 {
                for (i, p) in pfds.enumerated() where (Int32(p.revents) & Int32(POLLIN)) != 0 {
                    drain(fd: p.fd, proto: protos[i])
                }
            }
        }

        let merged = merge(devices)
        if sendErrors > 0 {
            notes.append("有 \(sendErrors) 次广播/组播发送被系统拦截（iOS 对组播有限制），已改用逐个地址单播探测；只响应广播的设备可能搜不到。")
        }
        if merged.isEmpty {
            notes.append("没有发现支持 ONVIF / SADP / 大华的摄像头。请确认手机和摄像头在同一网段；部分设备只响应组播广播，在 iOS 上可能识别不到。")
        }
        return CameraDiscoveryOutcome(devices: merged, notes: notes, sentCount: sentCount, sendErrors: sendErrors)
    }
}