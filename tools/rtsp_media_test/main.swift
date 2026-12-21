import Foundation

// 纯 Swift 自测：SDP 明细解析、参数集、RTP、H.264/H.265 解包、认证状态、SETUP URL 候选。
// 不依赖网络和 VideoToolbox，Linux / macOS 都能跑。

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    if cond {
        print("  ok  \(msg)")
    } else {
        print("  FAIL \(msg)")
        failures += 1
    }
}
func section(_ name: String) { print("\n== \(name) ==") }

// MARK: 1. SDP 明细解析

section("SDP parse H264 + audio")
let hikSDP = """
v=0
o=- 1 1 IN IP4 192.168.1.64
s=Media Server
t=0 0
a=control:rtsp://192.168.1.64:554/Streaming/Channels/101/
m=video 0 RTP/AVP 96
a=rtpmap:96 H264/90000
a=fmtp:96 packetization-mode=1;profile-level-id=42C01F; sprop-parameter-sets=Z0LAFdkB4I/rARAAAAMAEAAAAwGA8WLkgA==,aMuMsg==
a=control:trackID=1
m=audio 0 RTP/AVP 0
a=rtpmap:0 PCMU/8000
a=control:trackID=2
"""
let tracks = RtspMediaSDP.parse(hikSDP)
check(tracks.count == 2, "two media tracks parsed")
if let v = tracks.first {
    check(v.media == "video" && v.encoding == "H264" && v.payloadType == 96 && v.clockRate == 90000, "video track H264 pt=96 clock=90000")
    check(v.control == "trackID=1", "video control = trackID=1")
    check(v.codec == .h264 && v.isSupportedVideo, "video codec = h264")
    let sets = RtspParameterSets.fromSDP(fmtp: v.fmtp, codec: .h264)
    check(sets.count == 2 && sets[0].count == 25 && sets[1].count == 4, "sprop SPS=25 PPS=4 (got \(sets.map { $0.count }))")
    check((sets[0].first ?? 0) & 0x1F == 7 && (sets[1].first ?? 0) & 0x1F == 8, "SPS type 7, PPS type 8")
}
if tracks.count >= 2 {
    let a = tracks[1]
    check(a.media == "audio" && a.encoding == "PCMU" && a.clockRate == 8000, "audio track PCMU/8000")
    check(a.codec == nil && !a.isSupportedVideo, "audio not treated as supported video")
}

section("SDP parse H265 fmtp")
let hevcSDP = """
v=0
m=video 0 RTP/AVP 98 97
a=rtpmap:97 PCMA/8000
a=rtpmap:98 H265/90000
a=fmtp:98 sprop-vps=AQID;sprop-sps=BAUG;sprop-pps=BwgJ
a=control:trackID=1
"""
let hevcTracks = RtspMediaSDP.parse(hevcSDP)
check(hevcTracks.count == 1, "one track")
if let v = hevcTracks.first {
    check(v.codec == .hevc && v.payloadType == 98 && v.clockRate == 90000, "H265 picked pt=98")
    check(v.control == "trackID=1", "H265 control parsed")
    let sets = RtspParameterSets.fromSDP(fmtp: v.fmtp, codec: .hevc)
    check(sets.count == 3 && sets[0] == [1, 2, 3] && sets[1] == [4, 5, 6] && sets[2] == [7, 8, 9], "H265 VPS/SPS/PPS canonical order")
    check(RtspParameterSets.hevcParamSetType([0x40, 0x01]) == 32, "HEVC type VPS=32")
    check(RtspParameterSets.hevcParamSetType([0x42, 0x01]) == 33, "HEVC type SPS=33")
    check(RtspParameterSets.hevcParamSetType([0x44, 0x01]) == 34, "HEVC type PPS=34")
    check(RtspParameterSets.hevcParamSetType([0x26, 0x01]) == 19, "HEVC type IDR_W_RADL=19")
}

section("fmtp map + base64 start code strip")
let fm = RtspParameterSets.fmtpMap("packetization-mode=1; sprop-parameter-sets=\"AAABZ0x...\"; profile=High")
check(fm["sprop-parameter-sets"] == "AAABZ0x...", "quoted fmtp value stripped")
let withStart: [UInt8] = [0, 0, 0, 1, 0x67, 0x42]
let stripped = RtspParameterSets.stripStartCode(withStart)
check(stripped == [0x67, 0x42], "Annex-B 4-byte start code stripped")
check(RtspParameterSets.stripStartCode([0, 0, 1, 0x68]) == [0x68], "Annex-B 3-byte start code stripped")

// MARK: 2. SETUP URL 候选

section("SETUP URL candidates")
let hikBase = "rtsp://192.168.1.64:554/Streaming/Channels/101/"
let c1 = RtspMediaSDP.setupURLCandidates(control: "trackID=1", base: hikBase, requestURL: "rtsp://192.168.1.64:554/Streaming/Channels/101", host: "192.168.1.64", port: 554)
check(c1.first == "rtsp://192.168.1.64:554/Streaming/Channels/101/trackID=1", "Hikvision Content-Base + trackID=1")

let c2 = RtspMediaSDP.setupURLCandidates(control: "trackID=1", base: nil, requestURL: "rtsp://192.168.1.64:554/Streaming/Channels/101", host: "192.168.1.64", port: 554)
check(c2.first == "rtsp://192.168.1.64:554/Streaming/Channels/101/trackID=1", "no Content-Base uses request URL")

let dahuaBase = "rtsp://192.168.1.108:554/cam/realmonitor?channel=1&subtype=0"
let c3 = RtspMediaSDP.setupURLCandidates(control: "trackID=0", base: dahuaBase, requestURL: dahuaBase, host: "192.168.1.108", port: 554)
check(c3.contains("rtsp://192.168.1.108:554/cam/realmonitor?channel=1&subtype=0/trackID=0"), "Dahua naive append candidate present")
check(c3.contains("rtsp://192.168.1.108:554/cam/realmonitor/trackID=0?channel=1&subtype=0"), "Dahua query-insert candidate present")

let c4 = RtspMediaSDP.setupURLCandidates(control: "rtsp://10.0.0.2:8554/live/track1", base: "rtsp://x/", requestURL: "rtsp://x/", host: "x", port: 554)
check(c4 == ["rtsp://10.0.0.2:8554/live/track1"], "absolute control returned as-is")
let c5 = RtspMediaSDP.setupURLCandidates(control: "*", base: nil, requestURL: "rtsp://10.0.0.2/live", host: "10.0.0.2", port: 554)
check(c5 == ["rtsp://10.0.0.2/live"], "control=* falls back to requestURL")
let c6 = RtspMediaSDP.setupURLCandidates(control: "/track1", base: nil, requestURL: "rtsp://10.0.0.2:8554/live", host: "10.0.0.2", port: 8554)
check(c6 == ["rtsp://10.0.0.2:8554/track1"], "absolute-path control uses origin")
let c7 = RtspMediaSDP.setupURLCandidates(control: nil, base: nil, requestURL: "rtsp://10.0.0.2/live", host: "10.0.0.2", port: 554)
check(c7 == ["rtsp://10.0.0.2/live"], "nil control falls back to requestURL")

// MARK: 3. RTP 解析

section("RTP packet parse")
func makeRTP(marker: Bool, pt: UInt8, seq: UInt16, ts: UInt32, ssrc: UInt32, payload: [UInt8], csrc: [UInt32] = [], ext: [UInt8]? = nil, padding: [UInt8]? = nil) -> [UInt8] {
    var b: [UInt8] = [0x80 | UInt8(csrc.count)]
    if ext != nil { b[0] |= 0x10 }
    if padding != nil { b[0] |= 0x20 }
    b.append((marker ? 0x80 : 0) | pt)
    b.append(UInt8(seq >> 8)); b.append(UInt8(seq & 0xFF))
    b.append(UInt8((ts >> 24) & 0xFF)); b.append(UInt8((ts >> 16) & 0xFF)); b.append(UInt8((ts >> 8) & 0xFF)); b.append(UInt8(ts & 0xFF))
    b.append(UInt8((ssrc >> 24) & 0xFF)); b.append(UInt8((ssrc >> 16) & 0xFF)); b.append(UInt8((ssrc >> 8) & 0xFF)); b.append(UInt8(ssrc & 0xFF))
    for c in csrc {
        b.append(UInt8((c >> 24) & 0xFF)); b.append(UInt8((c >> 16) & 0xFF)); b.append(UInt8((c >> 8) & 0xFF)); b.append(UInt8(c & 0xFF))
    }
    if let ext = ext {
        b.append(0xBE); b.append(0xDE)
        let words = ext.count / 4
        b.append(UInt8(words >> 8)); b.append(UInt8(words & 0xFF))
        b.append(contentsOf: ext)
    }
    b.append(contentsOf: payload)
    if let pad = padding {
        b.append(contentsOf: pad)
        b.append(UInt8(pad.count + 1))
    }
    return b
}

let basic = RtpPacket.parse(makeRTP(marker: true, pt: 96, seq: 5, ts: 0x01020304, ssrc: 0x11223344, payload: [1, 2, 3, 4]))
check(basic != nil, "basic RTP parses")
if let p = basic {
    check(p.marker && p.payloadType == 96 && p.sequence == 5, "marker / pt / seq")
    check(p.timestamp == 0x01020304 && p.ssrc == 0x11223344, "timestamp / ssrc")
    check(p.payload == [1, 2, 3, 4], "payload")
}
check(RtpPacket.parse([0x80, 0x60]) == nil, "short RTP rejected")
check(RtpPacket.parse([0x40] + [UInt8](repeating: 0, count: 11)) == nil, "bad RTP version rejected")
let complex = RtpPacket.parse(makeRTP(marker: false, pt: 97, seq: 65535, ts: 123, ssrc: 1, payload: [9, 8, 7], csrc: [0xAABBCCDD], ext: [0, 0, 0, 1], padding: [0xFF, 0xFF]))
check(complex?.payload == [9, 8, 7], "CSRC + extension + padding stripped")
check(complex?.payloadType == 97 && complex?.sequence == 65535, "complex packet fields")

// MARK: 4. H.264 解包

section("H264 depacketizer (STAP-A / FU-A / timestamp flush)")
let h264 = H264Depacketizer()
let preSets = RtspParameterSets.fromSDP(fmtp: "sprop-parameter-sets=Z0LAFdkB4I/rARAAAAMAEAAAAwGA8WLkgA==,aMuMsg==", codec: .h264)
h264.preload(parameterSets: preSets)
check(h264.codec == .h264, "codec h264")

// STAP-A SPS+PPS at ts=1000 (marker false)
var stapPayload: [UInt8] = [0x78]
for nal in preSets {
    stapPayload.append(UInt8(nal.count >> 8)); stapPayload.append(UInt8(nal.count & 0xFF))
    stapPayload.append(contentsOf: nal)
}
let stapPkt = RtpPacket(marker: false, payloadType: 96, sequence: 1, timestamp: 1000, ssrc: 1, payload: stapPayload)
let outStap = h264.push(stapPkt)
check(outStap.isEmpty, "STAP-A alone emits no frame yet")

// IDR single NAL marker true at same ts
let idrNal: [UInt8] = [0x65, 0x88, 0x84, 0x21, 0xAA]
let outIDR = h264.push(RtpPacket(marker: true, payloadType: 96, sequence: 2, timestamp: 1000, ssrc: 1, payload: idrNal))
check(outIDR.count == 1, "IDR frame emitted")
if let f = outIDR.first {
    check(f.codec == .h264 && f.isKeyframe, "IDR keyframe")
    check(f.nals == [idrNal], "SPS/PPS stripped, IDR kept")
    check(f.parameterSets.count == 2, "frame carries 2 parameter sets")
    check(f.byteCount == idrNal.count, "byteCount")
}

// FU-A P frame at ts=4500 (2 fragments; marker on second)
let pNal: [UInt8] = [0x41, 1, 2, 3, 4, 5, 6, 7]
let fuIndicator: UInt8 = (pNal[0] & 0xE0) | 28
let frag1: [UInt8] = [fuIndicator, 0x80 | 0x01, 1, 2, 3] // start
let frag2: [UInt8] = [fuIndicator, 0x40 | 0x01, 4, 5, 6, 7] // end
let fuOut1 = h264.push(RtpPacket(marker: false, payloadType: 96, sequence: 3, timestamp: 4500, ssrc: 1, payload: frag1))
check(fuOut1.isEmpty, "FU-A start emits nothing")
let fuOut2 = h264.push(RtpPacket(marker: true, payloadType: 96, sequence: 4, timestamp: 4500, ssrc: 1, payload: frag2))
check(fuOut2.count == 1, "FU-A end emits frame")
if let f = fuOut2.first {
    check(f.nals == [pNal], "FU-A reassembled correctly")
    check(!f.isKeyframe, "P frame not key")
    check(f.timestamp == 4500, "PTS timestamp")
}

// Timestamp change without marker should flush previous AU, then process new packet
let p2: [UInt8] = [0x41, 0xAA, 0xBB]
let noMarker = h264.push(RtpPacket(marker: false, payloadType: 96, sequence: 5, timestamp: 9000, ssrc: 1, payload: p2))
check(noMarker.isEmpty, "packet without marker waits")
let nextTs = h264.push(RtpPacket(marker: true, payloadType: 96, sequence: 6, timestamp: 12000, ssrc: 1, payload: [0x41, 0xCC]))
check(nextTs.count == 2, "timestamp change flushed previous frame and emitted new one")
if nextTs.count == 2 {
    check(nextTs[0].timestamp == 9000 && nextTs[0].nals == [p2], "flushed frame matches previous AU")
    check(nextTs[1].timestamp == 12000 && nextTs[1].nals == [[0x41, 0xCC]], "new frame emitted")
}

// In-band SPS/PPS (new values) + IDR → parameter version bumps, frame has updated sets
let newSPS: [UInt8] = preSets[0] + [0x00]
let newPPS: [UInt8] = preSets[1] + [0x01]
let vBefore = nextTs.last?.parameterSetsVersion ?? 0
_ = h264.push(RtpPacket(marker: false, payloadType: 96, sequence: 7, timestamp: 15000, ssrc: 1, payload: newSPS))
_ = h264.push(RtpPacket(marker: false, payloadType: 96, sequence: 8, timestamp: 15000, ssrc: 1, payload: newPPS))
let inbandOut = h264.push(RtpPacket(marker: true, payloadType: 96, sequence: 9, timestamp: 15000, ssrc: 1, payload: [0x65, 0x01]))
check(inbandOut.count == 1 && inbandOut[0].isKeyframe, "in-band new SPS/PPS + IDR emitted")
if let f = inbandOut.first {
    check(f.parameterSets == [newSPS, newPPS], "new parameter sets captured")
    check(f.parameterSetsVersion > vBefore, "parameterSetsVersion bumped")
    check(f.nals == [[0x65, 0x01]], "SPS/PPS excluded from sample")
}

// MARK: 5. H.265 解包

section("H265 depacketizer (FU / AP / parameter sets)")
let h265 = H265Depacketizer()
let vps: [UInt8] = [0x40, 0x01, 0x0C, 0x01]
let sps5: [UInt8] = [0x42, 0x01, 0x01, 0x60]
let pps5: [UInt8] = [0x44, 0x01, 0xC0]
h265.preload(parameterSets: [vps, sps5, pps5])
check(h265.codec == .hevc, "codec h265")

// FU for IDR type 19 (2-byte NAL header + data)
let hevcIdr: [UInt8] = [0x26, 0x01, 0xAF, 0x08, 0x11, 0x22, 0x33]
let h265Frag1: [UInt8] = [0x62, 0x01, 0x80 | 19, 0xAF, 0x08]
let h265Frag2: [UInt8] = [0x62, 0x01, 0x40 | 19, 0x11, 0x22, 0x33]
_ = h265.push(RtpPacket(marker: false, payloadType: 98, sequence: 1, timestamp: 100, ssrc: 2, payload: h265Frag1))
let h265Out = h265.push(RtpPacket(marker: true, payloadType: 98, sequence: 2, timestamp: 100, ssrc: 2, payload: h265Frag2))
check(h265Out.count == 1, "H265 FU frame emitted")
if let f = h265Out.first {
    check(f.codec == .hevc && f.isKeyframe, "H265 IDR keyframe")
    check(f.nals == [hevcIdr], "H265 FU reassembly + 2-byte header rebuild")
    check(f.parameterSets == [vps, sps5, pps5], "H265 3 parameter sets in order")
}

// AP (type 48) containing two NALs: SEI(39) + non-IDR slice(1)
let sei5: [UInt8] = [0x4E, 0x01, 0xAA] // type 39
let slice5: [UInt8] = [0x02, 0x01, 0xBB, 0xCC] // type 1
var apPayload: [UInt8] = [0x60, 0x01] // payload header type 48
apPayload.append(UInt8(sei5.count >> 8)); apPayload.append(UInt8(sei5.count & 0xFF)); apPayload.append(contentsOf: sei5)
apPayload.append(UInt8(slice5.count >> 8)); apPayload.append(UInt8(slice5.count & 0xFF)); apPayload.append(contentsOf: slice5)
let apOut = h265.push(RtpPacket(marker: true, payloadType: 98, sequence: 3, timestamp: 4000, ssrc: 2, payload: apPayload))
check(apOut.count == 1, "H265 AP frame emitted")
if let f = apOut.first {
    check(!f.isKeyframe, "H265 AP non-IDR not key")
    check(f.nals == [sei5, slice5], "H265 AP NALs parsed")
}

// CRA (type 21) counts as keyframe
let craNal: [UInt8] = [0x2A, 0x01, 0x77] // type 21 -> 21<<1 = 42 = 0x2A
let craOut = h265.push(RtpPacket(marker: true, payloadType: 98, sequence: 4, timestamp: 8000, ssrc: 2, payload: craNal))
check(craOut.first?.isKeyframe == true, "H265 CRA (21) treated as keyframe")

// MARK: 6. 长度前缀封装 / 交织通道解析 / 认证状态

section("length-prefixed sample + helpers + auth state")
let lp = RtspNALTool.lengthPrefixed([[0x65, 0x01, 0x02], [0x41]])
check(lp == Data([0, 0, 0, 3, 0x65, 0x01, 0x02, 0, 0, 0, 1, 0x41]), "4-byte length prefix per NAL")

check(RtspLiveStream.parseInterleaved("RTP/AVP/TCP;unicast;interleaved=0-1;ssrc=123")?.0 == 0, "interleaved 0-1 -> rtp channel 0")
check(RtspLiveStream.parseInterleaved("RTP/AVP/TCP;unicast;interleaved=2-3;ssrc=123")?.1 == 3, "interleaved 2-3 -> rtcp channel 3")
check(RtspLiveStream.parseInterleaved("RTP/AVP/TCP;unicast") == nil, "missing interleaved -> nil")

let authState = RtspAuthState(username: "admin", password: "admin123")
check(authState.header(method: "DESCRIBE", uri: "rtsp://x/live") == nil, "no challenge -> no auth header")
authState.setChallenge("Digest realm=\"MockCam\", nonce=\"abc\", qop=\"auth\", algorithm=MD5")
let h1 = authState.header(method: "DESCRIBE", uri: "rtsp://x/live")
let h2 = authState.header(method: "SETUP", uri: "rtsp://x/live/trackID=1")
check(authState.modeName == "Digest", "modeName Digest")
check(h1?.contains("nc=00000001") == true && h1?.contains("uri=\"rtsp://x/live\"") == true, "digest first request nc=1 + uri")
check(h2?.contains("nc=00000002") == true && h2?.contains("uri=\"rtsp://x/live/trackID=1\"") == true, "digest second request nc=2 + new uri")
let basicState = RtspAuthState(username: "cam", password: "12345")
basicState.setChallenge("Basic realm=\"Cam\"")
check(basicState.modeName == "Basic", "modeName Basic")
check(basicState.header(method: "DESCRIBE", uri: "rtsp://x/") == "Basic " + Data("cam:12345".utf8).base64EncodedString(), "basic header value")

// MARK: 7. 常见品牌模板 / 品牌识别 / 自动试连候选 / 占位符

section("brand RTSP templates + auto candidates")
check(RtspTemplates.brandKey(vendor: "MERCURY", source: "ONVIF", model: "MIPC3286W-4") == "tplink", "MERCURY MIPC -> tplink")
check(RtspTemplates.path(for: "MERCURY", source: "ONVIF", model: "MIPC3286W-4") == "/stream1", "MERCURY main path /stream1")
check(RtspTemplates.name(for: "MERCURY", source: "ONVIF", model: "MIPC3286W-4") == "水星/TP-LINK模板", "MERCURY template name")
check(RtspTemplates.brandKey(vendor: nil, source: "ONVIF", model: "TL-IPC44AW") == "tplink", "TL-IPC model -> tplink")
check(RtspTemplates.brandKey(vendor: "TP-LINK", source: "ONVIF") == "tplink", "TP-LINK vendor -> tplink")
check(RtspTemplates.brandKey(vendor: "Hikvision", source: "SADP") == "hik", "Hikvision -> hik")
check(RtspTemplates.path(for: "Hikvision", source: "SADP") == "/Streaming/Channels/101", "Hik main path")
check(RtspTemplates.brandKey(vendor: "EZVIZ", source: "ONVIF") == "ezviz", "EZVIZ before hik")
check(RtspTemplates.path(for: "EZVIZ", source: "ONVIF") == "/h264/ch1/main/av_stream", "EZVIZ main path")
check(RtspTemplates.brandKey(vendor: "Dahua", source: "DHDiscover") == "dahua", "Dahua -> dahua")
check(RtspTemplates.brandKey(vendor: "Imou", source: "ONVIF") == "imou", "Imou before dahua")
check(RtspTemplates.path(for: "Imou", source: "ONVIF") == "/cam/realmonitor?channel=1&subtype=0", "Imou main path")
check(RtspTemplates.brandKey(vendor: "Uniview", source: "ONVIF") == "uniview", "Uniview -> uniview")
check(RtspTemplates.path(for: "Uniview", source: "ONVIF") == "/media/video1", "Uniview main path")
check(RtspTemplates.brandKey(vendor: "Jooan", source: "ONVIF", model: "JA-C9") == "xm", "Jooan -> xm")
check(RtspTemplates.brandKey(vendor: "Tiandy", source: "ONVIF") == "tiandy", "Tiandy -> tiandy")
check(RtspTemplates.brandKey(vendor: "Topsee", source: "ONVIF") == "topsee", "Topsee -> topsee")
check(RtspTemplates.brandKey(vendor: "Gwell", source: "ONVIF") == "gwell", "Gwell -> gwell")
check(RtspTemplates.brandKey(vendor: "Reolink", source: "ONVIF") == "reolink", "Reolink -> reolink")
check(RtspTemplates.brandKey(vendor: "Unknown", source: "ONVIF") == "generic", "unknown -> generic")
check(RtspTemplates.groups.count >= 10, "at least 10 brand groups")
check(RtspTemplates.groups.allSatisfy { g in
    g.presets.contains { $0.role == .main } && g.presets.contains { $0.role == .sub }
}, "every brand group has main and sub")
let presetIDs = RtspTemplates.allPresets.map { $0.id }
check(Set(presetIDs).count == presetIDs.count, "preset ids unique")

let xmResolved = RtspTemplates.applyPlaceholders("/user={user}&password={pass}&channel=1&stream=0.sdp?real_stream", username: "", password: "a&b@c")
check(xmResolved == "/user=admin&password=a%26b%40c&channel=1&stream=0.sdp?real_stream", "placeholder user default admin + encode password")
let xmResolved2 = RtspTemplates.applyPlaceholders("/user={user}&password={pass}", username: "cam", password: "p w")
check(xmResolved2 == "/user=cam&password=p%20w", "placeholder honors username + space encoding")

let patched = RtspTemplates.patchCredentialsInURL("rtsp://192.168.1.50:554/user=admin&password=&channel=1&stream=0.sdp?real_stream", username: "admin", password: "Abc123!@")
check(patched == "rtsp://192.168.1.50:554/user=admin&password=Abc123%21%40&channel=1&stream=0.sdp?real_stream", "patch query password in XM style URL")
check(RtspTemplates.patchCredentialsInURL("rtsp://192.168.1.10:554/stream1", username: "admin", password: "x") == "rtsp://192.168.1.10:554/stream1", "normal URL untouched by credential patch")

let mercuryCandidates = RtspTemplates.autoCandidates(currentURL: "rtsp://192.168.1.220:554/stream1", username: "admin", password: "pw",
                                                    vendor: "MERCURY", model: "MIPC3286W-4", source: "ONVIF")
check(mercuryCandidates.first == "rtsp://192.168.1.220:554/stream2", "Mercury sub stream is first fallback")
check(!mercuryCandidates.contains("rtsp://192.168.1.220:554/stream1"), "current URL excluded from candidates")
check(mercuryCandidates.contains("rtsp://192.168.1.220:554/stream1&channel=2"), "Mercury dual-lens alternate included")
check(mercuryCandidates.contains("rtsp://192.168.1.220:554/Streaming/Channels/101"), "Hik main in fallback list")
check(mercuryCandidates.contains("rtsp://192.168.1.220:554/cam/realmonitor?channel=1&subtype=0"), "Dahua main in fallback list")
check(mercuryCandidates.contains("rtsp://192.168.1.220:554/media/video1"), "Uniview main in fallback list")
check(mercuryCandidates.contains("rtsp://192.168.1.220:554/onvif1"), "generic ONVIF in fallback list")
check(mercuryCandidates.allSatisfy { $0.hasPrefix("rtsp://192.168.1.220:554/") }, "candidates share host/port")

let unknownCandidates = RtspTemplates.autoCandidates(currentURL: "rtsp://192.168.1.220:554/Streaming/Channels/101", username: "admin", password: "pw",
                                                      vendor: nil, source: "ONVIF")
check(unknownCandidates.first == "rtsp://192.168.1.220:554/cam/realmonitor?channel=1&subtype=0", "unknown brand tries Dahua main first")
check(unknownCandidates.contains("rtsp://192.168.1.220:554/stream1"), "unknown brand tries TP-LINK /stream1")
check(unknownCandidates.contains("rtsp://192.168.1.220:554/h264/ch1/main/av_stream"), "unknown brand tries Hik legacy path")
check(!unknownCandidates.contains("rtsp://192.168.1.220:554/Streaming/Channels/101"), "current Hik main excluded")

let xmCandidates = RtspTemplates.autoCandidates(currentURL: "rtsp://192.168.1.60:554/Streaming/Channels/101", username: "admin", password: "abc&123",
                                                 vendor: nil, source: "ONVIF")
check(xmCandidates.contains("rtsp://192.168.1.60:554/user=admin&password=abc%26123&channel=1&stream=0.sdp?real_stream"), "XM candidate gets encoded credentials")
check(xmCandidates.contains("rtsp://192.168.1.60:554/user=admin&password=abc%26123&channel=1&stream=1.sdp?real_stream"), "XM sub candidate gets encoded credentials")

section("default credentials by brand")
check(RtspTemplates.defaultCredentials(vendor: "Hikvision", source: "SADP").first == RtspDefaultCredential(username: "admin", password: "12345"), "Hikvision first default admin/12345")
check(RtspTemplates.defaultCredentials(vendor: "Dahua", source: "DHDiscover").first == RtspDefaultCredential(username: "admin", password: "admin"), "Dahua first default admin/admin")
check(RtspTemplates.defaultCredentials(vendor: "MERCURY", source: "ONVIF", model: "MIPC3286W-4").contains(RtspDefaultCredential(username: "admin", password: "admin")), "Mercury includes admin/admin")
check(RtspTemplates.defaultCredentials(vendor: "Uniview", source: "ONVIF").first == RtspDefaultCredential(username: "admin", password: "123456"), "Uniview default admin/123456")
check(RtspTemplates.defaultCredentials(vendor: "Tiandy", source: "ONVIF").first == RtspDefaultCredential(username: "admin", password: "111111"), "Tiandy default admin/111111")
check(RtspTemplates.defaultCredentials(vendor: "Jooan", source: "ONVIF").contains(RtspDefaultCredential(username: "admin", password: "")), "XM/Jooan includes admin + empty password")
check(RtspTemplates.defaultCredentials(vendor: "EZVIZ", source: "ONVIF").isEmpty, "EZVIZ has no fixed default password")
check(RtspTemplates.defaultCredentials(vendor: "Imou", source: "ONVIF").isEmpty, "Imou has no fixed default password")
check(RtspTemplates.defaultCredentials(vendor: nil, source: "ONVIF").count <= RtspTemplates.maxDefaultCredentialAttempts, "generic default candidates capped")
check(RtspTemplates.groups.allSatisfy { g in
    RtspTemplates.defaultCredentials(vendor: g.id, source: "x").count <= RtspTemplates.maxDefaultCredentialAttempts
}, "all brand default candidates <= max attempts")
check(RtspTemplates.groups.allSatisfy { g in
    !RtspTemplates.credentialHint(for: g.id, source: "x").isEmpty
}, "every brand has a credential hint")
let xmCleared = RtspTemplates.patchCredentialsInURL("rtsp://192.168.1.60:554/user=admin&password=admin&channel=1&stream=0.sdp?real_stream", username: "admin", password: "")
check(xmCleared == "rtsp://192.168.1.60:554/user=admin&password=&channel=1&stream=0.sdp?real_stream", "empty default password clears query password in XM URL")

// MARK: 汇总

print("")
if failures == 0 {
    print("ALL RTSP MEDIA TESTS PASS")
    exit(0)
} else {
    print("\(failures) TEST(S) FAILED")
    exit(1)
}