import Foundation

var passed = 0
var failed = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { passed += 1 } else { failed += 1; print("FAIL: \(msg)") }
}
func url(_ s: String) -> URL? { URL(string: s) }

// 1. 臻识：标题命中
do {
    let m = PlateGateVendors.match(title: "臻识科技 车牌识别相机 C5R5L Web 管理", body: "<html><form><input type='password'></form></html>", server: "nginx", url: url("http://192.168.1.100/"), port: 80)
    check(m?.vendorKey == "vz", "VZ title match")
    check(m?.model == "C5R5L", "VZ model extract, got \(m?.model ?? "nil")")
    check(PlateGateVendors.credentials(for: "vz").first?.display == "admin / admin", "VZ first cred admin/admin")
    check(PlateGateVendors.hint(for: "vz").contains("192.168.1.100"), "VZ hint default IP")
}

// 2. 臻识：188/19099 端口兜底
let vzPort = PlateGateVendors.match(title: "Web 登录", body: "<html><body><input type='password'>登录</form></body></html>", server: "", url: url("http://10.0.0.8:19099/"), port: 19099)
check(vzPort?.vendorKey == "vz", "VZ 19099 port fallback")

// 3. 华夏智信
do {
    let m = PlateGateVendors.match(title: "华夏智信车牌识别一体机 登录", body: "<html>请登录</html>", server: "GoAhead", url: url("http://192.168.55.100/"), port: 80)
    check(m?.vendorKey == "hxzx", "HXZX title match")
    check(PlateGateVendors.credentials(for: "hxzx").first?.display == "admin / 123456", "HXZX first cred admin/123456")
    check(PlateGateVendors.hint(for: "hxzx").contains("192.168.55.100"), "HXZX hint default IP")
}

// 4. 芊熠
do {
    let m = PlateGateVendors.match(title: "芊熠智能车牌相机 V83 登录", body: "<html>车牌识别 登录</html>", server: "", url: url("http://192.168.0.10/"), port: 80)
    check(m?.vendorKey == "qy", "QY title match")
    check(m?.model == "V83", "QY model V83, got \(m?.model ?? "nil")")
    check(PlateGateVendors.credentials(for: "qy").first?.display == "admin / admin", "QY first cred admin/admin")
}

// 5. 信路通
let xlt = PlateGateVendors.match(title: "信路通智能相机登录", body: "<html>车牌识别</html>", server: "", url: url("http://192.168.1.90/"), port: 80)
check(xlt?.vendorKey == "xlt", "XLT title match")

// 6. 中控智慧
do {
    let m = PlateGateVendors.match(title: "中控智慧车牌识别摄像机 登录", body: "<html>管理后台</html>", server: "lighttpd", url: url("http://192.168.1.88/"), port: 80)
    check(m?.vendorKey == "zkteco", "ZKTeco match")
    check(PlateGateVendors.credentials(for: "zkteco").first?.display == "admin / 123456", "ZKTeco first cred admin/123456")
}

// 7. 海康 / 大华
let hik = PlateGateVendors.match(title: "海康威视车牌识别相机 登录", body: "<html>login</html>", server: "", url: url("http://192.168.1.64/"), port: 80)
check(hik?.vendorKey == "hik", "Hikvision plate match")
check(PlateGateVendors.credentials(for: "hik").first?.display == "admin / 12345", "Hik first cred admin/12345")
let dahua = PlateGateVendors.match(title: "大华车牌识别一体机", body: "<html>车牌识别 登录</html>", server: "", url: url("http://192.168.1.108/"), port: 80)
check(dahua?.vendorKey == "dahua", "Dahua plate match")
check(PlateGateVendors.credentials(for: "dahua").first?.display == "admin / admin", "Dahua first cred admin/admin")

// 8. 科拓：URL 路径 + 默认账号
do {
    let m = PlateGateVendors.match(title: "停车收费系统", body: "<html><form>kt_login 登录</form></html>", server: "", url: url("http://192.168.8.211:8080/kt_login/index.aspx"), port: 8080)
    check(m?.vendorKey == "keytop", "Keytop match by kt_login")
    check(m?.loginPath == "/kt_login/index.aspx", "Keytop loginPath")
    check(PlateGateVendors.credentials(for: "keytop").first?.display == "admin / 123123", "Keytop first cred admin/123123")
    let root = PlateGateVendors.match(title: "科拓停车管理系统", body: "<html>登录</html>", server: "", url: url("http://192.168.8.211:8080/"), port: 8080)
    check(root?.loginPath == "/kt_login/index.aspx", "Keytop default login path")
    check(PlateGateVendors.loginURLString(ip: "192.168.8.211", port: 8080, scheme: "http", loginPath: root?.loginPath) == "http://192.168.8.211:8080/kt_login/index.aspx", "Keytop login URL")
}

// 9. 捷顺（含云端入口说明）
do {
    let m = PlateGateVendors.match(title: "捷顺停车场管理系统 登录", body: "<html>月租车 道闸 白名单</html>", server: "", url: url("http://192.168.1.200/"), port: 80)
    check(m?.vendorKey == "jieshun", "Jieshun match")
    check(PlateGateVendors.cloudURL(for: "jieshun") == "https://admin.jieshun.cn/", "Jieshun cloud URL")
}

// 10. 通用车牌/道闸网页（未识别品牌）
do {
    let m = PlateGateVendors.match(title: "停车场车牌识别系统", body: "<html><form><input type='password'>月租车 白名单 登录</form></html>", server: "nginx", url: url("http://192.168.1.150/"), port: 80)
    check(m?.vendorKey == "generic", "Generic plate match")
    check(PlateGateVendors.credentials(for: "generic").count == 3, "Generic 3 creds")
    check(PlateGateVendors.credentials(for: "generic").first?.display == "admin / admin", "Generic first cred")
}

// 11. 普通路由器/公司官网不应误报
let router = PlateGateVendors.match(title: "TP-LINK 路由器管理", body: "<html>上网设置 WiFi 管理 登录</html>", server: "TP-LINK", url: url("http://192.168.1.1/"), port: 80)
check(router == nil, "Router page not matched, got \(router?.vendorKey ?? "nil")")
let genericSite = PlateGateVendors.match(title: "某某科技有限公司", body: "<html>海康威视是行业客户之一，欢迎登录</html>", server: "nginx", url: url("http://192.168.1.50/"), port: 80)
check(genericSite == nil, "Generic company page not matched, got \(genericSite?.vendorKey ?? "nil")")

// 12. 默认账号数量与去重
for p in PlateGateVendors.profiles {
    let creds = PlateGateVendors.credentials(for: p.id)
    check(!creds.isEmpty, "\(p.id) has credentials")
    check(creds.count <= PlateGateVendors.maxCredentialAttempts, "\(p.id) cred count <= 3")
    check(Set(creds.map { "\($0.username)\n\($0.password)" }).count == creds.count, "\(p.id) creds unique")
}
check(PlateGateVendors.credentials(for: "hik").count == 3, "Hik capped 3")

// 13. makeDevice 集成
do {
    let d = PlateGateVendors.makeDevice(ip: "192.168.1.100", port: 80, scheme: "http", title: "臻识车牌识别相机 登录", server: "nginx", url: url("http://192.168.1.100/"), body: "<html>车牌识别 登录</html>")
    check(d?.id == "192.168.1.100:80", "device id")
    check(d?.vendorKey == "vz", "device vendor")
    check(d?.addressText == "http://192.168.1.100", "address text default port")
    check(d?.loginURLText == "http://192.168.1.100/", "login URL text")
    check(d?.credentials.first?.display == "admin / admin", "device creds")
}

// 14. URL 拼接
check(PlateGateVendors.loginURLString(ip: "192.168.1.8", port: 443, scheme: "https", loginPath: nil) == "https://192.168.1.8/", "https 443 URL")
check(PlateGateVendors.loginURLString(ip: "192.168.1.8", port: 8080, scheme: "http", loginPath: "login") == "http://192.168.1.8:8080/login", "relative path URL")

print("PLATEGATE TEST RESULT passed=\(passed) failed=\(failed)")
if failed > 0 { exit(1) }
print("ALL PLATEGATE TESTS PASS")