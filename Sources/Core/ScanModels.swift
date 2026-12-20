import Foundation

// MARK: - 扫描记录数据模型与本地存储

enum LanHostClassifier {
    /// 根据开放端口猜设备类型
    static func hint(ports: [UInt16], isSelf: Bool) -> String {
        if isSelf { return "本机（这台 iPhone）" }
        if ports.contains(37777) { return "疑似大华设备" }
        if ports.contains(34567) { return "疑似 DVR/NVR" }
        if ports.contains(8000) { return "疑似海康等设备" }
        if ports.contains(554) || ports.contains(8554) { return "疑似摄像头/RTSP" }
        if ports.contains(9100) { return "疑似打印机" }
        if ports.contains(62078) { return "疑似 iPhone/iPad" }
        if ports.contains(445) || ports.contains(139) { return "电脑 / NAS（SMB）" }
        if ports.contains(3389) { return "Windows 电脑" }
        if ports.contains(22) { return "SSH 设备" }
        if ports.contains(53) { return "路由器 / DNS" }
        if ports.contains(80) || ports.contains(443) || ports.contains(8080) { return "Web 管理设备" }
        return "在线主机"
    }
}

struct ScanHostRecord: Codable, Hashable, Identifiable {
    let ip: String
    let ports: [UInt16]
    let ping: Bool
    let udp: Bool
    let isSelf: Bool

    var id: String { ip }

    var hint: String {
        LanHostClassifier.hint(ports: ports, isSelf: isSelf)
    }

    var methodText: String {
        var parts: [String] = []
        if isSelf { parts.append("本机") }
        if ping { parts.append("Ping") }
        if udp { parts.append("UDP") }
        if !ports.isEmpty { parts.append("端口") }
        return parts.joined(separator: " · ")
    }
}

struct ScanRecord: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    let startIP: String
    let endIP: String
    let portsText: String
    let hosts: [ScanHostRecord]
}

// MARK: - 扫描结果导出文本

extension ScanRecord {
    var exportText: String {
        var lines: [String] = []
        lines.append("弱电工具箱 · 局域网扫描结果")
        lines.append("时间：\(ScanDateFormatText.text(date))")
        lines.append("范围：\(startIP) ~ \(endIP)")
        lines.append("探测端口：\(portsText.isEmpty ? "未探测" : portsText)")
        lines.append("在线主机：\(hosts.count) 台")
        if hosts.isEmpty {
            lines.append("（没有发现在线主机）")
        } else {
            for h in hosts {
                let ports = h.ports.isEmpty ? "-" : h.ports.map { String($0) }.joined(separator: ",")
                lines.append("- \(h.ip) | \(h.hint) | \(h.methodText) | 端口 \(ports)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

enum ScanDateFormatText {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func text(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

// MARK: - 演示数据（仅用于自动化截图和界面预览，不写入存储）

extension ScanRecord {
    static let demo: ScanRecord = {
        let hosts: [ScanHostRecord] = [
            ScanHostRecord(ip: "192.168.1.1", ports: [53, 80], ping: true, udp: false, isSelf: false),
            ScanHostRecord(ip: "192.168.1.108", ports: [80, 554], ping: true, udp: false, isSelf: false),
            ScanHostRecord(ip: "192.168.1.120", ports: [80, 443, 554, 8000, 37777], ping: true, udp: true, isSelf: false),
            ScanHostRecord(ip: "192.168.1.168", ports: [62078], ping: true, udp: false, isSelf: false),
            ScanHostRecord(ip: "192.168.1.200", ports: [445, 3389], ping: false, udp: true, isSelf: false),
            ScanHostRecord(ip: "192.168.1.245", ports: [80, 554, 8000], ping: true, udp: false, isSelf: false)
        ]
        return ScanRecord(
            id: UUID(),
            date: Date().addingTimeInterval(-1800),
            startIP: "192.168.1.1",
            endIP: "192.168.1.254",
            portsText: "80,443,554,8000,8080,37777,34567",
            hosts: hosts
        )
    }()

    static let demoOld: ScanRecord = {
        let hosts: [ScanHostRecord] = [
            ScanHostRecord(ip: "192.168.1.1", ports: [53, 80], ping: true, udp: false, isSelf: false),
            ScanHostRecord(ip: "192.168.1.108", ports: [80, 554, 8000], ping: true, udp: false, isSelf: false)
        ]
        return ScanRecord(
            id: UUID(),
            date: Date().addingTimeInterval(-86400 * 2),
            startIP: "192.168.1.1",
            endIP: "192.168.1.254",
            portsText: "80,554,8000",
            hosts: hosts
        )
    }()
}