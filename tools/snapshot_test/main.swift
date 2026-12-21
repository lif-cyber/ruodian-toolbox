import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

var passed = 0
var failed = 0

func check(_ cond: Bool, _ name: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(name)")
    }
}

func eq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
    if a == b {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(name)  got=\(a)  want=\(b)")
    }
}

// MARK: - 品牌识别与型号推断

eq(RtspTemplates.brandKey(vendor: nil, source: "ONVIF", model: "CS-E3-X-8A3WF"), "ezviz", "CS- model prefix infers EZVIZ")
eq(RtspTemplates.brandKey(vendor: "海康威视", source: "SADP", model: "CS-E3-X-8A3WF"), "ezviz", "Hikvision + CS- model still EZVIZ")
eq(RtspTemplates.brandKey(vendor: "Hikvision", source: "ONVIF", model: "DS-2CD2T47WD-L"), "hik", "Hikvision DS model stays hik")
eq(RtspTemplates.brandKey(vendor: nil, source: "ONVIF", model: "CS-E3-X-8A3WF"), "ezviz", "SnapshotPlanner brandKey uses CS- too")
eq(RtspTemplates.defaultCredentials(vendor: nil, source: "ONVIF", model: "CS-E3-X-8A3WF").count, 0, "EZVIZ has no public default passwords")
eq(RtspTemplates.defaultCredentials(vendor: "Hikvision", source: "ONVIF", model: "DS-2CD2T47WD-L").first?.display, "admin / 12345", "Hikvision first default credential")

// MARK: - 快照路径规划

func req(ip: String = "192.168.3.103", port: UInt16 = 80, vendor: String? = nil, model: String? = nil, source: String = "", custom: String = "") -> SnapshotRequest {
    SnapshotRequest(ip: ip, port: port, customPath: custom, username: "", password: "", vendor: vendor, model: model, source: source)
}

let ezCands = SnapshotPlanner.candidates(for: req(model: "CS-E3-X-8A3WF"))
eq(ezCands.first?.path, "/cgi-bin/snapshot.cgi", "EZVIZ first candidate is CGI snapshot")
check(ezCands.contains(where: { $0.path == "/ISAPI/Streaming/channels/101/picture" }), "EZVIZ includes Hikvision ISAPI main snapshot")
check(ezCands.count <= 6, "EZVIZ candidate count <= 6")
eq(ezCands.first?.urlString(ip: "192.168.3.103", port: 80), "http://192.168.3.103/cgi-bin/snapshot.cgi", "port 80 omitted in snapshot URL")
eq(ezCands.first?.urlString(ip: "192.168.3.103", port: 8080), "http://192.168.3.103:8080/cgi-bin/snapshot.cgi", "non-80 port kept in snapshot URL")

let hikCands = SnapshotPlanner.candidates(for: req(vendor: "Hikvision", model: "DS-2CD2T47WD-L"))
eq(hikCands.first?.path, "/ISAPI/Streaming/channels/101/picture", "Hikvision first candidate is ISAPI main")
let dahuaCands = SnapshotPlanner.candidates(for: req(vendor: "Dahua", model: "DH-IPC-HFW2433M-LA"))
eq(dahuaCands.first?.path, "/cgi-bin/snapshot.cgi?channel=1&subtype=0", "Dahua first candidate is CGI main")
let tpCands = SnapshotPlanner.candidates(for: req(vendor: "TP-LINK", model: "TL-IPC44AW"))
eq(tpCands.first?.path, "/cgi-bin/snapshot.cgi", "TP-LINK/水星 first candidate is CGI snapshot")
let genCands = SnapshotPlanner.candidates(for: req())
eq(genCands.first?.path, "/cgi-bin/snapshot.cgi", "Generic first candidate is CGI snapshot")
eq(Set(genCands.map { $0.path }).count, genCands.count, "Generic candidates deduplicated")

let custom = SnapshotPlanner.candidates(for: req(custom: "ISAPI/Streaming/channels/102/picture"))
eq(custom.count, 1, "Custom path yields one candidate")
eq(custom.first?.path, "/ISAPI/Streaming/channels/102/picture", "Custom path gets leading slash")
eq(custom.first?.name, "自定义路径", "Custom path display name")

let full = SnapshotPlanner.candidates(for: req(custom: "http://192.168.3.103/custom.jpg?x=1"))
eq(full.count, 1, "Full URL custom yields one candidate")
eq(full.first?.isFullURL, true, "Full URL marked as full URL")
eq(full.first?.urlString(ip: "10.0.0.1", port: 9999), "http://192.168.3.103/custom.jpg?x=1", "Full URL preserved verbatim")

// MARK: - 图片签名识别

func bytes(_ b: [UInt8], padTo: Int = 16) -> Data {
    var arr = b
    while arr.count < padTo { arr.append(0x20) }
    return Data(arr)
}
eq(SnapshotImageKind.detect(bytes([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])), .jpeg, "JPEG magic detected")
eq(SnapshotImageKind.detect(bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), .png, "PNG magic detected")
eq(SnapshotImageKind.detect(bytes([0x42, 0x4D, 0x00, 0x00])), .bmp, "BMP magic detected")
eq(SnapshotImageKind.detect(bytes(Array("GIF89a".utf8))), .gif, "GIF magic detected")
eq(SnapshotImageKind.detect(bytes([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])), .webp, "WebP magic detected")
eq(SnapshotImageKind.detect(bytes(Array("<html>login</html>".utf8))), nil, "HTML is not an image")
eq(SnapshotImageKind.detect(Data()), nil, "Empty data is not an image")

// MARK: - HTTP 响应分类

let jpeg = bytes([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
eq(SnapshotPlanner.classify(status: 200, contentType: "image/jpeg", data: jpeg), .image(.jpeg), "200 + JPEG bytes recognized as image")
eq(SnapshotPlanner.classify(status: 200, contentType: "image/jpeg", data: jpeg), .image(.jpeg), "200 + JPEG magic recognized as image")
eq(SnapshotPlanner.classify(status: 401, contentType: "text/plain", data: Data()), .authRequired, "401 is authRequired")
eq(SnapshotPlanner.classify(status: 403, contentType: "text/plain", data: Data()), .forbidden, "403 is forbidden")
eq(SnapshotPlanner.classify(status: 404, contentType: "text/html", data: Data()), .notFound, "404 is notFound")
eq(SnapshotPlanner.classify(status: 500, contentType: "text/plain", data: Data()), .serverError, "500 is serverError")
eq(SnapshotPlanner.classify(status: 200, contentType: "text/html", data: bytes(Array("<html><body>请登录 password</body></html>".utf8))), .loginPage, "HTML login page detected")
eq(SnapshotPlanner.classify(status: 200, contentType: "application/json", data: bytes(Array("{\"ok\":false}".utf8))), .notImage, "JSON is notImage")
eq(SnapshotPlanner.classify(status: 200, contentType: "image/jpeg", data: Data()), .empty, "200 empty body is empty")

// MARK: - WWW-Authenticate 解析

eq(SnapshotPlanner.pickChallenge("Basic realm=\"cam\""), "Basic realm=\"cam\"", "Basic challenge preserved")
eq(SnapshotPlanner.pickChallenge("Digest realm=\"cam\", nonce=\"abc\""), "Digest realm=\"cam\", nonce=\"abc\"", "Digest challenge preserved")
eq(SnapshotPlanner.pickChallenge("Basic realm=\"a\", Digest realm=\"b\", nonce=\"n\""), "Digest realm=\"b\", nonce=\"n\"", "Digest preferred when multiple challenges")

let basic = RtspAuth.make(from: "Basic realm=\"cam\"", username: "admin", password: "12345", method: "GET", uri: "/cgi-bin/snapshot.cgi", cnonce: "abc")
eq(basic?.modeName, "Basic", "HTTP Basic auth builder works")
eq(basic?.headerValue, "Basic YWRtaW46MTIzNDU=", "HTTP Basic header base64 correct")

let digest = RtspAuth.make(from: "Digest realm=\"mockcam\", nonce=\"mocknonce20261221\", qop=\"auth\"", username: "admin", password: "12345", method: "GET", uri: "/ISAPI/Streaming/channels/101/picture", cnonce: "1234567890abcdef", nc: "00000001")
eq(digest?.modeName, "Digest", "HTTP Digest auth builder works")
check((digest?.headerValue ?? "").hasPrefix("Digest "), "HTTP Digest header starts with Digest")
check((digest?.headerValue ?? "").contains("uri=\"/ISAPI/Streaming/channels/101/picture\""), "HTTP Digest header carries URI")
check((digest?.headerValue ?? "").contains("qop=auth"), "HTTP Digest header carries qop")

// MARK: - 可选：真实 mock server 端到端（基础认证 / 摘要认证 / 路径回退 / 默认账号）

if let ip = ProcessInfo.processInfo.environment["SNAP_TEST_IP"], !ip.isEmpty {
    let env = ProcessInfo.processInfo.environment
    let port = UInt16(env["SNAP_TEST_PORT"] ?? "18092") ?? 18092
    let user = env["SNAP_TEST_USER"] ?? ""
    let pass = env["SNAP_TEST_PASS"] ?? ""
    let vendor = env["SNAP_TEST_VENDOR"]
    let model = env["SNAP_TEST_MODEL"]
    let expectDefault = env["SNAP_TEST_EXPECT_DEFAULT"] == "1"
    let customPath = env["SNAP_TEST_PATH"] ?? ""
    let request = SnapshotRequest(ip: ip, port: port, customPath: customPath, username: user, password: pass,
                                  vendor: vendor, model: model, source: "ONVIF", timeout: 5)

    final class Box: @unchecked Sendable {
        var outcome: SnapshotOutcome?
    }
    let box = Box()
    let sem = DispatchSemaphore(value: 0)
    Task {
        box.outcome = await SnapshotClient.fetch(request)
        sem.signal()
    }
    sem.wait()

    if let o = box.outcome, let s = o.success {
        print("SNAP_LIVE_OK candidate=\(s.candidate.name) path=\(s.candidate.path) auth=\(s.authMode) usedDefault=\(s.usedDefaultCredential) matched=\(s.matchedCredential ?? "-") bytes=\(s.data.count) attempts=\(o.attempts.count)")
        check(s.data.starts(with: [0xFF, 0xD8, 0xFF]), "live snapshot data is JPEG")
        if expectDefault { check(s.usedDefaultCredential, "live snapshot auto matched default credential") }
    } else {
        let o = box.outcome
        print("SNAP_LIVE_FAIL message=\(o?.message ?? "nil") attempts=\(o?.attempts.count ?? -1)")
        for a in o?.attempts ?? [] { print("  attempt \(a.candidateName) status=\(a.status.map(String.init) ?? "-") \(a.summary) | \(a.detail)") }
        check(false, "live snapshot fetch succeeds")
    }
}

print("SNAPSHOT TEST RESULT passed=\(passed) failed=\(failed)")
exit(failed == 0 ? 0 : 1)