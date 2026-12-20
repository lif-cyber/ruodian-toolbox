import SwiftUI

// MARK: - 扫描结果导出（分享 / 复制）

struct ScanExportButtons: View {
    let record: ScanRecord

    var body: some View {
        HStack(spacing: 10) {
            ShareLink(item: record.exportText) {
                Label("分享 / 导出结果", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            CopyButton(value: record.exportText, label: "复制结果")
        }
    }
}

// MARK: - 两次扫描记录对比

struct ScanCompareView: View {
    let current: ScanRecord
    let previous: ScanRecord
    var showClose: Bool = false

    @Environment(\.dismiss) private var dismiss

    private var diff: ScanDiffResult {
        ScanDiff.compute(current: current, previous: previous)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summaryCard
                let d = diff
                if d.added.isEmpty && d.removed.isEmpty && d.changed.isEmpty && d.unchangedCount == 0 {
                    ErrorNote(text: "两次扫描都没有发现在线主机，没有可对比的内容。")
                } else if d.added.isEmpty && d.removed.isEmpty && d.changed.isEmpty {
                    allSameCard(d)
                } else {
                    if !d.added.isEmpty { addedSection(d.added) }
                    if !d.removed.isEmpty { removedSection(d.removed) }
                    if !d.changed.isEmpty { changedSection(d.changed) }
                    if d.unchangedCount > 0 {
                        Text("其余 \(d.unchangedCount) 台设备两次都在线，且开放端口没有变化。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("扫描记录对比")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var summaryCard: some View {
        let d = diff
        return VStack(alignment: .leading, spacing: 10) {
            KVRow(k: "当前记录", v: "\(ScanDateFormat.text(current.date)) · \(current.hosts.count) 台")
            KVRow(k: "对比记录", v: "\(ScanDateFormat.text(previous.date)) · \(previous.hosts.count) 台")
            Divider()
            HStack(spacing: 8) {
                statBox("新增", d.added.count, color: .green)
                statBox("下线", d.removed.count, color: AppTheme.red)
                statBox("端口变化", d.changed.count, color: AppTheme.orange)
                statBox("无变化", d.unchangedCount, color: .secondary)
            }
            Text("以「当前记录」为基准对比「对比记录」：新增 = 只在当前记录里出现；下线 = 只在对比记录里有；端口变化 = 两次都在线但开放端口不同。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private func statBox(_ title: String, _ count: Int, color: Color) -> some View {
        VStack(spacing: 3) {
            Text("\(count)")
                .font(.title3.weight(.bold))
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func allSameCard(_ d: ScanDiffResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("两次扫描结果一致：\(d.unchangedCount) 台设备都在线，开放端口也没有变化。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func addedSection(_ list: [ScanHostRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "新增设备 \(list.count) 台（旧记录里没有）")
            VStack(spacing: 0) {
                ForEach(list) { h in
                    hostRow(h, icon: "plus.circle.fill", color: .green)
                    if h.id != list.last?.id { Divider() }
                }
            }
            .card()
        }
    }

    private func removedSection(_ list: [ScanHostRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "下线设备 \(list.count) 台（这次没扫到）")
            VStack(spacing: 0) {
                ForEach(list) { h in
                    hostRow(h, icon: "minus.circle.fill", color: AppTheme.red)
                    if h.id != list.last?.id { Divider() }
                }
            }
            .card()
        }
    }

    private func hostRow(_ h: ScanHostRecord, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(h.ip)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                    Spacer()
                    Text(h.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("开放端口：\(ScanCompareText.ports(h.ports))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(h.ports.isEmpty ? Color.secondary : Color.green)
            }
        }
        .padding(.vertical, 10)
    }

    private func changedSection(_ list: [PortChange]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "端口变化 \(list.count) 台")
            VStack(spacing: 0) {
                ForEach(list) { c in
                    changedRow(c)
                    if c.id != list.last?.id { Divider() }
                }
            }
            .card()
        }
    }

    private func changedRow(_ c: PortChange) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .foregroundStyle(AppTheme.orange)
                Text(c.ip)
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                Spacer()
                Text(LanHostClassifier.hint(ports: c.newPorts, isSelf: false))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !c.added.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("新增端口").font(.caption).foregroundStyle(.secondary)
                    Text(ScanCompareText.ports(c.added))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            if !c.removed.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("关闭端口").font(.caption).foregroundStyle(.secondary)
                    Text(ScanCompareText.ports(c.removed))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(AppTheme.red)
                }
            }
            Text("之前：\(ScanCompareText.ports(c.oldPorts))  →  现在：\(ScanCompareText.ports(c.newPorts))")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
    }
}

enum ScanCompareText {
    static func ports(_ ports: [UInt16]) -> String {
        ports.isEmpty ? "无" : ports.map { String($0) }.joined(separator: ", ")
    }
}