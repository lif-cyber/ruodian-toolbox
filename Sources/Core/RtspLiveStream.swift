import Foundation

// MARK: - RTSP 实时取流（DESCRIBE → SETUP → PLAY，RTP over TCP 交织）
// 纯 Foundation + POSIX socket，可在 Linux 上配合模拟摄像头做端到端自测；
// 解码与画面显示在 RtspPlayerController（VideoToolbox）里完成。

struct RtspLiveConfig {
    let urlString: String
    let username: String
    let password: String
    var connectTimeout: TimeInterval = 6
    var keepaliveInterval: TimeInterval = 20
    var stallTimeout: TimeInterval = 12
    var startupTimeout: TimeInterval = 10

    init(urlString: String, username: String, password: String) {
        self.urlString = urlString
        self.username = username
        self.password = password
    }
}

struct RtspLiveInfo {
    let url: String
    let codec: RtspVideoCodec
    let payloadType: Int
    let server: String?
    let authMode: String
}

struct RtspLiveFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

final class RtspLiveStream {

    struct Callbacks {
        var onStatus: (String) -> Void = { _ in }
        var onInfo: (RtspLiveInfo) -> Void = { _ in }
        var onFrame: (RtspVideoFrame) -> Void = { _ in }
        var onError: (String) -> Void = { _ in }

        init(onStatus: @escaping (String) -> Void = { _ in },
             onInfo: @escaping (RtspLiveInfo) -> Void = { _ in },
             onFrame: @escaping (RtspVideoFrame) -> Void = { _ in },
             onError: @escaping (String) -> Void = { _ in }) {
            self.onStatus = onStatus
            self.onInfo = onInfo
            self.onFrame = onFrame
            self.onError = onError
        }
    }

    let config: RtspLiveConfig
    let callbacks: Callbacks

    private let lock = NSLock()
    private var stopRequested = false

    init(config: RtspLiveConfig, callbacks: Callbacks = Callbacks()) {
        self.config = config
        self.callbacks = callbacks
    }

    var isStopRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    func stop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    /// 阻塞运行直到停止 / 出错。请放到后台队列或线程里调用。
    func run() {
        do {
            try runInternal()
        } catch let e as RtspLiveFailure {
            if !isStopRequested { callbacks.onError(e.message) }
        } catch let e as RtspError {
            if !isStopRequested {
                let msg: String
                switch e {
                case .closed: msg = "设备关闭了连接（视频流中断）"
                case .timeout: msg = "等待设备响应超时（设备不可达、端口不对或被防火墙拦截）"
                default: msg = e.errorDescription ?? "取流失败"
                }
                callbacks.onError(msg)
            }
        } catch {
            if !isStopRequested { callbacks.onError("取流失败：\(error.localizedDescription)") }
        }
    }

    // MARK: 主流程

    private func runInternal() throws {
        guard let parsed = RtspClient.normalizeURL(config.urlString) else {
            throw RtspLiveFailure("RTSP 地址格式不对：\(config.urlString)")
        }
        let host = parsed.host
        let port = parsed.port
        let uri = parsed.uri
        let user = config.username.isEmpty ? (parsed.user ?? "") : config.username
        let pass = config.password.isEmpty ? (parsed.pass ?? "") : config.password

        callbacks.onStatus("正在连接摄像头 \(host):\(port)…")
        let conn = try RtspConnection(host: host, port: port, timeout: config.connectTimeout)
        defer { conn.close() }

        var cseq = 0
        let authState = RtspAuthState(username: user, password: pass)

        // 带认证重试的请求：401 → 记录 WWW-Authenticate → 重算认证再试一次
        func requestWithAuth(_ method: String, _ targetURI: String, headers: [(String, String)]) throws -> RtspResponse {
            var last: RtspResponse?
            for attempt in 0..<2 {
                cseq += 1
                let authHeader = authState.header(method: method, uri: targetURI)
                let req = RtspRequestBuilder.build(method: method, uri: targetURI, cseq: cseq, headers: headers, authHeader: authHeader)
                let resp = try conn.request(req)
                last = resp
                guard resp.status == 401 else { return resp }
                let challenge = resp.headers["www-authenticate"] ?? ""
                if !challenge.isEmpty {
                    if user.isEmpty {
                        let mode = challenge.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("basic") ? "Basic" : "Digest"
                        throw RtspLiveFailure("设备要求输入用户名和密码（\(mode) 认证）")
                    }
                    if attempt == 0 {
                        authState.setChallenge(challenge)
                        continue
                    }
                    throw RtspLiveFailure("用户名或密码不对（\(authState.modeName) 认证）")
                }
                return resp
            }
            return last ?? RtspResponse(status: 401, reason: "Unauthorized", headers: [:], body: "")
        }

        // 1) DESCRIBE
        callbacks.onStatus("正在读取视频流信息…")
        let describe = try requestWithAuth("DESCRIBE", uri, headers: [("Accept", "application/sdp")])
        guard describe.status == 200 else {
            throw RtspLiveFailure("DESCRIBE 失败：\(describe.status) \(describe.reason)（设备可能未开放 RTSP，或需要换通道路径）")
        }
        let tracks = RtspMediaSDP.parse(describe.body)
        guard let video = tracks.first(where: { $0.isSupportedVideo }), let codec = video.codec else {
            let found = tracks.map { "\($0.media) \($0.encoding)" }.joined(separator: "、")
            if found.isEmpty {
                throw RtspLiveFailure("DESCRIBE 成功，但 SDP 里没有视频轨道（设备可能未开放 RTSP 或需要换通道路径）")
            }
            throw RtspLiveFailure("设备只提供了 \(found)，实时画面目前支持 H.264 / H.265 视频流")
        }
        callbacks.onInfo(RtspLiveInfo(url: parsed.full, codec: codec, payloadType: video.payloadType,
                                      server: describe.headers["server"], authMode: authState.modeName))

        // 2) SETUP（RTP over TCP 交织；轨道 URL 按候选依次尝试，兼容海康 / 大华拼接差异）
        callbacks.onStatus("正在建立视频通道…")
        let contentBase = describe.headers["content-base"] ?? describe.headers["content-location"] ?? uri
        let candidates = RtspMediaSDP.setupURLCandidates(control: video.control, base: contentBase, requestURL: uri, host: host, port: port)
        var setupResp: RtspResponse? = nil
        var lastSetup: RtspResponse? = nil
        for url in candidates {
            let r = try requestWithAuth("SETUP", url, headers: [("Transport", "RTP/AVP/TCP;unicast;interleaved=0-1")])
            lastSetup = r
            if r.status == 200 { setupResp = r; break }
            if r.status == 401 { break }
        }
        guard let setup = setupResp else {
            let code = lastSetup?.status ?? 0
            let reason = lastSetup?.reason ?? ""
            if code == 461 || code == 400 {
                throw RtspLiveFailure("设备没有接受 TCP 取流（SETUP \(code) \(reason)），可能只支持 UDP 或该通道路径不对")
            }
            throw RtspLiveFailure("建立视频通道失败（SETUP \(code) \(reason)）")
        }
        let transport = setup.headers["transport"] ?? ""
        let loweredTransport = transport.lowercased()
        if !loweredTransport.contains("tcp") {
            throw RtspLiveFailure("设备返回了非 TCP 传输（\(transport.isEmpty ? "无 Transport" : transport)），暂时无法播放")
        }
        let interleaved = Self.parseInterleaved(transport) ?? (0, 1)
        let rtpChannel = interleaved.0
        guard let sessionRaw = setup.headers["session"], !sessionRaw.isEmpty else {
            throw RtspLiveFailure("SETUP 成功但没有返回 Session，设备不符合标准 RTSP")
        }
        let session = sessionRaw.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? sessionRaw

        // 3) PLAY
        callbacks.onStatus("正在请求视频画面…")
        let play = try requestWithAuth("PLAY", uri, headers: [("Session", session), ("Range", "npt=0.000-")])
        guard play.status == 200 else {
            throw RtspLiveFailure("PLAY 失败：\(play.status) \(play.reason)")
        }

        let initialSets = RtspParameterSets.fromSDP(fmtp: video.fmtp, codec: codec)
        let depacketizer: RtspVideoDepacketizing
        switch codec {
        case .h264:
            let d = H264Depacketizer()
            d.preload(parameterSets: initialSets)
            depacketizer = d
        case .hevc:
            let d = H265Depacketizer()
            d.preload(parameterSets: initialSets)
            depacketizer = d
        }

        // 4) 读流
        callbacks.onStatus("已连接，等待画面…")
        let playStart = Date()
        var lastPacketAt = playStart
        var lastKeepalive = playStart
        var receivedPackets = 0
        var emittedFrames = 0
        var sentWaitingKeyframeNote = false

        while !isStopRequested {
            let now = Date()

            // 保活（大部分设备支持带 Session 的 OPTIONS）
            if now.timeIntervalSince(lastKeepalive) >= config.keepaliveInterval {
                lastKeepalive = now
                cseq += 1
                let authHeader = authState.header(method: "OPTIONS", uri: uri)
                let req = RtspRequestBuilder.build(method: "OPTIONS", uri: uri, cseq: cseq,
                                                   headers: [("Session", session)], authHeader: authHeader)
                try? conn.sendRaw(req)
            }

            if let ev = try conn.readEvent(timeout: 0.3) {
                switch ev {
                case .interleaved(let channel, let data):
                    guard channel == rtpChannel else { continue } // 跳过 RTCP
                    guard let pkt = RtpPacket.parse([UInt8](data)) else { continue }
                    receivedPackets += 1
                    lastPacketAt = Date()
                    let frames = depacketizer.push(pkt)
                    for frame in frames {
                        emittedFrames += 1
                        callbacks.onFrame(frame)
                        if isStopRequested { break }
                    }
                case .response(let resp):
                    if resp.status == 401, let challenge = resp.headers["www-authenticate"], !challenge.isEmpty {
                        // 保活的 nonce 过期：记录新 challenge，下一次保活用新认证
                        authState.setChallenge(challenge)
                    }
                    if resp.status == 454 {
                        throw RtspLiveFailure("设备提示会话不存在（454），视频流已中断，请重新连接")
                    }
                }
            }

            let after = Date()
            if receivedPackets == 0 && after.timeIntervalSince(playStart) > config.startupTimeout {
                throw RtspLiveFailure("PLAY 成功，但 \(Int(config.startupTimeout)) 秒内没有收到视频数据（可能被拦截，或该通道需要换主/子码流）")
            }
            if receivedPackets > 0 && emittedFrames == 0 && after.timeIntervalSince(playStart) > 6 {
                throw RtspLiveFailure("收到了视频数据，但没有解析出视频帧（编码格式可能不受支持）")
            }
            if receivedPackets > 0 && after.timeIntervalSince(lastPacketAt) > config.stallTimeout {
                throw RtspLiveFailure("视频流中断：超过 \(Int(config.stallTimeout)) 秒没有收到新数据")
            }
            if receivedPackets > 0 && emittedFrames == 0 && !sentWaitingKeyframeNote && after.timeIntervalSince(playStart) > 3 {
                sentWaitingKeyframeNote = true
                callbacks.onStatus("已收到视频数据，正在等待关键帧…")
            }
        }

        // 停止：尽量发一条 TEARDOWN，不等响应
        if !session.isEmpty {
            cseq += 1
            let authHeader = authState.header(method: "TEARDOWN", uri: uri)
            let req = RtspRequestBuilder.build(method: "TEARDOWN", uri: uri, cseq: cseq,
                                               headers: [("Session", session)], authHeader: authHeader)
            try? conn.sendRaw(req)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    static func parseInterleaved(_ transport: String) -> (Int, Int)? {
        guard let range = transport.range(of: "interleaved=", options: .caseInsensitive) else { return nil }
        let rest = transport[range.upperBound...]
        let chars = rest.prefix { $0.isNumber || $0 == "-" }
        let parts = chars.split(separator: "-").compactMap { Int($0) }
        guard let first = parts.first else { return nil }
        return (first, parts.count > 1 ? parts[1] : first + 1)
    }
}