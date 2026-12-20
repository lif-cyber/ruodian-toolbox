import SwiftUI

enum ScanDateFormat {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    static func text(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

// MARK: - 扫描记录列表

struct ScanHistoryView: View {
    @ObservedObject private var store = ScanStore.shared
    private let onRescan: ((ScanRecord) -> Void)?
    private let showClose: Bool
    private let demo: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var showClearConfirm = false
    private let demoRecords: [ScanRecord] = [.demo, .demoOld]

    init(onRescan: ((ScanRecord) -> Void)? = nil, showClose: Bool = false, demo: Bool = false) {
        self.onRescan = onRescan
        self.showClose = showClose
        self.demo = demo
    }

    private var records: [ScanRecord] {
        demo ? demoRecords : store.records
    }

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    emptyView
                } else {
                    List {
                        ForEach(Array(records.enumerated()), id: \.element.id) { item in
                            let idx = item.offset
                            let rec = item.element
                            let prev = idx + 1 < records.count ? records[idx + 1] : nil
                            NavigationLink {
                                ScanRecordDetailView(
                                    record: rec,
                                    previousRecord: prev,
                                    otherRecords: records.filter { $0.id != rec.id },
                                    onRescan: onRescan == nil ? nil : {
                                        onRescan?(rec)
                                        dismiss()
                                    },
                                    onDelete: demo ? nil : {
                                        store.delete(rec.id)
                                        dismiss()
                                    }
                                )
                            } label: {
                                row(rec)
                            }
                            .listRowBackground(AppTheme.card)
                        }
                        .onDelete { offsets in
                            guard !demo else { return }
                            let ids = offsets.map { records[$0].id }
                            ids.forEach { store.delete($0) }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(AppTheme.pageBG)
                }
            }
            .navigationTitle("扫描记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showClose {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
                if !records.isEmpty && !demo {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Text("清空")
                        }
                    }
                }
            }
            .confirmationDialog("清空全部扫描记录？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) { store.clear() }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
            Text("还没有扫描记录")
                .font(.headline)
            Text("在「局域网扫描」里完成一次扫描后，结果会自动保存在这里，方便下次直接查看设备或重新扫描。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.pageBG)
    }

    private func row(_ rec: ScanRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(ScanDateFormat.text(rec.date))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(rec.hosts.count) 台设备")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(rec.hosts.isEmpty ? Color.secondary : AppTheme.accent)
            }
            Text("范围：\(rec.startIP) ~ \(rec.endIP)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
            Text("端口：\(rec.portsText.isEmpty ? "未探测" : rec.portsText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if !rec.hosts.isEmpty {
                let preview = rec.hosts.prefix(4).map { $0.ip }.joined(separator: "、")
                Text(preview + (rec.hosts.count > 4 ? " 等" : ""))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 扫描记录详情

struct ScanRecordDetailView: View {
    let record: ScanRecord
    var previousRecord: ScanRecord? = nil
    var otherRecords: [ScanRecord] = []
    var onRescan: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    @State private var webRequest: DeviceWebRequest? = nil
    @State private var compareWith: ScanRecord? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    KVRow(k: "扫描时间", v: ScanDateFormat.text(record.date))
                    KVRow(k: "扫描范围", v: "\(record.startIP) ~ \(record.endIP)", mono: true)
                    KVRow(k: "探测端口", v: record.portsText.isEmpty ? "未探测" : record.portsText.replacingOccurrences(of: ",", with: ", "), mono: true)
                    KVRow(k: "在线主机", v: "\(record.hosts.count) 台")
                    if let onRescan {
                        ActionButton(title: "用此范围重新扫描", icon: "arrow.clockwise") {
                            onRescan()
                        }
                        .padding(.top, 4)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 8) {
                    Text("导出 / 分享")
                        .font(.subheadline.weight(.semibold))
                    ScanExportButtons(record: record)
                    Text("导出为纯文本：包含扫描时间、范围、探测端口、每台设备的 IP、设备类型、发现方式和开放端口，可发给同事或存档。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .card()

                compareCard

                if record.hosts.isEmpty {
                    ErrorNote(text: "这次扫描没有发现在线主机。")
                } else {
                    SectionTitle(text: "发现 \(record.hosts.count) 台在线主机（点按打开管理网页）")
                    VStack(spacing: 0) {
                        ForEach(record.hosts) { h in
                            Button {
                                webRequest = DeviceWebRequest(ip: h.ip, ports: h.ports)
                            } label: {
                                LanHostRowContent(
                                    ip: h.ip,
                                    ports: h.ports,
                                    ping: h.ping,
                                    udp: h.udp,
                                    isSelf: h.isSelf,
                                    hint: h.hint
                                )
                            }
                            .buttonStyle(.plain)
                            if h.id != record.hosts.last?.id { Divider() }
                        }
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("扫描记录详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onDelete {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
        .sheet(item: $webRequest) { req in
            DeviceWebView(host: req.ip, ports: req.ports)
        }
        .sheet(item: $compareWith) { target in
            NavigationStack {
                ScanCompareView(current: record, previous: target, showClose: true)
            }
        }
    }

    private var compareCard: some View {
        let others = otherRecords.filter { $0.id != previousRecord?.id }
        return VStack(alignment: .leading, spacing: 10) {
            Text("与其他记录对比")
                .font(.subheadline.weight(.semibold))
            if let prev = previousRecord {
                NavigationLink {
                    ScanCompareView(current: record, previous: prev)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.left.arrow.right.circle.fill")
                            .font(.title3)
                            .foregroundStyle(AppTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("与上一次扫描对比")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("\(ScanDateFormat.text(prev.date)) · \(prev.hosts.count) 台设备")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text("没有更早的扫描记录可供对比；再完成一次扫描后，这里会出现「与上一次扫描对比」，能看到新增 / 下线设备和端口变化。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !others.isEmpty {
                Divider()
                Menu {
                    ForEach(others) { r in
                        Button {
                            compareWith = r
                        } label: {
                            Text("\(ScanDateFormat.text(r.date)) · \(r.hosts.count) 台设备")
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "list.bullet.rectangle")
                            .foregroundStyle(AppTheme.accent)
                        Text("选择其他记录对比（\(others.count) 条）")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
            }
            Text("对比会列出：新增设备、下线设备、两次都在线但开放端口发生变化的设备。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}