import Foundation

// MARK: - RTSP 实时取流用到的纯 Swift 解析（SDP / RTP / H.264 / H.265）
// 不依赖 UIKit / VideoToolbox，Linux 上也能编译自测。

enum RtspVideoCodec: String {
    case h264 = "H264"
    case hevc = "H265"

    var displayName: String { self == .h264 ? "H.264" : "H.265" }
}

struct RtspMediaTrack: Hashable {
    let media: String          // video / audio / application ...
    let payloadType: Int
    let encoding: String       // H264 / H265 / PCMA ...
    let clockRate: Int
    let control: String?
    let fmtp: String?

    var codec: RtspVideoCodec? {
        guard media.lowercased() == "video" else { return nil }
        let e = encoding.uppercased()
        if e == "H264" { return .h264 }
        if e == "H265" || e == "HEVC" { return .hevc }
        return nil
    }

    var isSupportedVideo: Bool { codec != nil }
}

enum RtspMediaSDP {

    /// 解析 SDP，返回每个媒体轨道（含编码、payload type、fmtp、control）
    static func parse(_ sdp: String) -> [RtspMediaTrack] {
        let lines = sdp.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        struct Section {
            var media: String
            var payloads: [String]
            var rtpmap: [String: (encoding: String, clock: Int)] = [:]
            var fmtp: [String: String] = [:]
            var control: String? = nil
        }

        var rawSections: [Section] = []
        var current: Section? = nil

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("m=") {
                if let s = current { rawSections.append(s) }
                let parts = String(line.dropFirst(2)).split(separator: " ").map(String.init)
                guard let media = parts.first, !media.isEmpty else { current = nil; continue }
                current = Section(media: media, payloads: parts.count > 3 ? Array(parts.dropFirst(3)) : [])
                continue
            }
            guard current != nil else { continue }
            if line.hasPrefix("a=rtpmap:") {
                let rest = String(line.dropFirst(9))
                let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    let encParts = parts[1].split(separator: "/").map(String.init)
                    if let name = encParts.first {
                        let clock = encParts.count > 1 ? (Int(encParts[1]) ?? 90000) : 90000
                        current!.rtpmap[parts[0]] = (name.uppercased(), clock)
                    }
                }
            } else if line.hasPrefix("a=fmtp:") {
                let rest = String(line.dropFirst(7))
                if let space = rest.firstIndex(of: " ") {
                    let pt = String(rest[..<space]).trimmingCharacters(in: .whitespaces)
                    let params = String(rest[rest.index(after: space)...]).trimmingCharacters(in: .whitespaces)
                    current!.fmtp[pt] = params
                }
            } else if line.hasPrefix("a=control:") {
                let c = String(line.dropFirst(10)).trimmingCharacters(in: .whitespaces)
                if !c.isEmpty { current!.control = c }
            }
        }
        if let s = current { rawSections.append(s) }

        var out: [RtspMediaTrack] = []
        for s in rawSections {
            guard !s.media.isEmpty else { continue }
            var picked: String? = s.payloads.first { p in
                guard let m = s.rtpmap[p] else { return false }
                let e = m.encoding.uppercased()
                return e == "H264" || e == "H265" || e == "HEVC"
            }
            if picked == nil { picked = s.payloads.first { s.rtpmap[$0] != nil } ?? s.payloads.first }
            guard let pt = picked else { continue }
            let map = s.rtpmap[pt]
            let enc = (map?.encoding ?? (s.media.lowercased() == "video" ? "H264" : s.media)).uppercased()
            let clock = map?.clock ?? (s.media.lowercased() == "video" ? 90000 : 8000)
            out.append(RtspMediaTrack(
                media: s.media,
                payloadType: Int(pt) ?? 0,
                encoding: enc,
                clockRate: clock,
                control: s.control,
                fmtp: s.fmtp[pt]
            ))
        }
        return out
    }

    /// 生成 SETUP 请求可能用到的轨道 URL 候选（按可能性排序，逐个尝试）
    static func setupURLCandidates(control: String?, base: String?, requestURL: String, host: String, port: UInt16) -> [String] {
        let origin = "rtsp://\(host)\(port != 554 ? ":\(port)" : "")"
        guard let raw = control?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "*" else {
            return [requestURL]
        }
        if raw.lowercased().hasPrefix("rtsp://") { return [raw] }
        if raw.hasPrefix("/") { return [origin + raw] }

        var out: [String] = []
        var bases: [String] = []
        if let b = base?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty { bases.append(b) }
        if !requestURL.isEmpty && !bases.contains(requestURL) { bases.append(requestURL) }

        for b in bases {
            // 1) 直接拼接：海康 / 多数设备（base 往往带结尾 /）
            var joined = b
            if joined.hasSuffix("/") { joined += raw } else { joined += "/" + raw }
            if !out.contains(joined) { out.append(joined) }

            // 2) 把 control 插到 query 前面（部分大华设备）
            if let q = b.firstIndex(of: "?") {
                var alt = String(b[..<q])
                if !alt.hasSuffix("/") { alt += "/" }
                alt += raw + String(b[q...])
                if !out.contains(alt) { out.append(alt) }
            }
        }
        return out.isEmpty ? [requestURL] : out
    }
}

// MARK: - SDP fmtp 里的参数集（sprop-parameter-sets 等）

enum RtspParameterSets {

    static func fmtpMap(_ fmtp: String?) -> [String: String] {
        guard let fmtp = fmtp, !fmtp.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for part in fmtp.split(separator: ";") {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let k = part[..<eq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var v = part[part.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if v.hasPrefix("\"") && v.hasSuffix("\"") && v.count >= 2 {
                v = String(v.dropFirst().dropLast())
            }
            if !k.isEmpty { out[k] = String(v) }
        }
        return out
    }

    /// 去掉可能带的 Annex-B 起始码
    static func stripStartCode(_ bytes: [UInt8]) -> [UInt8] {
        var b = bytes
        while b.count >= 4 && b[0] == 0 && b[1] == 0 && b[2] == 0 && b[3] == 1 { b.removeFirst(4) }
        while b.count >= 3 && b[0] == 0 && b[1] == 0 && b[2] == 1 { b.removeFirst(3) }
        return b
    }

    static func decodeBase64NAL(_ s: String) -> [UInt8]? {
        let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let data = Data(base64Encoded: clean, options: [.ignoreUnknownCharacters]) else { return nil }
        let bytes = stripStartCode([UInt8](data))
        return bytes.isEmpty ? nil : bytes
    }

    /// 返回按规范顺序排好的参数集：[SPS, PPS]（H.264）或 [VPS, SPS, PPS]（H.265）
    static func fromSDP(fmtp: String?, codec: RtspVideoCodec) -> [[UInt8]] {
        let map = fmtpMap(fmtp)
        if codec == .h264 {
            var sps: [UInt8]? = nil
            var pps: [UInt8]? = nil
            if let raw = map["sprop-parameter-sets"] {
                for item in raw.split(separator: ",") {
                    guard let nal = decodeBase64NAL(String(item)) else { continue }
                    let t = nal[0] & 0x1F
                    if t == 7 && sps == nil { sps = nal }
                    if t == 8 && pps == nil { pps = nal }
                }
            }
            return [sps, pps].compactMap { $0 }
        } else {
            let vps = map["sprop-vps"].flatMap { decodeBase64NAL($0) }
            let sps = map["sprop-sps"].flatMap { decodeBase64NAL($0) }
            let pps = map["sprop-pps"].flatMap { decodeBase64NAL($0) }
            return [vps, sps, pps].compactMap { $0 }
        }
    }

    static func hevcParamSetType(_ nal: [UInt8]) -> Int? {
        guard let first = nal.first else { return nil }
        return Int((first >> 1) & 0x3F)
    }
}

// MARK: - RTP 包

struct RtpPacket {
    let marker: Bool
    let payloadType: UInt8
    let sequence: UInt16
    let timestamp: UInt32
    let ssrc: UInt32
    let payload: [UInt8]

    static func parse(_ bytes: [UInt8]) -> RtpPacket? {
        guard bytes.count >= 12 else { return nil }
        let version = bytes[0] >> 6
        guard version == 2 else { return nil }
        let hasPadding = (bytes[0] & 0x20) != 0
        let hasExtension = (bytes[0] & 0x10) != 0
        let csrcCount = Int(bytes[0] & 0x0F)
        let marker = (bytes[1] & 0x80) != 0
        let pt = bytes[1] & 0x7F
        let seq = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
        let ts = (UInt32(bytes[4]) << 24) | (UInt32(bytes[5]) << 16) | (UInt32(bytes[6]) << 8) | UInt32(bytes[7])
        let ssrc = (UInt32(bytes[8]) << 24) | (UInt32(bytes[9]) << 16) | (UInt32(bytes[10]) << 8) | UInt32(bytes[11])
        var offset = 12 + csrcCount * 4
        if hasExtension {
            guard bytes.count >= offset + 4 else { return nil }
            let words = (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
            offset += 4 + words * 4
        }
        guard offset <= bytes.count else { return nil }
        var end = bytes.count
        if hasPadding {
            let pad = Int(bytes[bytes.count - 1])
            if pad > 0 && end - pad >= offset { end -= pad }
        }
        guard end >= offset else { return nil }
        return RtpPacket(marker: marker, payloadType: pt, sequence: seq, timestamp: ts, ssrc: ssrc,
                         payload: Array(bytes[offset..<end]))
    }
}

// MARK: - 解出的视频帧

struct RtspVideoFrame {
    let codec: RtspVideoCodec
    let nals: [[UInt8]]          // 只含 VCL / SEI 等样本 NAL，不含 SPS/PPS/VPS
    let timestamp: UInt32
    let isKeyframe: Bool
    let parameterSets: [[UInt8]] // 规范顺序：H264 [SPS, PPS]；H265 [VPS, SPS, PPS]
    let parameterSetsVersion: Int

    var byteCount: Int { nals.reduce(0) { $0 + $1.count } }
}

protocol RtspVideoDepacketizing: AnyObject {
    var codec: RtspVideoCodec { get }
    func preload(parameterSets: [[UInt8]])
    func push(_ packet: RtpPacket) -> [RtspVideoFrame]
}

// MARK: - H.264（RFC 6184）

final class H264Depacketizer: RtspVideoDepacketizing {
    let codec: RtspVideoCodec = .h264

    private var sps: [UInt8]? = nil
    private var pps: [UInt8]? = nil
    private var paramVersion = 0

    private var auTimestamp: UInt32? = nil
    private var auNALs: [[UInt8]] = []
    private var auHasVCL = false
    private var auIsKey = false
    private var fuBuffer: [UInt8]? = nil

    init(parameterSets: [[UInt8]] = []) { preload(parameterSets: parameterSets) }

    func preload(parameterSets: [[UInt8]]) {
        for nal in parameterSets { _ = storeParameter(nal) }
    }

    private func storeParameter(_ nal: [UInt8]) -> Bool {
        guard let first = nal.first else { return false }
        let t = first & 0x1F
        if t == 7 {
            if sps != nal { sps = nal; return true }
        } else if t == 8 {
            if pps != nal { pps = nal; return true }
        }
        return false
    }

    private func currentParameterSets() -> [[UInt8]] {
        [sps, pps].compactMap { $0 }
    }

    private func handleNAL(_ nal: [UInt8]) {
        guard let first = nal.first else { return }
        let t = first & 0x1F
        switch t {
        case 7, 8:
            if storeParameter(nal) { paramVersion += 1 }
        case 9, 12:
            break // AUD / filler
        case 1...23:
            auNALs.append(nal)
            if t >= 1 && t <= 5 {
                auHasVCL = true
                if t == 5 { auIsKey = true }
            }
        default:
            break
        }
    }

    private func flushAU() -> RtspVideoFrame? {
        defer {
            auNALs = []
            auHasVCL = false
            auIsKey = false
            auTimestamp = nil
            fuBuffer = nil
        }
        guard let ts = auTimestamp, auHasVCL, !auNALs.isEmpty else { return nil }
        return RtspVideoFrame(codec: .h264, nals: auNALs, timestamp: ts, isKeyframe: auIsKey,
                              parameterSets: currentParameterSets(), parameterSetsVersion: paramVersion)
    }

    func push(_ packet: RtpPacket) -> [RtspVideoFrame] {
        var out: [RtspVideoFrame] = []
        if let cur = auTimestamp, cur != packet.timestamp {
            if let f = flushAU() { out.append(f) }
        }
        if auTimestamp == nil { auTimestamp = packet.timestamp }

        let p = packet.payload
        if p.isEmpty {
            if packet.marker, let f = flushAU() { out.append(f) }
            return out
        }
        let nalType = p[0] & 0x1F
        switch nalType {
        case 1...23:
            handleNAL(p)
        case 24: // STAP-A
            var i = 1
            while i + 2 <= p.count {
                let len = (Int(p[i]) << 8) | Int(p[i + 1])
                i += 2
                guard len > 0, i + len <= p.count else { break }
                handleNAL(Array(p[i..<(i + len)]))
                i += len
            }
        case 28: // FU-A
            guard p.count >= 3 else { break }
            let indicator = p[0]
            let fh = p[1]
            let start = (fh & 0x80) != 0
            let end = (fh & 0x40) != 0
            let type = fh & 0x1F
            let reconstructed = (indicator & 0xE0) | type
            if start {
                var buf: [UInt8] = [reconstructed]
                buf.append(contentsOf: p[2...])
                fuBuffer = buf
            } else if fuBuffer != nil {
                fuBuffer?.append(contentsOf: p[2...])
            }
            if end {
                if let complete = fuBuffer, complete.count > 1 { handleNAL(complete) }
                fuBuffer = nil
            }
        default:
            break
        }

        if packet.marker {
            if let f = flushAU() { out.append(f) }
        }
        return out
    }
}

// MARK: - H.265 / HEVC（RFC 7798）

final class H265Depacketizer: RtspVideoDepacketizing {
    let codec: RtspVideoCodec = .hevc

    private var vps: [UInt8]? = nil
    private var sps: [UInt8]? = nil
    private var pps: [UInt8]? = nil
    private var paramVersion = 0

    private var auTimestamp: UInt32? = nil
    private var auNALs: [[UInt8]] = []
    private var auHasVCL = false
    private var auIsKey = false
    private var fuBuffer: [UInt8]? = nil

    init(parameterSets: [[UInt8]] = []) { preload(parameterSets: parameterSets) }

    func preload(parameterSets: [[UInt8]]) {
        for nal in parameterSets { _ = storeParameter(nal) }
    }

    private func storeParameter(_ nal: [UInt8]) -> Bool {
        guard let t = RtspParameterSets.hevcParamSetType(nal) else { return false }
        switch t {
        case 32:
            if vps != nal { vps = nal; return true }
        case 33:
            if sps != nal { sps = nal; return true }
        case 34:
            if pps != nal { pps = nal; return true }
        default: break
        }
        return false
    }

    private func currentParameterSets() -> [[UInt8]] {
        [vps, sps, pps].compactMap { $0 }
    }

    private func handleNAL(_ nal: [UInt8]) {
        guard nal.count >= 2, let t = RtspParameterSets.hevcParamSetType(nal) else { return }
        switch t {
        case 32, 33, 34:
            if storeParameter(nal) { paramVersion += 1 }
        case 35, 36, 37, 38:
            break // AUD / EOS / EOB / FD
        case 0...31:
            auNALs.append(nal)
            auHasVCL = true
            if t >= 16 && t <= 23 { auIsKey = true } // BLA / IDR / CRA
        case 39, 40:
            auNALs.append(nal) // SEI
        default:
            break
        }
    }

    private func flushAU() -> RtspVideoFrame? {
        defer {
            auNALs = []
            auHasVCL = false
            auIsKey = false
            auTimestamp = nil
            fuBuffer = nil
        }
        guard let ts = auTimestamp, auHasVCL, !auNALs.isEmpty else { return nil }
        return RtspVideoFrame(codec: .hevc, nals: auNALs, timestamp: ts, isKeyframe: auIsKey,
                              parameterSets: currentParameterSets(), parameterSetsVersion: paramVersion)
    }

    func push(_ packet: RtpPacket) -> [RtspVideoFrame] {
        var out: [RtspVideoFrame] = []
        if let cur = auTimestamp, cur != packet.timestamp {
            if let f = flushAU() { out.append(f) }
        }
        if auTimestamp == nil { auTimestamp = packet.timestamp }

        let p = packet.payload
        if p.count >= 2 {
            let t = Int((p[0] >> 1) & 0x3F)
            switch t {
            case 0...47:
                handleNAL(p)
            case 48: // Aggregation Packet
                var i = 2
                while i + 2 <= p.count {
                    let len = (Int(p[i]) << 8) | Int(p[i + 1])
                    i += 2
                    guard len >= 2, i + len <= p.count else { break }
                    handleNAL(Array(p[i..<(i + len)]))
                    i += len
                }
            case 49: // Fragmentation Unit
                guard p.count >= 4 else { break }
                let fuType = Int(p[2] & 0x3F)
                let start = (p[2] & 0x80) != 0
                let end = (p[2] & 0x40) != 0
                if start {
                    let b0 = UInt8((Int(p[0]) & 0x81) | ((fuType & 0x3F) << 1))
                    var buf: [UInt8] = [b0, p[1]]
                    buf.append(contentsOf: p[3...])
                    fuBuffer = buf
                } else if fuBuffer != nil {
                    fuBuffer?.append(contentsOf: p[3...])
                }
                if end {
                    if let complete = fuBuffer, complete.count > 2 { handleNAL(complete) }
                    fuBuffer = nil
                }
            default:
                break
            }
        }

        if packet.marker {
            if let f = flushAU() { out.append(f) }
        }
        return out
    }
}

// MARK: - 样本封装（4 字节长度前缀，供 VideoToolbox 解码）

enum RtspNALTool {
    static func lengthPrefixed(_ nals: [[UInt8]]) -> Data {
        var data = Data()
        data.reserveCapacity(nals.reduce(0) { $0 + $1.count + 4 })
        for nal in nals {
            let n = UInt32(nal.count)
            data.append(UInt8((n >> 24) & 0xFF))
            data.append(UInt8((n >> 16) & 0xFF))
            data.append(UInt8((n >> 8) & 0xFF))
            data.append(UInt8(n & 0xFF))
            data.append(contentsOf: nal)
        }
        return data
    }
}

// MARK: - RTSP 请求构造 / Digest 认证状态

enum RtspRequestBuilder {
    static func build(method: String, uri: String, cseq: Int, headers: [(String, String)], authHeader: String?, userAgent: String = "RuoDianToolbox/1.4") -> Data {
        var lines: [String] = []
        lines.append("\(method) \(uri) RTSP/1.0")
        lines.append("CSeq: \(cseq)")
        lines.append("User-Agent: \(userAgent)")
        for (k, v) in headers { lines.append("\(k): \(v)") }
        if let a = authHeader { lines.append("Authorization: \(a)") }
        lines.append("")
        lines.append("")
        return Data(lines.joined(separator: "\r\n").utf8)
    }
}

final class RtspAuthState {
    let username: String
    let password: String
    private var challenge: String?
    private var cnonce: String
    private var nc: UInt32 = 0
    private var isBasic = false

    init(username: String, password: String) {
        self.username = username
        self.password = password
        self.cnonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
    }

    var modeName: String {
        guard let c = challenge?.trimmingCharacters(in: .whitespaces).lowercased() else { return "认证" }
        if c.hasPrefix("basic") { return "Basic" }
        if c.hasPrefix("digest") { return "Digest" }
        return "认证"
    }

    func setChallenge(_ header: String) {
        let h = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return }
        challenge = h
        nc = 0
        isBasic = h.lowercased().hasPrefix("basic")
    }

    /// 为下一次请求生成 Authorization 头（Digest 每次递增 nc）
    func header(method: String, uri: String) -> String? {
        guard let challenge = challenge, !username.isEmpty else { return nil }
        if isBasic {
            return "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        }
        nc += 1
        let ncStr = String(format: "%08x", nc)
        guard let auth = RtspAuth.make(from: challenge, username: username, password: password, method: method, uri: uri, cnonce: cnonce, nc: ncStr) else { return nil }
        return auth.headerValue
    }
}