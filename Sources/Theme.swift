import SwiftUI

enum AppTheme {
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    static let teal = Color(red: 0.20, green: 0.72, blue: 0.62)
    static let orange = Color(red: 0.96, green: 0.55, blue: 0.16)
    static let purple = Color(red: 0.52, green: 0.38, blue: 0.90)
    static let red = Color(red: 0.93, green: 0.28, blue: 0.25)
    static let green = Color(red: 0.18, green: 0.66, blue: 0.38)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let pageBG = Color(uiColor: .systemGroupedBackground)
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

/// 一行「标签：值」，值可以长按选中复制
struct KVRow: View {
    let k: String
    let v: String
    var mono: Bool = false
    var color: Color? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(k)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(v)
                .font(mono ? .system(.subheadline, design: .monospaced) : .subheadline)
                .foregroundStyle(color ?? .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 区块标题
struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
            .padding(.top, 6)
    }
}

/// 大按钮（系统 borderedProminent 样式）
struct ActionButton: View {
    let title: String
    var icon: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(disabled)
    }
}

/// 一键复制小按钮
struct CopyButton: View {
    let value: String
    var label: String = "复制"
    @State private var done = false

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                done = false
            }
        } label: {
            Label(done ? "已复制" : label, systemImage: done ? "checkmark" : "doc.on.doc")
                .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

/// 错误提示块
struct ErrorNote: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// 输入框统一样式
struct InputField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var mono: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .font(mono ? .system(.body, design: .monospaced) : .body)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// 可选的小标签块
struct Chip: View {
    let text: String
    var selected: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? AppTheme.accent : Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}