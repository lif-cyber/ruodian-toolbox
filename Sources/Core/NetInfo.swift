import Foundation
import Darwin

struct LocalInterface: Identifiable {
    let id = UUID()
    let name: String
    let ip: String
    let mask: String
    let prefix: Int?

    var friendlyName: String {
        switch name {
        case "en0": return "Wi-Fi"
        case "en1": return "Wi-Fi 2"
        case "pdp_ip0", "pdp_ip1": return "蜂窝网络"
        default: return name
        }
    }
}

enum NetInfo {
    /// 读取本机所有已启用的 IPv4 网卡地址（不含回环）
    static func localInterfaces() -> [LocalInterface] {
        var result: [LocalInterface] = []
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return [] }
        defer { freeifaddrs(addrs) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = pointer {
            defer { pointer = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard let addrPtr = cur.pointee.ifa_addr else { continue }
            guard addrPtr.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let r1 = getnameinfo(addrPtr, socklen_t(addrPtr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard r1 == 0 else { continue }
            let ip = String(cString: host)
            var mask = ""
            var prefix: Int? = nil
            if let maskPtr = cur.pointee.ifa_netmask {
                var mhost = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let r2 = getnameinfo(maskPtr, socklen_t(maskPtr.pointee.sa_len), &mhost, socklen_t(mhost.count), nil, 0, NI_NUMERICHOST)
                if r2 == 0 {
                    mask = String(cString: mhost)
                    if let m = IPMath.parseIPv4(mask) {
                        prefix = IPMath.prefix(mask: m)
                    }
                }
            }
            result.append(LocalInterface(name: name, ip: ip, mask: mask, prefix: prefix))
        }
        return result
    }

    /// 优先返回 Wi-Fi（en0）网卡的 IPv4 信息
    static func wifiLocal() -> LocalInterface? {
        let list = localInterfaces()
        if let en0 = list.first(where: { $0.name == "en0" }) { return en0 }
        return list.first
    }
}