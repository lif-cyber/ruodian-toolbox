import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - RTSP 取流测试（OPTIONS / DESCRIBE）

struct RtspTrack: Identifiable, Hashable {
    let id: String
    let media: String        // video / audio
    let encoding: String     // H264 / H265 / PCMA ...
    let clock: String?
    let control: String?

    var mediaText: String { media.lowercased() == "video" ? "视频" : (media.lowercased() == "audio" ? "音频" : media) }
}

struct RtspResponse {
    let status: Int
    let reason: String
    let headers: [String: String]   // 小写 key
    let body: String
}

enum RtspResponseParser {
    static func headerEnd(in data: Data) -> Range<Data.Index>? {
        data.range(of: Data([0x0d, 0x0a, 0x0d, 0x0a]))
    }

    static func parse(_ data: Data) -> RtspResponse? {
        guard let sep = headerEnd(in: data) else { return nil }
        let headData = data.subdata(in: data.startIndex..<sep.lowerBound)
        let head = String(data: headData, encoding: .utf8) ?? String(decoding: headData, as: UTF8.self)
        let bodyData = data.subdata(in: sep.upperBound..<data.endIndex)
        let body = String(data: bodyData, encoding: .utf8) ?? String(decoding: bodyData, as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2, parts[0].hasPrefix("RTSP/"), let code = Int(parts[1]) else { return nil }
        let reason = parts.count >= 3 ? parts[2] : ""
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[k] = v
        }
        return RtspResponse(status: code, reason: reason, headers: headers, body: body)
    }
}

enum RtspSDPParser {
    static func parse(_ sdp: String) -> [RtspTrack] {
        let lines = sdp.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var tracks: [RtspTrack] = []
        var currentMedia: String? = nil
        var currentPayloads: [String] = []
        var rtpmap: [String: (encoding: String, clock: String?)] = [:]
        var currentControl: String? = nil
        var index = 0

        func flush() {
            guard let media = currentMedia else { return }
            var enc = media.uppercased()
            var clock: String? = nil
            for p in currentPayloads {
                if let m = rtpmap[p] {
                    enc = m.encoding
                    clock = m.clock
                    break
                }
            }
            if let m = rtpmap.values.first, currentPayloads.isEmpty {
                enc = m.encoding
                clock = m.clock
            }
            tracks.append(RtspTrack(id: "track-\(index)", media: media, encoding: enc, clock: clock, control: currentControl))
            index += 1
        }

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("m=") {
                flush()
                currentMedia = nil
                currentPayloads = []
                currentControl = nil
                let rest = String(line.dropFirst(2))
                let parts = rest.split(separator: " ").map(String.init)
                if parts.count >= 1 { currentMedia = parts[0] }
                if parts.count > 3 { currentPayloads = Array(parts.dropFirst(3)) }
            } else if line.hasPrefix("a=rtpmap:") {
                let rest = String(line.dropFirst(9))
                let parts = rest.split(separator: " ").map(String.init)
                if parts.count >= 2 {
                    let payload = parts[0]
                    let encParts = parts[1].split(separator: "/").map(String.init)
                    if let name = encParts.first {
                        rtpmap[payload] = (name.uppercased(), encParts.count > 1 ? encParts[1] : nil)
                    }
                }
            } else if line.hasPrefix("a=control:") {
                currentControl = String(line.dropFirst(10))
            }
        }
        flush()
        return tracks
    }
}

// MARK: - 纯 Swift MD5（Linux 自测也能用）

enum MD5Hash {
    private static let s: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
    ]

    private static let k: [UInt32] = (0..<64).map { i in
        UInt32(truncatingIfNeeded: Int64(abs(sin(Double(i + 1))) * 4294967296.0))
    }

    static func hex(_ input: String) -> String {
        md5Hex(Array(input.utf8))
    }

    static func md5Hex(_ input: [UInt8]) -> String {
        var msg = input
        let bitLen = UInt64(input.count) * 8
        msg.append(0x80)
        while msg.count % 64 != 56 { msg.append(0) }
        for i in 0..<8 { msg.append(UInt8(truncatingIfNeeded: bitLen >> UInt64(8 * i))) }

        var a0: UInt32 = 0x67452301
        var b0: UInt32 = 0xefcdab89
        var c0: UInt32 = 0x98badcfe
        var d0: UInt32 = 0x10325476

        var chunk = [UInt32](repeating: 0, count: 16)
        var offset = 0
        while offset < msg.count {
            for i in 0..<16 {
                let b = offset + i * 4
                chunk[i] = UInt32(msg[b]) | (UInt32(msg[b + 1]) << 8) | (UInt32(msg[b + 2]) << 16) | (UInt32(msg[b + 3]) << 24)
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                var f: UInt32
                var g: Int
                if i < 16 {
                    f = (b & c) | (~b & d); g = i
                } else if i < 32 {
                    f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                } else if i < 48 {
                    f = b ^ c ^ d; g = (3 * i + 5) % 16
                } else {
                    f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ k[i] &+ chunk[g]
                a = d
                d = c
                c = b
                b = b &+ ((f << s[i]) | (f >> (32 - s[i])))
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
            offset += 64
        }
        var out: [UInt8] = []
        out.reserveCapacity(16)
        for v in [a0, b0, c0, d0] {
            for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: v >> UInt32(8 * i))) }
        }
        return out.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 认证

enum RtspAuth {
    case none
    case basic(user: String, pass: String)
    case digest(user: String, pass: String, challenge: String, method: String, uri: String, cnonce: String, nc: String)

    var modeName: String {
        switch self {
        case .none: return "无认证"
        case .basic: return "Basic"
        case .digest: return "Digest"
        }
    }

    var headerValue: String? {
        switch self {
        case .none:
            return nil
        case .basic(let user, let pass):
            let raw = "\(user):\(pass)"
            return "Basic " + Data(raw.utf8).base64EncodedString()
        case .digest(let user, let pass, let challenge, let method, let uri, let cnonce, let nc):
            return RtspAuth.digestHeader(challenge: challenge, username: user, password: pass, method: method, uri: uri, cnonce: cnonce, nc: nc)
        }
    }

    /// 解析 WWW-Authenticate 头，生成下一次请求用的认证信息
    static func make(from challengeHeader: String, username: String, password: String, method: String, uri: String, cnonce: String, nc: String = "00000001") -> RtspAuth? {
        let trimmed = challengeHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("basic") {
            guard !username.isEmpty else { return nil }
            return .basic(user: username, pass: password)
        }
        if lower.hasPrefix("digest") {
            guard !username.isEmpty else { return nil }
            return .digest(user: username, pass: password, challenge: trimmed, method: method, uri: uri, cnonce: cnonce, nc: nc)
        }
        return nil
    }

    /// 从 Digest challenge 中解析 key=value 参数
    static func parseChallenge(_ challenge: String) -> [String: String] {
        var out: [String: String] = [:]
        let body = challenge.replacingOccurrences(of: "Digest", with: "", options: [.caseInsensitive])
        let pattern = "([A-Za-z0-9_-]+)\\s*=\\s*(?:\"([^\"]*)\"|([^,\\s]*))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return out }
        let ns = body as NSString
        for m in regex.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            let quoted = m.range(at: 2)
            let bare = m.range(at: 3)
            if quoted.location != NSNotFound {
                out[key] = ns.substring(with: quoted)
            } else if bare.location != NSNotFound {
                out[key] = ns.substring(with: bare)
            }
        }
        return out
    }

    static func digestHeader(challenge: String, username: String, password: String, method: String, uri: String, cnonce: String, nc: String) -> String? {
        let p = parseChallenge(challenge)
        guard let realm = p["realm"], let nonce = p["nonce"] else { return nil }
        let algorithm = (p["algorithm"] ?? "MD5").uppercased()
        let qopRaw = p["qop"] ?? ""
        let qopList = qopRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let qop: String? = qopList.contains("auth") ? "auth" : nil
        var ha1 = MD5Hash.hex("\(username):\(realm):\(password)")
        if algorithm.hasPrefix("MD5-SESS") {
            ha1 = MD5Hash.hex("\(ha1):\(nonce):\(cnonce)")
        }
        let ha2 = MD5Hash.hex("\(method):\(uri)")
        let response: String
        if let q = qop {
            response = MD5Hash.hex("\(ha1):\(nonce):\(nc):\(cnonce):\(q):\(ha2)")
        } else {
            response = MD5Hash.hex("\(ha1):\(nonce):\(ha2)")
        }
        var parts: [String] = []
        parts.append("username=\"\(username)\"")
        parts.append("realm=\"\(realm)\"")
        parts.append("nonce=\"\(nonce)\"")
        parts.append("uri=\"\(uri)\"")
        parts.append("algorithm=\(algorithm)")
        parts.append("response=\"\(response)\"")
        if let opaque = p["opaque"] { parts.append("opaque=\"\(opaque)\"") }
        if let q = qop {
            parts.append("qop=\(q)")
            parts.append("nc=\(nc)")
            parts.append("cnonce=\"\(cnonce)\"")
        }
        return "Digest " + parts.joined(separator: ", ")
    }
}

// MARK: - 连接与错误

enum RtspError: LocalizedError {
    case badURL(String)
    case socket(String)
    case connect(String)
    case timeout
    case closed
    case badResponse(String)
    case unauthorized(String)
    case describeFailed(Int, String)
    case emptySDP

    var errorDescription: String? {
        switch self {
        case .badURL(let s): return "RTSP 地址格式不对：\(s)"
        case .socket(let s): return "创建网络连接失败：\(s)"
        case .connect(let s): return "连不上设备：\(s)"
        case .timeout: return "等待设备响应超时（设备不可达或端口不对）"
        case .closed: return "设备关闭了连接"
        case .badResponse(let s): return "设备返回了无法识别的数据：\(s)"
        case .unauthorized(let s): return s
        case .describeFailed(let code, let reason): return "DESCRIBE 失败：\(code) \(reason)"
        case .emptySDP: return "DESCRIBE 成功，但没有返回 SDP 流信息（设备可能未开放 RTSP 或需要换通道路径）"
        }
    }
}

struct RtspProbeResult {
    let url: String
    let authMode: String
    let tracks: [RtspTrack]
    let server: String?
    let session: String?
    let sdp: String
    let steps: [String]
}

enum RtspClient {

    /// 把用户输入的地址规范成 rtsp://host[:port]/path
    static func normalizeURL(_ input: String) -> (full: String, host: String, port: UInt16, uri: String, user: String?, pass: String?)? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("rtsp://") { s = "rtsp://" + s }
        guard let comps = URLComponents(string: s), let host = comps.host, !host.isEmpty else { return nil }
        let port: UInt16 = comps.port.flatMap { UInt16(exactly: $0) } ?? 554
        let user: String? = comps.user
        let pass: String? = comps.password
        var path = comps.percentEncodedPath
        if path.isEmpty { path = "/" }
        var uri = "rtsp://\(host)"
        if port != 554 { uri += ":\(port)" }
        uri += path
        if let q = comps.percentEncodedQuery, !q.isEmpty { uri += "?\(q)" }
        return (s, host, port, uri, user, pass)
    }

    static func probe(urlString: String, username: String, password: String, timeout: TimeInterval = 5) async -> Result<RtspProbeResult, RtspError> {
        await Task.detached(priority: .userInitiated) { () -> Result<RtspProbeResult, RtspError> in
            do {
                return .success(try probeSync(urlString: urlString, username: username, password: password, timeout: timeout))
            } catch let e as RtspError {
                return .failure(e)
            } catch {
                return .failure(.badResponse("\(error)"))
            }
        }.value
    }

    private static func buildRequest(method: String, uri: String, cseq: Int, authHeader: String?, accept: String?) -> Data {
        var lines: [String] = []
        lines.append("\(method) \(uri) RTSP/1.0")
        lines.append("CSeq: \(cseq)")
        lines.append("User-Agent: RuoDianToolbox/1.4")
        if let a = accept { lines.append("Accept: \(a)") }
        if let h = authHeader { lines.append("Authorization: \(h)") }
        lines.append("\r\n")
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    private static func probeSync(urlString: String, username: String, password: String, timeout: TimeInterval) throws -> RtspProbeResult {
        guard let parsed = normalizeURL(urlString) else { throw RtspError.badURL(urlString) }
        let user = username.isEmpty ? (parsed.user ?? "") : username
        let pass = password.isEmpty ? (parsed.pass ?? "") : password
        let host = parsed.host
        let port = parsed.port
        let baseURI = "rtsp://\(host)\(port != 554 ? ":\(port)" : "")/"
        let uri = parsed.uri

        let conn = try RtspConnection(host: host, port: port, timeout: timeout)
        defer { conn.close() }

        var cseq = 1
        var steps: [String] = []
        var authHeader: String? = nil
        var authModeName = "无认证"
        let cnonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))

        // 1) OPTIONS —— 探测认证方式与服务器
        let optReq = buildRequest(method: "OPTIONS", uri: baseURI, cseq: cseq, authHeader: nil, accept: nil)
        cseq += 1
        var optResp = try conn.request(optReq)
        if optResp.status == 401, let challenge = optResp.headers["www-authenticate"] {
            if let auth = RtspAuth.make(from: challenge, username: user, password: pass, method: "OPTIONS", uri: baseURI, cnonce: cnonce), let h = auth.headerValue {
                authModeName = auth.modeName
                authHeader = h
                let retry = buildRequest(method: "OPTIONS", uri: baseURI, cseq: cseq, authHeader: h, accept: nil)
                cseq += 1
                optResp = try conn.request(retry)
                steps.append("OPTIONS：需要 \(auth.modeName) 认证 → 带账号重试 \(optResp.status) \(optResp.reason)")
            } else {
                steps.append("OPTIONS：401 需要认证（未填账号密码）")
            }
        } else if optResp.status == 200 {
            steps.append("OPTIONS：200 OK（支持 RTSP）")
        } else {
            steps.append("OPTIONS：\(optResp.status) \(optResp.reason)")
        }

        // 2) DESCRIBE —— 取 SDP
        let reqAuth = authHeader
        var didAuthRetry = false
        var descResp = try conn.request(buildRequest(method: "DESCRIBE", uri: uri, cseq: cseq, authHeader: reqAuth, accept: "application/sdp"))
        cseq += 1
        if descResp.status == 401 {
            let challenge = descResp.headers["www-authenticate"] ?? ""
            if user.isEmpty {
                let mode = challenge.lowercased().hasPrefix("digest") ? "Digest" : (challenge.lowercased().hasPrefix("basic") ? "Basic" : "认证")
                throw RtspError.unauthorized("DESCRIBE 返回 401，需要 \(mode) 用户名和密码")
            }
            guard let auth = RtspAuth.make(from: challenge, username: user, password: pass, method: "DESCRIBE", uri: uri, cnonce: cnonce),
                  let h = auth.headerValue else {
                throw RtspError.unauthorized("无法解析认证方式：\(challenge)")
            }
            authModeName = auth.modeName
            steps.append("DESCRIBE：401 → 用 \(auth.modeName) 认证重试")
            didAuthRetry = true
            descResp = try conn.request(buildRequest(method: "DESCRIBE", uri: uri, cseq: cseq, authHeader: h, accept: "application/sdp"))
            cseq += 1
            if descResp.status == 401 {
                throw RtspError.unauthorized("用户名或密码不对（\(auth.modeName)）")
            }
        }
        if descResp.status != 200 {
            throw RtspError.describeFailed(descResp.status, descResp.reason)
        }
        if !didAuthRetry {
            steps.append("DESCRIBE：200 OK（\(authModeName)）")
        } else {
            steps.append("DESCRIBE：重试后 200 OK")
        }
        let tracks = RtspSDPParser.parse(descResp.body)
        guard !tracks.isEmpty else { throw RtspError.emptySDP }
        let summary = tracks.map { "\($0.mediaText) \($0.encoding)" }.joined(separator: "、")
        steps.append("解析到 \(tracks.count) 路流：\(summary)")
        let server = descResp.headers["server"]
        let session = descResp.headers["session"]
        return RtspProbeResult(url: parsed.full, authMode: authModeName, tracks: tracks, server: server, session: session, sdp: descResp.body, steps: steps)
    }
}

enum RtspStreamEvent {
    case response(RtspResponse)
    case interleaved(channel: Int, data: Data)
}

final class RtspConnection {
    private var fd: Int32 = -1
    private var buffer = Data()
    private var pendingEvents: [RtspStreamEvent] = []
    private let timeout: TimeInterval

    init(host: String, port: UInt16, timeout: TimeInterval) throws {
        self.timeout = timeout
        guard let ipVal = IPMath.parseIPv4(host) else { throw RtspError.badURL("主机不是 IPv4 地址：\(host)") }
        let t = RtspClientStream.streamType
        let s = socket(AF_INET, t, 0)
        guard s >= 0 else { throw RtspError.socket(String(cString: strerror(errno))) }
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
                let msg = String(cString: strerror(errno))
                _ = GlibcOrDarwinClose(fd); fd = -1
                throw RtspError.connect("\(host):\(port) \(msg)")
            }
            var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLOUT)), revents: 0)
            let pr = poll(&pfd, 1, Int32(timeout * 1000))
            if pr <= 0 {
                _ = GlibcOrDarwinClose(fd); fd = -1
                throw pr == 0 ? RtspError.timeout : RtspError.connect(String(cString: strerror(errno)))
            }
            var soErr: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
            if soErr != 0 {
                _ = GlibcOrDarwinClose(fd); fd = -1
                throw RtspError.connect("\(host):\(port) \(String(cString: strerror(soErr)))")
            }
        }
        if fl >= 0 { _ = fcntl(fd, F_SETFL, fl) }
    }

    func close() {
        if fd >= 0 { _ = GlibcOrDarwinClose(fd); fd = -1 }
    }

    /// 直接发送原始请求（用于 PLAY 之后的保活 / TEARDOWN）
    func sendRaw(_ data: Data) throws {
        try writeAll(data)
    }

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            let sendFlags: Int32 = {
                #if canImport(Darwin)
                return 0
                #else
                return Int32(MSG_NOSIGNAL)
                #endif
            }()
            while sent < data.count {
                let n = send(fd, base + sent, data.count - sent, sendFlags)
                if n > 0 { sent += n; continue }
                if n < 0 && errno == EINTR { continue }
                if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLOUT)), revents: 0)
                    let pr = poll(&pfd, 1, Int32(timeout * 1000))
                    if pr > 0 { continue }
                    throw RtspError.timeout
                }
                throw RtspError.connect(String(cString: strerror(errno)))
            }
        }
    }

    /// 发送一条请求并读取对应的 RTSP 响应；期间收到的 $ 交织帧会暂存，供后续流式读取
    func request(_ request: Data) throws -> RtspResponse {
        try writeAll(request)
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { throw RtspError.timeout }
            guard let ev = try readEvent(timeout: remain) else { throw RtspError.timeout }
            if case .response(let resp) = ev { return resp }
            pendingEvents.append(ev)
        }
    }

    /// 读取下一个事件：RTSP 响应或 $ 交织帧（RTP/RTCP）；超时返回 nil
    func readEvent(timeout: TimeInterval) throws -> RtspStreamEvent? {
        if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let ev = try extractEvent() { return ev }
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { return nil }
            var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)
            let pr = poll(&pfd, 1, Int32(max(1, min(remain, 60) * 1000)))
            if pr == 0 { return nil }
            if pr < 0 {
                if errno == EINTR { continue }
                throw RtspError.closed
            }
            var chunk = [UInt8](repeating: 0, count: 32768)
            let n = recv(fd, &chunk, chunk.count, 0)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                throw RtspError.closed
            } else {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                throw RtspError.closed
            }
        }
    }

    private func extractEvent() throws -> RtspStreamEvent? {
        if buffer.isEmpty { return nil }
        if buffer.first == 0x24 {
            // RTSP 交织帧：$ + 1字节通道 + 2字节长度 + 负载
            guard buffer.count >= 4 else { return nil }
            let channel = Int(buffer[buffer.startIndex + 1])
            let len = (Int(buffer[buffer.startIndex + 2]) << 8) | Int(buffer[buffer.startIndex + 3])
            if buffer.count < 4 + len { return nil }
            let start = buffer.startIndex + 4
            let payload = buffer.subdata(in: start..<(start + len))
            buffer.removeFirst(4 + len)
            return .interleaved(channel: channel, data: payload)
        }
        guard let sep = RtspResponseParser.headerEnd(in: buffer) else { return nil }
        let head = String(data: buffer.subdata(in: buffer.startIndex..<sep.lowerBound), encoding: .utf8) ?? ""
        var contentLength = 0
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if k == "content-length" {
                    contentLength = Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)) ?? 0
                }
            }
        }
        let total = buffer.distance(from: buffer.startIndex, to: sep.upperBound) + contentLength
        guard buffer.count >= total else { return nil }
        let msgData = buffer.subdata(in: buffer.startIndex..<buffer.index(buffer.startIndex, offsetBy: total))
        buffer.removeFirst(total)
        guard let resp = RtspResponseParser.parse(msgData) else {
            throw RtspError.badResponse(String(decoding: msgData.prefix(120), as: UTF8.self))
        }
        return .response(resp)
    }
}

enum RtspClientStream {
    static let streamType: Int32 = {
        #if canImport(Darwin)
        return SOCK_STREAM
        #else
        return Int32(SOCK_STREAM.rawValue)
        #endif
    }()
}

#if canImport(Darwin)
@inline(__always) private func GlibcOrDarwinClose(_ fd: Int32) -> Int32 { Darwin.close(fd) }
#else
@inline(__always) private func GlibcOrDarwinClose(_ fd: Int32) -> Int32 { Glibc.close(fd) }
#endif