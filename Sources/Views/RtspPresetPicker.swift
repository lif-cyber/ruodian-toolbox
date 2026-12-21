import SwiftUI

// MARK: - RTSP 码流模板选择（常用品牌快捷 Chip + 全部品牌菜单）

struct RtspPresetPicker: View {
    @Binding var urlText: String
    let username: String
    let password: String
    let vendor: String?
    let model: String?
    let source: String
    var note: String = "码流模板（点一下切换路径，IP 和端口沿用上面的地址）"

    private var detectedKey: String {
        RtspTemplates.brandKey(vendor: vendor, source: source, model: model)
    }

    private var currentPath: String? {
        RtspTemplates.pathOfURL(urlText)
    }

    private var quickPresets: [RtspPreset] {
        var out: [RtspPreset] = []
        var seen = Set<String>()
        func add(_ p: RtspPreset) {
            let resolved = RtspTemplates.applyPlaceholders(p.path, username: username, password: password)
            if seen.insert(resolved).inserted { out.append(p) }
        }
        if let g = RtspTemplates.group(for: detectedKey) {
            for p in g.presets where p.role == .main || p.role == .sub { add(p) }
        }
        for p in RtspTemplates.allPresets where p.quick { add(p) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickPresets) { p in
                        Chip(text: p.title, selected: currentPath == resolvedPath(p)) {
                            apply(p.path)
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            Menu {
                ForEach(RtspTemplates.groups) { g in
                    Section(g.name) {
                        ForEach(g.presets) { p in
                            Button {
                                apply(p.path)
                            } label: {
                                if currentPath == resolvedPath(p) {
                                    Label(p.title, systemImage: "checkmark")
                                } else {
                                    Text(p.title)
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                    Text("全部品牌模板（\(RtspTemplates.groups.count) 类常见摄像头）")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func resolvedPath(_ p: RtspPreset) -> String {
        RtspTemplates.applyPlaceholders(p.path, username: username, password: password)
    }

    private func apply(_ path: String) {
        let resolved = RtspTemplates.applyPlaceholders(path, username: username, password: password)
        if let p = RtspClient.normalizeURL(urlText) {
            urlText = "rtsp://\(p.host):\(p.port)\(resolved)"
        } else {
            urlText = "rtsp://192.168.1.64:554\(resolved)"
        }
    }
}