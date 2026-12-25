import SwiftUI

// MARK: - 摄像头密码库（本机记忆 + 品牌成功率排序）

struct CredentialLibraryView: View {
    @State private var revision = 0
    @State private var confirmClear = false

    private var vault: CameraCredentialVault { CameraCredentialVault.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introCard
                camerasSection
                brandSection
                if !vault.allCameras().isEmpty || !vault.credentialSections().isEmpty {
                    clearCard
                }
                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("摄像头密码库")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .cameraCredentialsDidChange)) { _ in
            revision += 1
        }
        .alert("清空全部密码记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                vault.clearAll()
                revision += 1
            }
        } message: {
            Text("会删除已记住的所有摄像头账号密码和品牌密码库统计，且无法恢复。")
        }
    }

    private var introCard: some View {
        let _ = revision
        let camCount = vault.allCameras().count
        let credCount = vault.credentialSections().reduce(0) { $0 + $1.entries.count }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.green.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "key.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppTheme.green)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("已记住 \(camCount) 台摄像头 · \(credCount) 组已验证密码")
                        .font(.subheadline.weight(.semibold))
                    Text("全部只保存在这台手机本机，不上传服务器")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text("实时画面成功出帧、RTSP 测试成功或 HTTP 快照成功后会记住账号密码。下次摄像头识别扫到同一台（优先按 MAC、没有 MAC 按 IP），会直接带入账号密码并自动打开画面。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("自动试密码时按品牌优先尝试成功率高的已验证密码（成功率 → 成功次数 → 最近成功时间），再试公开的出厂默认账号；每个账号最多尝试 3 个。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    // MARK: 已记住的摄像头

    private var camerasSection: some View {
        let _ = revision
        let cameras = vault.allCameras()
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "已记住的摄像头（\(cameras.count)）")
            if cameras.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("还没有记住的摄像头")
                        .font(.subheadline.weight(.semibold))
                    Text("在「摄像头识别」里点「看实时画面」或「抓 HTTP 快照」，成功出画面后这里会自动记下这台摄像头的 IP / MAC、账号密码和 RTSP 路径。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card()
            } else {
                ForEach(cameras) { cam in
                    cameraCard(cam)
                }
            }
        }
    }

    private func cameraCard(_ cam: SavedCameraCredential) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "video.fill").foregroundStyle(AppTheme.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(cam.model?.isEmpty == false ? (cam.model ?? "") : "摄像头 \(cam.ip)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(cam.vendor?.isEmpty == false ? (cam.vendor ?? "") : RtspTemplates.brandLabel(cam.brandKey))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("出画面 \(cam.successCount) 次")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AppTheme.green.opacity(0.14), in: Capsule())
                    .foregroundStyle(AppTheme.green)
            }

            VStack(alignment: .leading, spacing: 4) {
                infoLine("IP", cam.ip)
                if let m = cam.mac, !m.isEmpty { infoLine("MAC", m) }
                if let p = cam.rtspPath, !p.isEmpty {
                    infoLine("RTSP", "\(cam.rtspPort.map { "\($0)" } ?? "554") · \(p)")
                }
                infoLine("验证", cam.verifiedByLabel)
                infoLine("最近", Self.timeText(cam.lastSuccessAt))
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("账号：\(cam.username)")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                    Text("密码：\(cam.password.isEmpty ? "空密码" : cam.password)")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                Spacer()
                CopyButton(value: "\(cam.username)\n\(cam.password)", label: "复制账号密码")
                Button(role: .destructive) {
                    vault.deleteCamera(key: cam.key)
                    revision += 1
                } label: {
                    Image(systemName: "trash")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
            }
            .padding(10)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .card()
    }

    private func infoLine(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(key)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            Text(value)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    // MARK: 品牌密码库

    private var brandSection: some View {
        let _ = revision
        let sections = vault.credentialSections()
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "品牌密码库（已验证 \(sections.reduce(0) { $0 + $1.entries.count }) 组）")
            if sections.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("还没有验证成功的密码")
                        .font(.subheadline.weight(.semibold))
                    Text("任一摄像头用某个账号密码成功出画面后，会自动记入对应品牌的密码库，并按成功率排序优先尝试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card()
            } else {
                ForEach(sections) { section in
                    brandCard(section)
                }
            }
        }
    }

    private func brandCard(_ section: BrandCredentialSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "key.horizontal.fill").foregroundStyle(AppTheme.green)
                Text(section.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(section.entries.count) 组")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 8)

            ForEach(section.entries) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(entry.username) / \(entry.password.isEmpty ? "空密码" : entry.password)")
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .textSelection(.enabled)
                            Text("成功率 \(Int((entry.successRate * 100).rounded()))% · 成功 \(entry.successCount) / 尝试 \(entry.attemptCount)\(entry.isBuiltin ? " · 出厂默认" : " · 已验证密码")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button(role: .destructive) {
                            vault.deleteCredential(id: entry.id)
                            revision += 1
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let t = entry.lastSuccessAt {
                        Text("最近成功：\(Self.timeText(t))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    ProgressView(value: entry.successRate)
                        .tint(entry.successRate >= 0.7 ? AppTheme.green : AppTheme.orange)
                }
                .padding(.vertical, 8)
                if entry.id != section.entries.last?.id {
                    Divider()
                }
            }
        }
        .card()
    }

    private var clearCard: some View {
        Button(role: .destructive) {
            confirmClear = true
        } label: {
            Label("清空全部密码记录", systemImage: "trash.fill")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.top, 4)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("说明").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text("• 密码只存在本机 UserDefaults 中，不上传、不联网同步；换手机或卸载 App 后不会保留。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("• 发现密码输错、摄像头换了密码或设备转卖时，点对应条目的删除按钮即可移除；本页也可以一键清空。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("• 密码库只统计真实验证成功的账号密码；输错一次的临时密码不会写入，避免污染同品牌推荐顺序。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private static func timeText(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}