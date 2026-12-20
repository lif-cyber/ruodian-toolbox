import Foundation

// MARK: - 两次扫描记录对比

struct PortChange: Identifiable {
    let ip: String
    let oldPorts: [UInt16]
    let newPorts: [UInt16]
    let added: [UInt16]
    let removed: [UInt16]
    var id: String { ip }
}

struct ScanDiffResult {
    let added: [ScanHostRecord]
    let removed: [ScanHostRecord]
    let changed: [PortChange]
    let unchangedCount: Int
    let currentOnlyEmpty: Bool
}

enum ScanDiff {
    static func compute(current: ScanRecord, previous: ScanRecord) -> ScanDiffResult {
        let curMap = Dictionary(uniqueKeysWithValues: current.hosts.map { ($0.ip, $0) })
        let oldMap = Dictionary(uniqueKeysWithValues: previous.hosts.map { ($0.ip, $0) })

        let added = current.hosts.filter { oldMap[$0.ip] == nil }
        let removed = previous.hosts.filter { curMap[$0.ip] == nil }
        var changed: [PortChange] = []
        var unchanged = 0

        for h in current.hosts {
            guard let old = oldMap[h.ip] else { continue }
            let curSet = Set(h.ports)
            let oldSet = Set(old.ports)
            let plus = curSet.subtracting(oldSet).sorted()
            let minus = oldSet.subtracting(curSet).sorted()
            if plus.isEmpty && minus.isEmpty {
                unchanged += 1
            } else {
                changed.append(PortChange(ip: h.ip, oldPorts: old.ports, newPorts: h.ports, added: plus, removed: minus))
            }
        }
        return ScanDiffResult(
            added: added,
            removed: removed,
            changed: changed,
            unchangedCount: unchanged,
            currentOnlyEmpty: current.hosts.isEmpty
        )
    }

    static func summaryText(_ d: ScanDiffResult) -> String {
        var parts: [String] = []
        parts.append("新增 \(d.added.count) 台")
        parts.append("下线 \(d.removed.count) 台")
        parts.append("端口变化 \(d.changed.count) 台")
        parts.append("无变化 \(d.unchangedCount) 台")
        return parts.joined(separator: " · ")
    }
}