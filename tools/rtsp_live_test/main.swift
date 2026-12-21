import Foundation

// 用本地模拟摄像头（mock_rtsp_server.py）验证 RtspLiveStream 全链路：
// RTSP DESCRIBE/SETUP/PLAY + Digest/Basic 认证 + RTP over TCP 交织 + H.264 解包（STAP-A / FU-A / RTCP 跳过）。

let env = ProcessInfo.processInfo.environment
let url = env["RTSP_TEST_URL"] ?? "rtsp://127.0.0.1:18554/live"
let user = env["RTSP_TEST_USER"] ?? "admin"
let pass = env["RTSP_TEST_PASS"] ?? "admin123"
let expectMode = env["RTSP_TEST_MODE"] ?? "ok" // ok / wrongpass / badurl
let expectCodecName = (env["RTSP_TEST_CODEC"] ?? "h264").lowercased()
let expectCodec: RtspVideoCodec = (expectCodecName == "h265" || expectCodecName == "hevc") ? .hevc : .h264
let targetFrames = Int(env["RTSP_TEST_FRAMES"] ?? "30") ?? 30
let timeoutSec = Double(env["RTSP_TEST_TIMEOUT"] ?? "10") ?? 10

let lock = NSLock()
var frames: [RtspVideoFrame] = []
var statuses: [String] = []
var errors: [String] = []
var info: RtspLiveInfo? = nil
let doneSem = DispatchSemaphore(value: 0)

var config = RtspLiveConfig(urlString: url, username: user, password: pass)
config.keepaliveInterval = 2 // 自测时缩短，验证保活不卡流
config.startupTimeout = 4
config.stallTimeout = 4

let callbacks = RtspLiveStream.Callbacks(
    onStatus: { s in
        lock.lock(); statuses.append(s); lock.unlock()
        print("STATUS \(s)")
    },
    onInfo: { i in
        lock.lock(); info = i; lock.unlock()
        print("INFO codec=\(i.codec.rawValue) pt=\(i.payloadType) auth=\(i.authMode) server=\(i.server ?? "-")")
    },
    onFrame: { f in
        lock.lock()
        frames.append(f)
        let count = frames.count
        let firstInfo: String
        if count == 1 {
            let types: String
            if f.codec == .h264 {
                types = f.nals.map { Int($0[0] & 0x1F) }.map(String.init).joined(separator: ",")
            } else {
                types = f.nals.map { Int(($0[0] >> 1) & 0x3F) }.map(String.init).joined(separator: ",")
            }
            firstInfo = " firstFrameBytes=\(f.byteCount) key=\(f.isKeyframe) codec=\(f.codec.rawValue) nals=[\(types)] params=\(f.parameterSets.map { $0.count })"
        } else {
            firstInfo = ""
        }
        lock.unlock()
        if count == 1 { print("FRAME 1\(firstInfo)") }
    },
    onError: { e in
        lock.lock(); errors.append(e); lock.unlock()
        print("ERROR \(e)")
        doneSem.signal()
    }
)

let stream = RtspLiveStream(config: config, callbacks: callbacks)

// 等流结束 / 收集够帧数 / 超时
let worker = Thread {
    stream.run()
    doneSem.signal()
}
worker.stackSize = 512 * 1024
worker.start()

let deadline = Date().addingTimeInterval(timeoutSec)
var stoppedByCollector = false
while Date() < deadline {
    lock.lock()
    let n = frames.count
    let errCount = errors.count
    lock.unlock()
    if errCount > 0 { break }
    if expectMode == "ok" && n >= targetFrames {
        stoppedByCollector = true
        break
    }
    Thread.sleep(forTimeInterval: 0.05)
}

stream.stop()
// 等 worker 退出（最多 3 秒）
let waitResult = doneSem.wait(timeout: .now() + 3)
if waitResult == .timedOut {
    print("WARN worker did not finish in time (main exit)")
}

lock.lock()
let finalFrames = frames
let finalStatuses = statuses
let finalErrors = errors
let finalInfo = info
lock.unlock()

print("SUMMARY frames=\(finalFrames.count) errors=\(finalErrors.count) statuses=\(finalStatuses.count)")

func fail(_ msg: String) -> Never {
    print("FAIL: \(msg)")
    exit(1)
}

if expectMode == "ok" {
    if !finalErrors.isEmpty { fail("unexpected error: \(finalErrors.joined(separator: " | "))") }
    guard finalInfo?.codec == expectCodec else { fail("info codec=\(String(describing: finalInfo?.codec)) expected \(expectCodec)") }
    guard finalFrames.count >= targetFrames else { fail("only \(finalFrames.count) frames, expected >= \(targetFrames)") }
    guard finalStatuses.contains(where: { $0.contains("已连接，等待画面") }) else { fail("missing waiting status") }

    let f0 = finalFrames[0]
    guard f0.codec == expectCodec else { fail("frame codec mismatch") }
    guard f0.isKeyframe else { fail("first frame is not keyframe") }
    guard finalFrames.count >= 3 else { fail("not enough frames") }

    if expectCodec == .h264 {
        // 第一帧：SEI(638) + IDR(4061) = 4699；STAP-A 的 SPS/PPS 不应进入样本
        guard f0.byteCount == 4699 else { fail("frame0 byteCount=\(f0.byteCount), expected 4699") }
        guard f0.parameterSets.count == 2, f0.parameterSets[0].count == 25, f0.parameterSets[1].count == 4 else {
            fail("unexpected parameterSets: \(f0.parameterSets.map { $0.count })")
        }
        guard f0.parameterSets[0][0] & 0x1F == 7, f0.parameterSets[1][0] & 0x1F == 8 else { fail("parameter set NAL types wrong") }
        let f0Types = f0.nals.map { Int($0[0] & 0x1F) }
        guard f0Types.contains(5) else { fail("first frame has no IDR(5): \(f0Types)") }
        guard f0Types.allSatisfy({ $0 != 7 && $0 != 8 }) else { fail("parameter sets leaked into sample nals: \(f0Types)") }
        // 第二、三帧是 FU-A 分片的大 P 帧，检查重组大小精确一致
        guard finalFrames[1].byteCount == 1464 else { fail("frame1 byteCount=\(finalFrames[1].byteCount), expected 1464 (FU-A reassembly)") }
        guard finalFrames[2].byteCount == 1478 else { fail("frame2 byteCount=\(finalFrames[2].byteCount), expected 1478 (FU-A reassembly)") }
    } else {
        // H.265 fixture 第一帧：VPS(24) / SPS(41) / PPS(6) 走 AP，SEI(2290) + IDR(5017) 进样本（SEI 走 FU）
        guard f0.byteCount == 7307 else { fail("H265 frame0 byteCount=\(f0.byteCount), expected 7307") }
        guard f0.parameterSets.count == 3, f0.parameterSets.map({ $0.count }) == [24, 41, 6] else {
            fail("unexpected H265 parameterSets: \(f0.parameterSets.map { $0.count })")
        }
        let setTypes = f0.parameterSets.map { RtspParameterSets.hevcParamSetType($0) ?? -1 }
        guard setTypes == [32, 33, 34] else { fail("H265 parameter set types wrong: \(setTypes)") }
        let f0Types = f0.nals.map { Int(($0[0] >> 1) & 0x3F) }
        guard f0Types.contains(20) else { fail("H265 first frame has no IDR(20): \(f0Types)") }
        guard f0Types.allSatisfy({ $0 != 32 && $0 != 33 && $0 != 34 }) else { fail("H265 parameter sets leaked into sample: \(f0Types)") }
        guard finalFrames[1].byteCount == 2672 else { fail("H265 frame1 byteCount=\(finalFrames[1].byteCount), expected 2672 (FU reassembly)") }
        guard finalFrames[2].byteCount == 1232 else { fail("H265 frame2 byteCount=\(finalFrames[2].byteCount), expected 1232") }
        guard finalFrames[3].byteCount == 1294 else { fail("H265 frame3 byteCount=\(finalFrames[3].byteCount), expected 1294") }
    }
    guard !finalFrames[1].isKeyframe && !finalFrames[2].isKeyframe else { fail("P frame marked key") }

    // 关键帧每隔 12 帧出现（fixture GOP = 12）
    let keyIndices = finalFrames.enumerated().filter { $0.element.isKeyframe }.map { $0.offset }
    guard keyIndices.count >= 2 else { fail("expected >=2 keyframes, got \(keyIndices)") }
    let gap = keyIndices[1] - keyIndices[0]
    guard gap == 12 else { fail("keyframe gap=\(gap), expected 12") }

    // 时间戳单调递增
    for i in 1..<finalFrames.count {
        if finalFrames[i].timestamp <= finalFrames[i - 1].timestamp {
            fail("timestamp not increasing at frame \(i): \(finalFrames[i - 1].timestamp) -> \(finalFrames[i].timestamp)")
        }
    }
    // 参数集版本在流内保持稳定（fixture 每次关键帧重复同样参数集）
    let versions = Set(finalFrames.map { $0.parameterSetsVersion })
    guard versions.count == 1 else { fail("parameterSetsVersion changed during stable stream: \(versions)") }

    print("ALL RTSP LIVE TESTS PASS codec=\(expectCodec.rawValue) (frames=\(finalFrames.count), keyframes=\(keyIndices.count), first3=\(finalFrames.prefix(3).map { $0.byteCount }), auth=\(finalInfo?.authMode ?? "-"))")
    exit(0)
} else if expectMode == "wrongpass" {
    let joined = finalErrors.joined(separator: " | ")
    guard !finalErrors.isEmpty else { fail("wrong password should fail but no error recorded") }
    guard joined.contains("密码") || joined.contains("401") || joined.contains("Unauthorized") else {
        fail("wrong password error message not helpful: \(joined)")
    }
    guard finalFrames.isEmpty else { fail("wrong password should not produce frames") }
    print("ALL RTSP LIVE TESTS PASS (wrongpass -> \(joined))")
    exit(0)
} else if expectMode == "badurl" {
    let joined = finalErrors.joined(separator: " | ")
    guard !finalErrors.isEmpty else { fail("bad url should fail but no error") }
    print("ALL RTSP LIVE TESTS PASS (badurl -> \(joined))")
    exit(0)
} else {
    fail("unknown RTSP_TEST_MODE \(expectMode)")
}