import Foundation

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

let vault = CameraCredentialVault(persist: false)
vault.resetAll()

// 1. MAC / host normalization
eq(CameraCredentialVault.normalizeMAC("aa-bb-cc-dd-ee-ff"), "AA:BB:CC:DD:EE:FF", "norm mac")
eq(CameraCredentialVault.normalizeMAC("aabbccddeeff"), "AA:BB:CC:DD:EE:FF", "norm mac plain")
check(CameraCredentialVault.normalizeMAC("00:00:00:00:00:00") == nil, "norm mac zero rejected")
check(CameraCredentialVault.normalizeMAC("not-a-mac") == nil, "norm mac invalid rejected")
eq(CameraCredentialVault.normalizeHost("192.168.3.103"), "192.168.3.103", "norm host")
eq(CameraCredentialVault.normalizeHost("RTSP://192.168.3.103:554/live"), "192.168.3.103", "norm host url")

// 2. empty vault
check(vault.allCameras().isEmpty, "empty cameras")
check(vault.credentialSections().isEmpty, "empty credential sections")
check(vault.camera(ip: "192.168.3.103") == nil, "empty lookup")

// 3. live success records camera + parses rtsp url
vault.recordCameraSuccess(
    host: "192.168.3.103", mac: "aa-bb-cc-dd-ee-ff",
    rtspURL: "rtsp://192.168.3.103:8554/Streaming/Channels/101?x=1",
    username: "admin", password: "12345",
    vendor: "Hikvision", model: "DS-2CD2T47WD-L", source: "海康 SADP",
    verifiedBy: "live"
)
let c1 = vault.camera(ip: "192.168.3.103", mac: nil)
check(c1 != nil, "lookup camera by ip")
eq(c1?.mac, "AA:BB:CC:DD:EE:FF", "saved normalized mac")
eq(c1?.username, "admin", "saved username")
eq(c1?.password, "12345", "saved password")
eq(c1?.rtspPort, 8554, "parsed rtsp port")
eq(c1?.rtspPath, "/Streaming/Channels/101?x=1", "parsed rtsp path")
eq(c1?.verifiedByLabel, "实时画面验证", "verified label live")
eq(c1?.successCount, 1, "success count 1")
check(vault.camera(ip: "192.168.3.103", mac: "AA:BB:CC:DD:EE:FF") != nil, "lookup camera by mac")
eq(vault.camera(ip: "10.0.0.1", mac: "aa-bb-cc-dd-ee-ff")?.ip, "192.168.3.103", "mac priority lookup")

// 4. snapshot success on same camera merges by MAC / IP, keeps rtsp path, updates password
vault.recordCameraSuccess(
    host: "192.168.3.103", mac: nil, rtspURL: nil,
    username: "admin", password: "ABCDEF",
    vendor: "Hikvision", model: "DS-2CD2T47WD-L", source: "ONVIF",
    verifiedBy: "snapshot"
)
let c2 = vault.camera(ip: "192.168.3.103", mac: "aa-bb-cc-dd-ee-ff")
eq(c2?.password, "ABCDEF", "snapshot updates password")
eq(c2?.successCount, 2, "snapshot increments success count")
eq(c2?.rtspPort, 8554, "snapshot preserves rtsp port")
eq(c2?.rtspPath, "/Streaming/Channels/101?x=1", "snapshot preserves rtsp path")
eq(c2?.verifiedByLabel, "HTTP 快照验证", "verified label snapshot")
eq(vault.allCameras().count, 1, "merge keeps one camera")

// 5. second camera without MAC stored by IP; same MAC moves IP without duplicate
vault.recordCameraSuccess(
    host: "192.168.3.104", mac: nil, rtspURL: nil,
    username: "admin", password: "ABCDEF",
    vendor: "Hikvision", model: "CS-E3-X-8A3WF", source: "ONVIF",
    verifiedBy: "snapshot"
)
eq(vault.camera(ip: "192.168.3.104")?.key, "ip:192.168.3.104", "ip keyed camera")
vault.recordCameraSuccess(
    host: "192.168.3.150", mac: "aa-bb-cc-dd-ee-ff", rtspURL: nil,
    username: "admin", password: "12345",
    vendor: "Hikvision", model: "DS-2CD2T47WD-L", source: "海康 SADP",
    verifiedBy: "live"
)
check(vault.camera(ip: "192.168.3.103") == nil, "mac record no longer under old ip")
eq(vault.camera(ip: "192.168.3.103", mac: "AA:BB:CC:DD:EE:FF")?.ip, "192.168.3.150", "mac lookup finds moved camera")
eq(vault.camera(ip: "192.168.3.150", mac: "AA:BB:CC:DD:EE:FF")?.key, "mac:AA:BB:CC:DD:EE:FF", "new ip lookup by mac")
eq(vault.allCameras().count, 2, "two cameras total")
do {
    // 6. brand attempts / success stats
    let r1 = vault.recordAttempt(brandKey: "hik", username: "admin", password: "12345")
    check(r1, "builtin attempt recorded")
    vault.recordCredentialSuccess(brandKey: "hik", username: "admin", password: "12345", countAttempt: false)
    let rWrong = vault.recordAttempt(brandKey: "hik", username: "admin", password: "wrongpass")
    check(!rWrong, "unknown wrong password not recorded")
    check(vault.recordAttempt(brandKey: "hik", username: "admin", password: "admin"), "builtin admin admin attempt recorded")
    check(vault.recordAttempt(brandKey: "hik", username: "admin", password: "admin"), "builtin admin admin second attempt")

    vault.recordCredentialSuccess(brandKey: "hik", username: "admin", password: "custom888", countAttempt: true)
    vault.recordCredentialSuccess(brandKey: "hik", username: "admin", password: "custom888", countAttempt: true)

    let cands = vault.candidates(brandKey: "hik", limit: 3)
    eq(cands.count, 3, "candidates capped at 3")
    eq(cands[0].password, "custom888", "top candidate highest success count at 100%")
    check(!cands[0].isBuiltin, "custom candidate not builtin")
    eq(cands[0].attemptCount, 2, "custom attempts")
    eq(cands[0].successCount, 2, "custom successes")
    eq(cands[1].password, "12345", "default 12345 second at 100%")
    check(cands[1].isBuiltin, "default candidate builtin")
    eq(cands[1].successRate, 1.0, "default 12345 rate")
    eq(cands[2].password, "admin", "failed default admin third")
    eq(cands[2].attemptCount, 2, "failed default attempts")
    eq(cands[2].successCount, 0, "failed default successes")

    // 7. custom verified credential joins candidate pool + sorted by rate
    check(vault.recordAttempt(brandKey: "hik", username: "admin", password: "custom888"), "custom attempt recorded")
    vault.recordCredentialSuccess(brandKey: "hik", username: "admin", password: "custom888", countAttempt: false)
    let c3 = vault.candidates(brandKey: "hik", limit: 3).first
    eq(c3?.attemptCount, 3, "custom attempt count 3")
    eq(c3?.successCount, 3, "custom success count 3")
    eq(c3?.successRate, 1.0, "custom success rate 1.0")

    // 8. sections only show verified credentials, group by brand
    let sections = vault.credentialSections()
    eq(sections.count, 1, "one brand section")
    eq(sections.first?.title, RtspTemplates.brandLabel("hik"), "brand section label")
    eq(sections.first?.entries.count, 2, "only verified entries shown")
    eq(sections.first?.entries.first?.password, "custom888", "sections sorted by success count")

    // 9. EZVIZ no builtin defaults: learned password becomes candidate
    check(vault.candidates(brandKey: "ezviz", limit: 3).isEmpty, "ezviz no builtin candidate")
    vault.recordCredentialSuccess(brandKey: "ezviz", username: "admin", password: "ABCDEF", countAttempt: true)
    let ez = vault.candidates(brandKey: "ezviz", limit: 3)
    eq(ez.count, 1, "ezviz learned candidate")
    eq(ez.first?.password, "ABCDEF", "ezviz learned password")
    eq(ez.first?.successRate, 1.0, "ezviz learned rate")
    check(ez.first?.isBuiltin == false, "ezviz learned not builtin")
    check(!vault.recordAttempt(brandKey: "ezviz", username: "admin", password: "NOPE99"), "ezviz unknown wrong not recorded")
    eq(vault.candidates(brandKey: "ezviz", limit: 3).count, 1, "ezviz pool stays clean")

    // 10. limit=2 respected, unknown brand has no builtin defaults but stores learned
    eq(vault.candidates(brandKey: "hik", limit: 2).count, 2, "limit 2 respected")
    eq(vault.candidates(brandKey: "unknownbrand", limit: 3).count, 3, "unknown brand generic builtin fallback")
    vault.recordCredentialSuccess(brandKey: "unknownbrand", username: "root", password: "pw", countAttempt: true)
    eq(vault.candidates(brandKey: "unknownbrand", limit: 3).first?.password, "pw", "unknown brand learned candidate first")
    check(vault.candidates(brandKey: "unknownbrand", limit: 3).first?.isBuiltin == false, "unknown brand learned not builtin")

    // 11. delete credential
    let customId = sections.first?.entries.first?.id ?? ""
    vault.deleteCredential(id: customId)
    check(!vault.candidates(brandKey: "hik", limit: 3).contains(where: { $0.password == "custom888" }), "deleted credential removed from candidates")

    // 12. delete camera
    let movedKey = "mac:AA:BB:CC:DD:EE:FF"
    vault.deleteCamera(key: movedKey)
    check(vault.camera(ip: "192.168.3.150") == nil, "deleted camera removed")
    eq(vault.allCameras().count, 1, "one camera remains after delete")

    // 13. clear all
    vault.clearAll()
    check(vault.allCameras().isEmpty, "clearAll cameras")
    check(vault.credentialSections().isEmpty, "clearAll credentials")
    check(vault.candidates(brandKey: "ezviz", limit: 3).isEmpty, "clearAll ezviz candidates")
    check(vault.candidates(brandKey: "hik", limit: 3).count == 3, "clearAll hik falls back to builtin order")
    eq(vault.candidates(brandKey: "hik", limit: 3).first?.password, "12345", "fallback builtin hik first 12345")
}

print("VAULT_TEST passed=\(passed) failed=\(failed)")
if failed > 0 { exit(1) }
print("VAULT_TEST_OK")