import Foundation

// MARK: - IPv4 / IPv6 / MAC 计算

enum IPMath {

    // MARK: IPv4 基础

    static func parseIPv4(_ text: String) -> UInt32? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: UInt32 = 0
        for p in parts {
            guard !p.isEmpty, p.count <= 3, let n = UInt32(p), n <= 255 else { return nil }
            out = (out << 8) | n
        }
        return out
    }

    static func ipString(_ v: UInt32) -> String {
        "\((v >> 24) & 0xFF).\((v >> 16) & 0xFF).\((v >> 8) & 0xFF).\(v & 0xFF)"
    }

    static func mask(prefix: Int) -> UInt32 {
        let p = max(0, min(32, prefix))
        if p == 0 { return 0 }
        return UInt32.max << UInt32(32 - p)
    }

    /// 返回掩码对应的前缀长度；如果掩码不连续（如 255.0.255.0）返回 nil
    static func prefix(mask: UInt32) -> Int? {
        var p = 0
        var seenZero = false
        for i in stride(from: 31, through: 0, by: -1) {
            let bit = (mask >> UInt32(i)) & 1
            if bit == 1 {
                if seenZero { return nil }
                p += 1
            } else {
                seenZero = true
            }
        }
        return p
    }

    static func parseCIDR(_ text: String) -> (net: UInt32, prefix: Int)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = t.split(separator: "/")
        guard parts.count == 2,
              let ip = parseIPv4(String(parts[0])),
              let p = Int(parts[1]),
              (0...32).contains(p) else { return nil }
        return (ip & mask(prefix: p), p)
    }

    static func broadcast(network: UInt32, prefix: Int) -> UInt32 {
        network | ~mask(prefix: prefix)
    }

    static func hostCount(prefix: Int) -> UInt64 {
        if prefix >= 32 { return 1 }
        if prefix == 31 { return 2 }
        return (UInt64(1) << UInt64(32 - prefix)) - 2
    }

    static func usableRange(network: UInt32, prefix: Int) -> (UInt32, UInt32)? {
        if prefix >= 32 { return (network, network) }
        if prefix == 31 { return (network, network + 1) }
        return (network + 1, broadcast(network: network, prefix: prefix) - 1)
    }

    static func ipClass(_ ip: UInt32) -> String {
        let first = ip >> 24
        switch first {
        case 0..<128: return "A 类"
        case 128..<192: return "B 类"
        case 192..<224: return "C 类"
        case 224..<240: return "D 类（组播）"
        default: return "E 类（保留）"
        }
    }

    static func inNetwork(_ ip: UInt32, _ base: String, _ prefix: Int) -> Bool {
        guard let b = parseIPv4(base) else { return false }
        let m = mask(prefix: prefix)
        return (ip & m) == (b & m)
    }

    static func ipScope(_ ip: UInt32) -> String {
        if ip == 0xFFFFFFFF { return "受限广播地址" }
        if inNetwork(ip, "10.0.0.0", 8) || inNetwork(ip, "172.16.0.0", 12) || inNetwork(ip, "192.168.0.0", 16) {
            return "私有地址（局域网）"
        }
        if inNetwork(ip, "100.64.0.0", 10) { return "运营商级 NAT（CGNAT）" }
        if inNetwork(ip, "127.0.0.0", 8) { return "回环地址" }
        if inNetwork(ip, "169.254.0.0", 16) { return "链路本地地址（APIPA）" }
        if inNetwork(ip, "0.0.0.0", 8) { return "本网络保留" }
        if inNetwork(ip, "224.0.0.0", 4) { return "组播地址" }
        if inNetwork(ip, "240.0.0.0", 4) { return "保留地址" }
        return "公网地址"
    }

    // MARK: VLSM

    struct VLSMBlock: Identifiable {
        let id = UUID()
        let seq: Int
        let label: String
        let need: Int
        let network: UInt32
        let prefix: Int

        var mask: String { IPMath.ipString(IPMath.mask(prefix: prefix)) }
        var broadcast: UInt32 { IPMath.broadcast(network: network, prefix: prefix) }
        var rangeText: String {
            guard let r = IPMath.usableRange(network: network, prefix: prefix) else { return "-" }
            return "\(IPMath.ipString(r.0)) ~ \(IPMath.ipString(r.1))"
        }
        var usable: UInt64 { IPMath.hostCount(prefix: prefix) }
    }

    /// 按需求主机数从大到小分配子网；放不下返回 nil
    static func vlsm(baseNetwork: UInt32, basePrefix: Int, needs: [Int]) -> [VLSMBlock]? {
        guard !needs.isEmpty, basePrefix >= 0, basePrefix <= 30 else { return nil }
        let baseMask = mask(prefix: basePrefix)
        let start = UInt64(baseNetwork & baseMask)
        let total = UInt64(1) << UInt64(32 - basePrefix)
        let end = start + total
        var cursor = start
        var result: [VLSMBlock] = []
        let indexed = needs.enumerated().sorted { a, b in a.element > b.element }
        for (originalIndex, need) in indexed {
            guard need >= 1 else { return nil }
            let required = UInt64(need + 2)
            var size: UInt64 = 1
            var bits = 0
            while size < required { size <<= 1; bits += 1 }
            if cursor % size != 0 {
                cursor = ((cursor + size - 1) / size) * size
            }
            if cursor + size > end { return nil }
            let prefix = 32 - bits
            result.append(VLSMBlock(seq: result.count + 1, label: "需求 \(originalIndex + 1)", need: need, network: UInt32(cursor), prefix: prefix))
            cursor += size
        }
        return result
    }

    // MARK: IP 范围 <-> CIDR

    static func rangeToCIDR(start: UInt32, end: UInt32) -> [String]? {
        guard start <= end else { return nil }
        var s = UInt64(start)
        let e = UInt64(end)
        var out: [String] = []
        while s <= e {
            var maxSize: UInt64
            if s == 0 {
                maxSize = UInt64(1) << 32
            } else {
                var tz = 0
                var temp = s
                while temp % 2 == 0 { temp >>= 1; tz += 1 }
                maxSize = UInt64(1) << UInt64(min(tz, 32))
            }
            var size = maxSize
            while s + size - 1 > e { size >>= 1 }
            var bits = 0
            var x = size
            while x > 1 { x >>= 1; bits += 1 }
            let prefix = 32 - bits
            out.append("\(ipString(UInt32(s)))/\(prefix)")
            s += size
        }
        return out
    }

    /// 合并/去重 CIDR 列表（传入的必须已经带上正确网络地址）
    static func summarizeCIDRs(_ input: [(ip: UInt32, prefix: Int)]) -> [(ip: UInt32, prefix: Int)] {
        guard !input.isEmpty else { return [] }
        var sorted: [(ip: UInt32, prefix: Int)] = []
        sorted.reserveCapacity(input.count)
        for item in input {
            let net = item.ip & mask(prefix: item.prefix)
            sorted.append((ip: net, prefix: item.prefix))
        }
        sorted.sort { (a, b) -> Bool in
            if a.ip == b.ip { return a.prefix < b.prefix }
            return a.ip < b.ip
        }
        var stack: [(ip: UInt32, prefix: Int)] = []
        for var cur in sorted {
            var covered = false
            if let last = stack.last {
                let lastSize = UInt64(1) << UInt64(32 - last.prefix)
                let lastEnd = UInt64(last.ip) + lastSize - 1
                let curSize = UInt64(1) << UInt64(32 - cur.prefix)
                if UInt64(cur.ip) >= UInt64(last.ip) && UInt64(cur.ip) + curSize - 1 <= lastEnd {
                    covered = true
                }
            }
            if covered { continue }
            while let last = stack.last, last.prefix == cur.prefix, cur.prefix > 0 {
                let size = UInt64(1) << UInt64(32 - cur.prefix)
                let a = UInt64(last.ip)
                let b = UInt64(cur.ip)
                if (a ^ b) == size && (a % (size * 2) == 0) {
                    stack.removeLast()
                    cur = (UInt32(min(a, b)), cur.prefix - 1)
                } else {
                    break
                }
            }
            stack.append(cur)
        }
        return stack
    }

    // MARK: IPv6

    static func expandIPv6(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        let halves = t.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        func parts(of s: String) -> [String] {
            s.isEmpty ? [] : s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        }
        let left = parts(of: halves[0])
        let right = halves.count == 2 ? parts(of: halves[1]) : []
        if halves.count == 1 {
            guard left.count == 8 else { return nil }
        } else {
            let missing = 8 - left.count - right.count
            guard missing >= 1 else { return nil }
        }
        let missing = 8 - left.count - right.count
        let all = left + Array(repeating: "0", count: max(0, missing)) + right
        guard all.count == 8 else { return nil }
        var out: [String] = []
        for g in all {
            guard g.count >= 1, g.count <= 4, g.allSatisfy({ $0.isHexDigit }), let v = UInt16(g, radix: 16) else { return nil }
            out.append(String(format: "%04x", v))
        }
        return out.joined(separator: ":")
    }

    static func compressIPv6(_ expanded: String) -> String {
        let groups = expanded.lowercased().split(separator: ":").map(String.init)
        guard groups.count == 8 else { return expanded }
        let stripped = groups.map { g -> String in
            let s = String(g.drop { $0 == "0" })
            return s.isEmpty ? "0" : s
        }
        var bestStart = -1
        var bestLen = 0
        var i = 0
        while i < 8 {
            if stripped[i] == "0" {
                var j = i
                while j < 8 && stripped[j] == "0" { j += 1 }
                if j - i > bestLen { bestLen = j - i; bestStart = i }
                i = j
            } else {
                i += 1
            }
        }
        if bestLen < 2 { return stripped.joined(separator: ":") }
        let left = stripped[..<bestStart].joined(separator: ":")
        let right = stripped[(bestStart + bestLen)...].joined(separator: ":")
        return left + "::" + right
    }

    struct IPv6Subnet {
        let network: String
        let last: String
        let prefix: Int
        let hostBits: Int
        let countText: String
    }

    static func ipv6Subnet(cidr: String) -> IPv6Subnet? {
        let comps = cidr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/")
        guard comps.count == 2, let prefix = Int(comps[1]), (0...128).contains(prefix),
              let exp = expandIPv6(String(comps[0])) else { return nil }
        let vals = exp.split(separator: ":").compactMap { UInt16($0, radix: 16) }
        guard vals.count == 8 else { return nil }
        var netVals = vals
        var lastVals = vals
        for i in 0..<8 {
            let bitStart = i * 16
            let keep = max(0, min(16, prefix - bitStart))
            if keep == 0 {
                netVals[i] = 0
                lastVals[i] = 0xFFFF
            } else if keep < 16 {
                let keepMask = UInt16.max << UInt16(16 - keep)
                netVals[i] = vals[i] & keepMask
                lastVals[i] = vals[i] | ~keepMask
            }
        }
        let netHex = netVals.map { String(format: "%04x", $0) }.joined(separator: ":")
        let lastHex = lastVals.map { String(format: "%04x", $0) }.joined(separator: ":")
        let hostBits = 128 - prefix
        return IPv6Subnet(network: compressIPv6(netHex), last: compressIPv6(lastHex), prefix: prefix, hostBits: hostBits, countText: "2^\(hostBits) 个地址")
    }

    // MARK: MAC

    static func parseMAC(_ text: String) -> [UInt8]? {
        let cleaned = text.uppercased().filter { $0.isHexDigit }
        guard cleaned.count == 12 else { return nil }
        var out: [UInt8] = []
        var idx = cleaned.startIndex
        for _ in 0..<6 {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let b = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        return out
    }

    static func macString(_ bytes: [UInt8], sep: String = ":", upper: Bool = true) -> String {
        let s = bytes.map { String(format: upper ? "%02X" : "%02x", $0) }.joined(separator: sep)
        return s
    }

    /// 修改版 EUI-64 + fe80:: 链路本地地址
    static func eui64LinkLocal(mac: [UInt8]) -> String? {
        guard mac.count == 6 else { return nil }
        let iid: [UInt8] = [mac[0] ^ 0x02, mac[1], mac[2], 0xFF, 0xFE, mac[3], mac[4], mac[5]]
        var full = [UInt16](repeating: 0, count: 8)
        full[0] = 0xFE80
        for i in 0..<4 {
            full[4 + i] = (UInt16(iid[i * 2]) << 8) | UInt16(iid[i * 2 + 1])
        }
        let hex = full.map { String(format: "%04x", $0) }.joined(separator: ":")
        return compressIPv6(hex)
    }
}