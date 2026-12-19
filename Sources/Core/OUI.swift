import Foundation

/// 离线 OUI 厂商数据库（数据来自 Wireshark manuf / IEEE 注册表）
final class OUILookup {
    static let shared = OUILookup()

    private var map: [String: String] = [:]
    private var loaded = false
    private let lock = NSLock()

    private init() {}

    private func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if loaded { return }
        loaded = true
        guard let url = Bundle.main.url(forResource: "oui", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var m: [String: String] = [:]
        m.reserveCapacity(42000)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let key = String(line[..<tab])
            let vendor = String(line[line.index(after: tab)...])
            m[key] = vendor
        }
        map = m
    }

    func vendor(forMAC mac: [UInt8]) -> String? {
        guard mac.count >= 3 else { return nil }
        ensureLoaded()
        let key = String(format: "%02X%02X%02X", mac[0], mac[1], mac[2])
        return map[key]
    }

    func vendor(forPrefix prefix: String) -> String? {
        ensureLoaded()
        let key = prefix.uppercased().filter { $0.isHexDigit }
        guard key.count == 6 else { return nil }
        return map[key]
    }

    func isLoaded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return !map.isEmpty
    }

    private func ensureLoadedLocked() {
        if loaded { return }
        loaded = true
        guard let url = Bundle.main.url(forResource: "oui", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var m: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            m[String(line[..<tab])] = String(line[line.index(after: tab)...])
        }
        map = m
    }

    /// 按关键字搜索厂商，返回 (OUI 前缀, 厂商名)
    func search(_ keyword: String, limit: Int = 40) -> [(prefix: String, vendor: String)] {
        ensureLoaded()
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !kw.isEmpty else { return [] }
        var out: [(prefix: String, vendor: String)] = []
        for (k, v) in map where v.lowercased().contains(kw) {
            out.append((k, v))
            if out.count >= limit { break }
        }
        return out.sorted { $0.prefix < $1.prefix }
    }
}