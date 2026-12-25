import Foundation

// MARK: - 摄像头密码记忆 + 品牌密码库（纯 Foundation，本机持久化）

extension Notification.Name {
    static let cameraCredentialsDidChange = Notification.Name("ruodian.cameraCredentialsDidChange")
}

/// 成功出过画面 / 验证通过的摄像头账号密码（按 MAC 优先、IP 兜底记忆）
struct SavedCameraCredential: Codable, Identifiable, Equatable {
    var key: String
    var mac: String?
    var ip: String
    var username: String
    var password: String
    var vendor: String?
    var model: String?
    var source: String
    var brandKey: String
    var rtspURL: String?
    var rtspPort: UInt16?
    var rtspPath: String?
    var verifiedBy: String
    var successCount: Int
    var lastSuccessAt: Date
    var updatedAt: Date

    var id: String { key }

    var credentialText: String {
        "\(username) / \(password.isEmpty ? "空密码" : password)"
    }

    var verifiedByLabel: String {
        switch verifiedBy {
        case "live": return "实时画面验证"
        case "rtsp-test": return "RTSP 测试验证"
        case "snapshot": return "HTTP 快照验证"
        default: return verifiedBy
        }
    }
}

/// 品牌密码库条目：记录成功/尝试次数，用于计算成功率并优先尝试高成功率密码
struct BrandCredential: Codable, Identifiable, Equatable {
    var brandKey: String
    var username: String
    var password: String
    var attemptCount: Int
    var successCount: Int
    var isBuiltin: Bool
    var lastAttemptAt: Date?
    var lastSuccessAt: Date?

    var id: String { "\(brandKey)\n\(username)\n\(password)" }

    var display: String {
        "\(username) / \(password.isEmpty ? "空密码" : password)"
    }

    /// 成功率 0...1；没有尝试过时为 0
    var successRate: Double {
        guard attemptCount > 0 else { return 0 }
        return Double(successCount) / Double(attemptCount)
    }

    var isVerified: Bool { successCount > 0 }
}

struct BrandCredentialSection: Identifiable {
    let id: String
    let title: String
    let entries: [BrandCredential]
}

private struct CameraCredentialPayload: Codable {
    var cameras: [SavedCameraCredential]
    var credentials: [BrandCredential]
}

final class CameraCredentialVault {
    static let shared = CameraCredentialVault()

    /// 自动尝试时使用的候选密码（带历史统计）
    struct CredentialCandidate: Equatable {
        let username: String
        let password: String
        let attemptCount: Int
        let successCount: Int
        let isBuiltin: Bool
        let lastSuccessAt: Date?

        var display: String {
            "\(username) / \(password.isEmpty ? "空密码" : password)"
        }

        var successRate: Double {
            guard attemptCount > 0 else { return 0 }
            return Double(successCount) / Double(attemptCount)
        }
    }

    private let lock = NSLock()
    private let storageKey = "ruodian.camera.credentials.v1"
    private let persist: Bool
    private var cameras: [String: SavedCameraCredential] = [:]
    private var credentials: [BrandCredential] = []

    init(persist: Bool? = nil) {
        if let p = persist {
            self.persist = p
        } else {
            let env = ProcessInfo.processInfo.environment
            self.persist = env["RUODIAN_CREDENTIAL_IN_MEMORY"] != "1"
        }
        if self.persist { load() }
    }

    // MARK: - 规范化

    static func normalizeMAC(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let hex = raw.uppercased().filter { $0.isHexDigit }
        guard hex.count == 12 else { return nil }
        if hex == "000000000000" || hex == "FFFFFFFFFFFF" { return nil }
        var parts: [String] = []
        var idx = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(idx, offsetBy: 2)
            parts.append(String(hex[idx..<next]))
            idx = next
        }
        return parts.joined(separator: ":")
    }

    static func normalizeHost(_ raw: String?) -> String {
        guard let raw = raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if let comps = URLComponents(string: trimmed), let h = comps.host, !h.isEmpty {
            return h.lowercased()
        }
        return trimmed.lowercased()
    }

    private static func parseURLParts(_ raw: String?) -> (host: String, port: UInt16?, path: String?) {
        guard let raw = raw, let comps = URLComponents(string: raw) else { return ("", nil, nil) }
        let host = (comps.host ?? "").lowercased()
        let port = comps.port.map { UInt16(clamping: $0) }
        var path = comps.percentEncodedPath
        if path.isEmpty { path = "/" }
        if let q = comps.percentEncodedQuery, !q.isEmpty { path += "?" + q }
        return (host, port, path)
    }

    // MARK: - 摄像头记忆

    func camera(ip: String, mac: String? = nil) -> SavedCameraCredential? {
        let normMAC = Self.normalizeMAC(mac)
        let normIP = Self.normalizeHost(ip)
        lock.lock()
        defer { lock.unlock() }
        if let m = normMAC {
            if let hit = cameras["mac:\(m)"] { return hit }
            if let hit = cameras.values.first(where: { $0.mac == m }) { return hit }
        }
        if !normIP.isEmpty {
            if let hit = cameras["ip:\(normIP)"] ?? cameras.values.first(where: { Self.normalizeHost($0.ip) == normIP }) {
                if normMAC == nil || hit.mac == nil || hit.mac == normMAC {
                    return hit
                }
            }
        }
        return nil
    }

    func allCameras() -> [SavedCameraCredential] {
        lock.lock()
        defer { lock.unlock() }
        return cameras.values.sorted { $0.lastSuccessAt > $1.lastSuccessAt }
    }

    /// 成功出画面 / 测试成功 / 快照成功后记忆这台摄像头；保留之前成功过的 RTSP 地址路径
    func recordCameraSuccess(host: String,
                             mac: String? = nil,
                             rtspURL: String? = nil,
                             username: String,
                             password: String,
                             vendor: String?,
                             model: String?,
                             source: String,
                             brandKey: String? = nil,
                             verifiedBy: String) {
        let normMAC = Self.normalizeMAC(mac)
        let urlParts = Self.parseURLParts(rtspURL)
        var normIP = Self.normalizeHost(host)
        if normIP.isEmpty { normIP = urlParts.host }
        let now = Date()
        let resolvedBrand = brandKey ?? RtspTemplates.brandKey(vendor: vendor, source: source, model: model)
        let key: String
        if let m = normMAC { key = "mac:\(m)" } else { key = "ip:\(normIP)" }

        lock.lock()
        var existing: SavedCameraCredential?
        if let m = normMAC {
            existing = cameras["mac:\(m)"] ?? cameras.values.first(where: { $0.mac == m })
        }
        if existing == nil, !normIP.isEmpty {
            if let hit = cameras["ip:\(normIP)"] ?? cameras.values.first(where: { Self.normalizeHost($0.ip) == normIP }) {
                if normMAC == nil || hit.mac == nil || hit.mac == normMAC {
                    existing = hit
                }
            }
        }
        if let old = existing, old.key != key {
            cameras.removeValue(forKey: old.key)
        }
        var rec = existing ?? SavedCameraCredential(
            key: key, mac: normMAC, ip: normIP, username: username, password: password,
            vendor: vendor, model: model, source: source, brandKey: resolvedBrand,
            rtspURL: nil, rtspPort: nil, rtspPath: nil, verifiedBy: verifiedBy,
            successCount: 0, lastSuccessAt: now, updatedAt: now
        )
        rec.key = key
        if let m = normMAC { rec.mac = m }
        if !normIP.isEmpty { rec.ip = normIP }
        rec.username = username
        rec.password = password
        if let v = vendor, !v.isEmpty { rec.vendor = v }
        if let m = model, !m.isEmpty { rec.model = m }
        if !source.isEmpty { rec.source = source }
        rec.brandKey = resolvedBrand
        if let u = rtspURL, !u.isEmpty {
            rec.rtspURL = u
            if let p = urlParts.port { rec.rtspPort = p }
            if let path = urlParts.path, !path.isEmpty { rec.rtspPath = path }
        }
        rec.verifiedBy = verifiedBy
        rec.successCount += 1
        rec.lastSuccessAt = now
        rec.updatedAt = now
        cameras[key] = rec
        saveLocked()
        lock.unlock()
        notifyChange()
    }

    func deleteCamera(key: String) {
        lock.lock()
        cameras.removeValue(forKey: key)
        saveLocked()
        lock.unlock()
        notifyChange()
    }

    // MARK: - 品牌密码库

    /// 记录一次自动/手动密码尝试；只统计内置默认密码或已在密码库中的密码，避免把输错的临时密码存进来。
    /// 返回是否真的记录了一次尝试（调用方成功后用它决定 recordCredentialSuccess 是否再补计尝试次数）。
    @discardableResult
    func recordAttempt(brandKey: String, username: String, password: String) -> Bool {
        if username.isEmpty && password.isEmpty { return false }
        let brand = brandKey.isEmpty ? "generic" : brandKey
        let builtinSet = Set(RtspTemplates.defaultCredentials(forBrand: brand).map { "\($0.username)\n\($0.password)" })
        let pair = "\(username)\n\(password)"
        let now = Date()
        var didRecord = false
        lock.lock()
        if let idx = credentials.firstIndex(where: { $0.brandKey == brand && $0.username == username && $0.password == password }) {
            credentials[idx].attemptCount += 1
            credentials[idx].lastAttemptAt = now
            didRecord = true
        } else if builtinSet.contains(pair) {
            credentials.append(BrandCredential(
                brandKey: brand, username: username, password: password,
                attemptCount: 1, successCount: 0, isBuiltin: true,
                lastAttemptAt: now, lastSuccessAt: nil
            ))
            didRecord = true
        }
        if didRecord { saveLocked() }
        lock.unlock()
        if didRecord { notifyChange() }
        return didRecord
    }

    /// 记录一次验证成功的密码。countAttempt=true 表示调用前没有单独记过这次尝试（手动输入、RTSP 测试、快照）。
    func recordCredentialSuccess(brandKey: String, username: String, password: String, countAttempt: Bool = true) {
        if username.isEmpty && password.isEmpty { return }
        let brand = brandKey.isEmpty ? "generic" : brandKey
        let builtinSet = Set(RtspTemplates.defaultCredentials(forBrand: brand).map { "\($0.username)\n\($0.password)" })
        let isBuiltin = builtinSet.contains("\(username)\n\(password)")
        let now = Date()
        lock.lock()
        if let idx = credentials.firstIndex(where: { $0.brandKey == brand && $0.username == username && $0.password == password }) {
            if countAttempt { credentials[idx].attemptCount += 1 }
            credentials[idx].successCount += 1
            if credentials[idx].attemptCount < credentials[idx].successCount {
                credentials[idx].attemptCount = credentials[idx].successCount
            }
            credentials[idx].isBuiltin = credentials[idx].isBuiltin || isBuiltin
            if countAttempt { credentials[idx].lastAttemptAt = now }
            credentials[idx].lastSuccessAt = now
        } else {
            credentials.append(BrandCredential(
                brandKey: brand, username: username, password: password,
                attemptCount: 1, successCount: 1, isBuiltin: isBuiltin,
                lastAttemptAt: countAttempt ? now : nil, lastSuccessAt: now
            ))
        }
        saveLocked()
        lock.unlock()
        notifyChange()
    }

    /// 按品牌返回优先尝试的候选密码：已验证的密码排在前面，按成功率 → 成功次数 → 最近成功时间排序，最多 limit 个。
    func candidates(brandKey: String, limit: Int = RtspTemplates.maxDefaultCredentialAttempts) -> [CredentialCandidate] {
        let brand = brandKey.isEmpty ? "generic" : brandKey
        let builtins = RtspTemplates.defaultCredentials(forBrand: brand)
        lock.lock()
        let stored = credentials.filter { $0.brandKey == brand }
        lock.unlock()

        struct Item {
            let candidate: CredentialCandidate
            let order: Int
            let lastSuccessAt: Date
        }
        var items: [Item] = []
        var seen = Set<String>()
        var order = 0
        for b in builtins {
            let pair = "\(b.username)\n\(b.password)"
            seen.insert(pair)
            let entry = stored.first(where: { $0.username == b.username && $0.password == b.password })
            items.append(Item(
                candidate: CredentialCandidate(
                    username: b.username, password: b.password,
                    attemptCount: entry?.attemptCount ?? 0,
                    successCount: entry?.successCount ?? 0,
                    isBuiltin: true,
                    lastSuccessAt: entry?.lastSuccessAt
                ),
                order: order, lastSuccessAt: entry?.lastSuccessAt ?? .distantPast
            ))
            order += 1
        }
        // 密码库里成功过的非内置密码（例如用户自己的摄像头密码）也加入同品牌候选
        let customVerified = stored
            .filter { $0.successCount > 0 && !seen.contains("\($0.username)\n\($0.password)") }
            .sorted { a, b in
                if abs(a.successRate - b.successRate) > 1e-9 { return a.successRate > b.successRate }
                if a.successCount != b.successCount { return a.successCount > b.successCount }
                return (a.lastSuccessAt ?? .distantPast) > (b.lastSuccessAt ?? .distantPast)
            }
        for c in customVerified {
            let pair = "\(c.username)\n\(c.password)"
            if seen.contains(pair) { continue }
            seen.insert(pair)
            items.append(Item(
                candidate: CredentialCandidate(
                    username: c.username, password: c.password,
                    attemptCount: c.attemptCount, successCount: c.successCount,
                    isBuiltin: false, lastSuccessAt: c.lastSuccessAt
                ),
                order: order, lastSuccessAt: c.lastSuccessAt ?? .distantPast
            ))
            order += 1
        }

        let sorted = items.sorted { a, b in
            let x = a.candidate, y = b.candidate
            if (x.successCount > 0) != (y.successCount > 0) { return x.successCount > 0 }
            if abs(x.successRate - y.successRate) > 1e-9 { return x.successRate > y.successRate }
            if x.successCount != y.successCount { return x.successCount > y.successCount }
            if a.lastSuccessAt != b.lastSuccessAt { return a.lastSuccessAt > b.lastSuccessAt }
            return a.order < b.order
        }
        return Array(sorted.prefix(max(0, limit)).map { $0.candidate })
    }

    /// 密码库页面用：只展示验证成功过的密码，按品牌分组，组内按成功率/成功次数排序。
    func credentialSections() -> [BrandCredentialSection] {
        lock.lock()
        let verified = credentials.filter { $0.successCount > 0 }
        lock.unlock()
        var grouped: [String: [BrandCredential]] = [:]
        for c in verified { grouped[c.brandKey, default: []].append(c) }
        var keys: [String] = []
        for g in RtspTemplates.groups where grouped[g.id] != nil { keys.append(g.id) }
        if grouped["generic"] != nil { keys.append("generic") }
        for k in grouped.keys.sorted() where !keys.contains(k) { keys.append(k) }
        return keys.map { key in
            let rows = (grouped[key] ?? []).sorted { a, b in
                if abs(a.successRate - b.successRate) > 1e-9 { return a.successRate > b.successRate }
                if a.successCount != b.successCount { return a.successCount > b.successCount }
                return (a.lastSuccessAt ?? .distantPast) > (b.lastSuccessAt ?? .distantPast)
            }
            return BrandCredentialSection(id: key, title: RtspTemplates.brandLabel(key), entries: rows)
        }
    }

    func deleteCredential(id: String) {
        lock.lock()
        credentials.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
        notifyChange()
    }

    func clearAll() {
        lock.lock()
        cameras.removeAll()
        credentials.removeAll()
        saveLocked()
        lock.unlock()
        notifyChange()
    }

    /// 测试用：清空内存与持久化数据
    func resetAll() {
        lock.lock()
        cameras.removeAll()
        credentials.removeAll()
        if persist { UserDefaults.standard.removeObject(forKey: storageKey) }
        lock.unlock()
        notifyChange()
    }

    // MARK: - 持久化

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let payload = try? JSONDecoder().decode(CameraCredentialPayload.self, from: data) else { return }
        cameras = Dictionary(uniqueKeysWithValues: payload.cameras.map { ($0.key, $0) })
        credentials = payload.credentials
    }

    private func saveLocked() {
        guard persist else { return }
        let payload = CameraCredentialPayload(cameras: Array(cameras.values), credentials: credentials)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func notifyChange() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .cameraCredentialsDidChange, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .cameraCredentialsDidChange, object: nil)
            }
        }
    }
}