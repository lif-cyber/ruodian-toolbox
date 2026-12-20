import Foundation
import Combine

final class ScanStore: ObservableObject {
    static let shared = ScanStore()

    @Published private(set) var records: [ScanRecord] = []

    private let storageKey = "ruodian.scan.history.v1"
    private let limit = 20

    private init() {
        load()
    }

    @discardableResult
    func add(startIP: String, endIP: String, portsText: String, hosts: [ScanHostRecord]) -> ScanRecord {
        let rec = ScanRecord(
            id: UUID(),
            date: Date(),
            startIP: startIP,
            endIP: endIP,
            portsText: portsText,
            hosts: hosts
        )
        records.insert(rec, at: 0)
        if records.count > limit {
            records = Array(records.prefix(limit))
        }
        save()
        return rec
    }

    func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        save()
    }

    func clear() {
        records.removeAll()
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let arr = try? JSONDecoder().decode([ScanRecord].self, from: data) else {
            records = []
            return
        }
        records = arr
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
