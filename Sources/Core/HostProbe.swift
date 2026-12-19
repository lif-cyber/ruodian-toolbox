import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 局域网主机发现：ICMP Echo（Ping）与 UDP 端口不可达探测。
/// 只使用普通非特权套接字（SOCK_DGRAM + IPPROTO_ICMP / 普通 UDP），
/// 不需要 root，也不依赖 Network.framework 的 TCP 连接。
enum HostProbe {

    /// Linux 的 SOCK_DGRAM 是枚举类型，Darwin 是 Int32，这里统一成 Int32
    private static let dgramType: Int32 = {
        #if canImport(Darwin)
        return SOCK_DGRAM
        #else
        return Int32(SOCK_DGRAM.rawValue)
        #endif
    }()

    // MARK: - ICMP 校验和与报文

    static func icmpChecksum(_ data: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < data.count {
            sum += (UInt32(data[i]) << 8) | UInt32(data[i + 1])
            i += 2
        }
        if i < data.count { sum += UInt32(data[i]) << 8 }
        while (sum >> 16) != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum & 0xFFFF)
    }

    /// 构造 ICMP Echo Request；在 DGRAM 套接字上 identifier 会被系统改写，这里填 0。
    static func echoRequest(seq: UInt16, payload: [UInt8]) -> [UInt8] {
        var pkt: [UInt8] = [8, 0, 0, 0, 0, 0, UInt8(seq >> 8), UInt8(seq & 0xFF)]
        pkt.append(contentsOf: payload)
        let c = icmpChecksum(pkt)
        pkt[2] = UInt8(c >> 8)
        pkt[3] = UInt8(c & 0xFF)
        return pkt
    }

    private static let magic: [UInt8] = Array("RDTB-PING".utf8)

    // MARK: - sockaddr 辅助

    private static func makeAddr(_ ip: UInt32, port: UInt16) -> sockaddr_in {
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: ip.bigEndian)
        return addr
    }

    private static func withSockAddr<T>(_ addr: inout sockaddr_in, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        let len = socklen_t(MemoryLayout<sockaddr_in>.size)
        return withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, len) }
        }
    }

    // MARK: - ICMP Ping 扫描

    /// 对一组 IPv4（主机字节序 UInt32）发 ICMP Echo，返回有回应的地址集合
    static func icmpSweep(_ ips: [UInt32], timeout: TimeInterval = 1.3) -> Set<UInt32> {
        var alive = Set<UInt32>()
        guard !ips.isEmpty else { return alive }
        let batchSize = 240
        var start = 0
        while start < ips.count {
            let end = min(start + batchSize, ips.count)
            let chunk = Array(ips[start..<end])
            alive.formUnion(icmpBatch(chunk, timeout: timeout))
            start = end
        }
        return alive
    }

    private static func icmpBatch(_ ips: [UInt32], timeout: TimeInterval) -> Set<UInt32> {
        var alive = Set<UInt32>()
        guard !ips.isEmpty else { return alive }
        let fd = socket(AF_INET, dgramType, Int32(IPPROTO_ICMP))
        guard fd >= 0 else { return alive }
        defer { close(fd) }
        let fl = fcntl(fd, F_GETFL, 0)
        if fl >= 0 { _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK) }

        var seqToIP: [UInt16: UInt32] = [:]
        var seq: UInt16 = 0
        for ip in ips {
            seq &+= 1
            if seq == 0 { seq = 1 }
            var payload = magic
            payload.append(UInt8(seq >> 8))
            payload.append(UInt8(seq & 0xFF))
            let pkt = echoRequest(seq: seq, payload: payload)
            var addr = makeAddr(ip, port: 0)
            let sent = withSockAddr(&addr) { sa, len in
                sendto(fd, pkt, pkt.count, 0, sa, len)
            }
            if sent > 0 { seqToIP[seq] = ip }
        }
        guard !seqToIP.isEmpty else { return alive }

        let deadline = Date().addingTimeInterval(timeout)
        var buf = [UInt8](repeating: 0, count: 1024)
        while Date() < deadline && alive.count < seqToIP.count {
            var src = sockaddr_in()
            var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                withUnsafeMutablePointer(to: &src) { sp in
                    sp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &srcLen)
                    }
                }
            }
            if n > 0 {
                // Linux 的 DGRAM ICMP 套接字 recvfrom 直接返回 ICMP 头；
                // macOS / iOS 会在前面带一个 IPv4 头（首字节高 4 位为 4），需要跳过。
                var off = 0
                if n >= 28 && (buf[0] >> 4) == 4 {
                    off = Int(buf[0] & 0x0F) * 4
                }
                let icmpLen = n - off
                if icmpLen >= 8 + magic.count + 2 && buf[off] == 0 && buf[off + 1] == 0 {
                    let rseq = (UInt16(buf[off + 6]) << 8) | UInt16(buf[off + 7])
                    var payloadOK = true
                    for i in 0..<magic.count where buf[off + 8 + i] != magic[i] {
                        payloadOK = false
                        break
                    }
                    if payloadOK, let ip = seqToIP[rseq] { alive.insert(ip) }
                }
                continue
            }
            let e = errno
            if e != EAGAIN && e != EWOULDBLOCK && e != EINTR { break }
            var pfd = pollfd(fd: fd, events: Int16(truncatingIfNeeded: Int(POLLIN)), revents: 0)
            _ = poll(&pfd, 1, 15)
        }
        return alive
    }

    // MARK: - UDP 端口不可达探测

    /// 向每个主机的一个大概率关闭的 UDP 端口发一个字节：
    /// 主机在线时会回 ICMP Port Unreachable，连接在该 UDP 套接字上表现为 POLLERR / ECONNREFUSED。
    static func udpSweep(_ ips: [UInt32], timeout: TimeInterval = 1.0, port: UInt16 = 33434) -> Set<UInt32> {
        var alive = Set<UInt32>()
        guard !ips.isEmpty else { return alive }
        let batchSize = 96
        var start = 0
        while start < ips.count {
            let end = min(start + batchSize, ips.count)
            let chunk = Array(ips[start..<end])
            alive.formUnion(udpBatch(chunk, timeout: timeout, port: port))
            start = end
        }
        return alive
    }

    private static func udpBatch(_ ips: [UInt32], timeout: TimeInterval, port: UInt16) -> Set<UInt32> {
        var alive = Set<UInt32>()
        var fds: [Int32] = []
        var owners: [UInt32] = []
        for ip in ips {
            let fd = socket(AF_INET, dgramType, 0)
            if fd < 0 { continue }
            let fl = fcntl(fd, F_GETFL, 0)
            if fl >= 0 { _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK) }
            var addr = makeAddr(ip, port: port)
            let rc = withSockAddr(&addr) { sa, len in
                connect(fd, sa, len)
            }
            guard rc == 0 else { close(fd); continue }
            var byte: UInt8 = 0x52
            let n = send(fd, &byte, 1, 0)
            if n < 0 {
                let e = errno
                if e == ECONNREFUSED {
                    alive.insert(ip)
                    close(fd)
                    continue
                }
            }
            fds.append(fd)
            owners.append(ip)
        }
        defer { for fd in fds { close(fd) } }
        guard !fds.isEmpty else { return alive }

        var done = [Bool](repeating: false, count: fds.count)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var pfds: [pollfd] = []
            var idxMap: [Int] = []
            for (i, fd) in fds.enumerated() where !done[i] {
                let ev = Int16(truncatingIfNeeded: Int(POLLIN) | Int(POLLERR))
                pfds.append(pollfd(fd: fd, events: ev, revents: 0))
                idxMap.append(i)
            }
            if pfds.isEmpty { break }
            let remainMs = Int(deadline.timeIntervalSinceNow * 1000)
            if remainMs <= 0 { break }
            let waitMs = Int32(max(1, min(200, remainMs)))
            let r = poll(&pfds, nfds_t(pfds.count), waitMs)
            if r < 0 {
                if errno == EINTR { continue }
                break
            }
            if r == 0 { continue }
            for (k, p) in pfds.enumerated() where p.revents != 0 {
                let i = idxMap[k]
                if done[i] { continue }
                let rev = Int32(p.revents)
                if (rev & POLLERR) != 0 || (rev & POLLHUP) != 0 {
                    alive.insert(owners[i])
                    done[i] = true
                } else if (rev & POLLIN) != 0 {
                    var b: UInt8 = 0
                    let n = recv(fds[i], &b, 1, 0)
                    if n >= 0 || errno == ECONNREFUSED { alive.insert(owners[i]) }
                    done[i] = true
                }
            }
        }
        return alive
    }
}