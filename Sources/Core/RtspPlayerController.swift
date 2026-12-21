import Foundation
import AVFoundation
import Combine
import CoreMedia
import UIKit
import VideoToolbox

/// 实时画面播放控制器：后台线程跑 RTSP 取流，主线程用 VideoToolbox 硬件解码后交给 AVSampleBufferDisplayLayer 显示。
final class RtspPlayerController: ObservableObject {

    enum State: Equatable {
        case idle
        case connecting(String)
        case waiting
        case playing
        case failed(String)
        case stopped
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var detailText: String = ""
    @Published private(set) var resolutionText: String = ""
    @Published private(set) var codecText: String = ""
    @Published private(set) var fpsText: String = ""
    @Published private(set) var frameCountText: String = "0"
    @Published private(set) var authModeText: String = ""
    /// 实际出画面的取流地址（模板自动匹配成功后回填给界面）
    @Published private(set) var resolvedURL: String = ""

    private weak var displayLayer: AVSampleBufferDisplayLayer?
    private var stream: RtspLiveStream?
    private let worker = DispatchQueue(label: "com.lifcyber.ruodian.rtsp.live", qos: .userInitiated)
    private var generation = 0

    // 模板自动试连上下文
    private var autoCandidates: [String] = []
    private var autoIndex = 0
    private var autoStartTime = Date()
    private let autoTimeBudget: TimeInterval = 40
    private var activeURL: String = ""
    private var activeUsername: String = ""
    private var activePassword: String = ""

    private var formatDescription: CMVideoFormatDescription?
    private var formatCodec: RtspVideoCodec?
    private var formatVersion: Int = -1
    private var needKeyframe = true
    private var lastTimestamp: UInt32?
    private var lastPTS: Int64 = 0

    private var decodedFrames = 0
    private var fpsWindowStart = Date()
    private var fpsWindowFrames = 0
    private var formatMissCount = 0

    init() {}

    deinit {
        stream?.stop()
    }

    // MARK: 外部控制（主线程）

    func attach(layer: AVSampleBufferDisplayLayer) {
        if displayLayer !== layer {
            displayLayer = layer
            layer.videoGravity = .resizeAspect
            layer.backgroundColor = UIColor.black.cgColor
        }
    }

    func start(urlString: String, username: String, password: String,
               vendor: String? = nil, model: String? = nil, source: String = "") {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let patched = RtspTemplates.patchCredentialsInURL(urlString, username: u, password: password)
        activeUsername = u
        activePassword = password
        autoCandidates = RtspTemplates.autoCandidates(currentURL: patched, username: u, password: password,
                                                       vendor: vendor, model: model, source: source)
        autoIndex = 0
        autoStartTime = Date()
        resolvedURL = ""
        launchAttempt(urlString: patched, statusMessage: "正在连接摄像头…", isAuto: false)
    }

    func stop() {
        generation += 1
        stream?.stop()
        stream = nil
        autoCandidates = []
        autoIndex = 0
        resetDecoderState()
        displayLayer?.flush()
        state = .stopped
        detailText = "已停止"
    }

    /// 发起一次取流尝试（首次连接或自动试下一个品牌模板）。
    private func launchAttempt(urlString: String, statusMessage: String, isAuto: Bool) {
        generation += 1
        let gen = generation
        stream?.stop()
        stream = nil
        resetDecoderState()
        activeURL = urlString

        state = .connecting(statusMessage)
        detailText = statusMessage
        resolutionText = ""
        codecText = ""
        fpsText = ""
        frameCountText = "0"
        authModeText = ""
        displayLayer?.flush()

        let config = RtspLiveConfig(urlString: urlString, username: activeUsername, password: activePassword)
        let callbacks = RtspLiveStream.Callbacks(
            onStatus: { [weak self] text in
                DispatchQueue.main.async { self?.handleStatus(text, gen: gen) }
            },
            onInfo: { [weak self] info in
                DispatchQueue.main.async { self?.handleInfo(info, gen: gen) }
            },
            onFrame: { [weak self] frame in
                DispatchQueue.main.async { self?.handleFrame(frame, gen: gen) }
            },
            onError: { [weak self] message in
                DispatchQueue.main.async { self?.handleError(message, gen: gen) }
            }
        )
        let s = RtspLiveStream(config: config, callbacks: callbacks)
        stream = s
        worker.async { s.run() }

        // 看门狗：连接成功但一直解码不出画面时交给统一的失败/自动换模板逻辑，避免无限转圈
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self = self, gen == self.generation else { return }
            switch self.state {
            case .connecting, .waiting:
                self.handleError("已经连上设备，但 15 秒内没有解码出画面。可以试试切换子码流，或在摄像头后台把编码改成 H.264。", gen: gen)
            default:
                break
            }
        }
    }

    // MARK: 事件处理（主线程）

    private func handleStatus(_ text: String, gen: Int) {
        guard gen == generation else { return }
        detailText = text
        switch state {
        case .playing, .failed, .stopped:
            break
        default:
            if text.contains("等待画面") || text.contains("等待关键帧") {
                state = .waiting
            } else {
                state = .connecting(text)
            }
        }
    }

    private func handleInfo(_ info: RtspLiveInfo, gen: Int) {
        guard gen == generation else { return }
        authModeText = info.authMode
        codecText = info.codec.displayName
    }

    private func handleError(_ message: String, gen: Int) {
        guard gen == generation else { return }
        stream?.stop()
        stream = nil
        // 地址路径不对（404 / 无视频轨 / 不认该路径）时，自动换下一个常见品牌地址再试
        if shouldAutoTry(message),
           autoIndex < autoCandidates.count,
           Date().timeIntervalSince(autoStartTime) < autoTimeBudget {
            autoIndex += 1
            let next = autoCandidates[autoIndex - 1]
            let rawPath = RtspTemplates.pathOfURL(next) ?? next
            let path = rawPath.count > 40 ? String(rawPath.prefix(40)) + "…" : rawPath
            let note = "当前模板不对，正在自动尝试常见品牌地址（\(autoIndex)/\(autoCandidates.count)）：\(path)"
            launchAttempt(urlString: next, statusMessage: note, isAuto: true)
            return
        }
        let tried = autoIndex
        let finalMessage: String
        if tried > 0 {
            finalMessage = "已自动尝试 \(tried + 1) 个常见品牌地址仍未出画面。\n最后一次错误：\(message)\n可以确认摄像头是否开启了 RTSP / ONVIF，或把摄像头型号和报错文字发给我。"
        } else {
            finalMessage = message
        }
        fail(finalMessage)
    }

    /// 只有“路径/模板不对”类错误才自动试其他品牌地址；账号密码错、设备连不上、TCP 不被支持等直接报错，避免白等。
    private func shouldAutoTry(_ message: String) -> Bool {
        let hardStop = ["用户名或密码不对", "要求输入用户名和密码", "RTSP 地址格式不对", "连不上设备", "创建网络连接失败",
                        "设备不可达", "端口不对", "等待设备响应超时", "设备关闭了连接", "没有接受 TCP 取流", "非 TCP 传输",
                        "设备返回了无法识别的数据", "SPS / PPS", "解码失败"]
        for k in hardStop where message.contains(k) {
            if k == "没有接受 TCP 取流" && message.contains("SETUP 400") { continue }
            return false
        }
        let allow = ["DESCRIBE 失败", "SDP 里没有视频轨道", "只提供了", "建立视频通道失败", "PLAY 失败",
                     "秒内没有收到视频数据", "没有解析出视频帧", "15 秒内没有解码出画面", "视频流中断"]
        return allow.contains { message.contains($0) }
    }

    private func fail(_ message: String) {
        stream?.stop()
        stream = nil
        displayLayer?.flush()
        state = .failed(message)
        detailText = message
    }

    private func handleFrame(_ frame: RtspVideoFrame, gen: Int) {
        guard gen == generation else { return }
        guard let layer = displayLayer else { return }

        // 1) 参数集变化 / 首帧：重建解码格式
        if formatDescription == nil || formatCodec != frame.codec || formatVersion != frame.parameterSetsVersion {
            guard let fmt = Self.makeFormatDescription(codec: frame.codec, parameterSets: frame.parameterSets) else {
                formatMissCount += 1
                if formatMissCount == 80 {
                    fail("收到视频数据，但缺少解码参数（SPS / PPS），无法出画面。可以试试切换子码流，或在摄像头后台关闭「码流加密」。")
                }
                return
            }
            formatDescription = fmt
            formatCodec = frame.codec
            formatVersion = frame.parameterSetsVersion
            needKeyframe = true
            formatMissCount = 0
            layer.flush()
            let dims = CMVideoFormatDescriptionGetDimensions(fmt)
            if dims.width > 0 && dims.height > 0 {
                resolutionText = "\(dims.width)×\(dims.height)"
            }
        }

        // 2) 解码器要等关键帧才能开始
        if needKeyframe {
            guard frame.isKeyframe else { return }
            needKeyframe = false
        }

        guard let fmt = formatDescription else { return }

        // 3) 显示层状态检查
        if layer.status == .failed {
            layer.flush()
            needKeyframe = true
            let reason = layer.error?.localizedDescription ?? "解码器报错"
            fail("画面解码失败：\(reason)。可以试试切换子码流或把摄像头编码改为 H.264。")
            return
        }
        guard layer.isReadyForMoreMediaData else {
            // 队列满：丢掉当前帧并等下一个关键帧，避免参考帧断裂导致花屏
            needKeyframe = true
            return
        }

        // 4) 用 RTP 时间戳生成递增 PTS
        if let last = lastTimestamp {
            let delta = Int64(Int32(bitPattern: frame.timestamp &- last))
            if delta > 0 && delta < 90000 * 10 {
                lastPTS += delta
            } else if delta != 0 {
                lastPTS += 3000
            }
        } else {
            lastPTS = 0
        }
        lastTimestamp = frame.timestamp
        let pts = CMTime(value: lastPTS + 1, timescale: 90000)

        let sampleData = RtspNALTool.lengthPrefixed(frame.nals)
        guard let sample = Self.makeSampleBuffer(data: sampleData, format: fmt, pts: pts) else { return }
        layer.enqueue(sample)

        if state != .playing {
            state = .playing
            detailText = ""
            if resolvedURL != activeURL { resolvedURL = activeURL }
        }
        decodedFrames += 1
        frameCountText = "\(decodedFrames)"
        fpsWindowFrames += 1
        let elapsed = Date().timeIntervalSince(fpsWindowStart)
        if elapsed >= 1.0 {
            fpsText = String(format: "%.0f fps", Double(fpsWindowFrames) / elapsed)
            fpsWindowStart = Date()
            fpsWindowFrames = 0
        }
    }

    private func resetDecoderState() {
        formatDescription = nil
        formatCodec = nil
        formatVersion = -1
        needKeyframe = true
        lastTimestamp = nil
        lastPTS = 0
        decodedFrames = 0
        fpsWindowFrames = 0
        fpsWindowStart = Date()
        formatMissCount = 0
    }

    // MARK: VideoToolbox 封装

    static func makeFormatDescription(codec: RtspVideoCodec, parameterSets: [[UInt8]]) -> CMVideoFormatDescription? {
        if codec == .h264 {
            guard parameterSets.count >= 2 else { return nil }
            let sps = parameterSets[0]
            let pps = parameterSets[1]
            guard !sps.isEmpty, !pps.isEmpty else { return nil }
            var fmt: CMFormatDescription?
            let status: OSStatus = sps.withUnsafeBufferPointer { p0 in
                pps.withUnsafeBufferPointer { p1 in
                    let pointers: [UnsafePointer<UInt8>] = [p0.baseAddress!, p1.baseAddress!]
                    let sizes: [Int] = [p0.count, p1.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: pointers,
                        parameterSetSizes: sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &fmt
                    )
                }
            }
            return status == noErr ? fmt : nil
        } else {
            guard parameterSets.count >= 3 else { return nil }
            let vps = parameterSets[0]
            let sps = parameterSets[1]
            let pps = parameterSets[2]
            guard !vps.isEmpty, !sps.isEmpty, !pps.isEmpty else { return nil }
            var fmt: CMFormatDescription?
            let status: OSStatus = vps.withUnsafeBufferPointer { p0 in
                sps.withUnsafeBufferPointer { p1 in
                    pps.withUnsafeBufferPointer { p2 in
                        let pointers: [UnsafePointer<UInt8>] = [p0.baseAddress!, p1.baseAddress!, p2.baseAddress!]
                        let sizes: [Int] = [p0.count, p1.count, p2.count]
                        return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 3,
                            parameterSetPointers: pointers,
                            parameterSetSizes: sizes,
                            nalUnitHeaderLength: 4,
                            extensions: nil,
                            formatDescriptionOut: &fmt
                        )
                    }
                }
            }
            return status == noErr ? fmt : nil
        }
    }

    static func makeSampleBuffer(data: Data, format: CMVideoFormatDescription, pts: CMTime) -> CMSampleBuffer? {
        let length = data.count
        guard length > 0 else { return nil }
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let bb = blockBuffer else { return nil }
        let copyStatus: OSStatus = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: bb, offsetIntoDestination: 0, dataLength: length)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }
        var sampleSize = length
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 90000),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: bb,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sb = sampleBuffer else { return nil }
        CMSetAttachment(sb, key: kCMSampleAttachmentKey_DisplayImmediately as CFString,
                        value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate)
        return sb
    }
}