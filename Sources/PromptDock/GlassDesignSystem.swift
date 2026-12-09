import AppKit
import SwiftUI

// MARK: - 全局浅色毛玻璃视觉令牌（对齐 macos-frosted-glass-ui 规范）

enum GlassTheme {
    /// 主强调翠绿 #169460
    static let emerald = Color(red: 0.086, green: 0.580, blue: 0.376)
    /// 深翠绿文字态 #12734b
    static let emeraldDark = Color(red: 0.071, green: 0.451, blue: 0.294)
    /// 主墨色标题 #1d1d1f
    static let ink = Color(red: 0.114, green: 0.114, blue: 0.122)
    /// 次要说明墨色 rgba(60, 60, 67, 0.62)
    static let inkSub = Color(red: 0.235, green: 0.235, blue: 0.263).opacity(0.62)
    /// 细分割线 rgba(0, 0, 0, 0.08)
    static let divider = Color.black.opacity(0.08)
    /// 管理后台浅灰画布底 #f5f6f8
    static let canvas = Color(red: 0.961, green: 0.965, blue: 0.973)
    /// 管理后台左侧列表冷灰底 #eef0f4
    static let sidebarBg = Color(red: 0.933, green: 0.941, blue: 0.957)

    static let nsEmerald = NSColor(srgbRed: 0.086, green: 0.580, blue: 0.376, alpha: 1)

    /// 语义分类圆点色板（7.5pt 实心圆点）
    static func dotColor(for category: String) -> Color {
        let c = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.contains("服务器") || c.contains("凭据") || c.contains("密码") {
            return Color(red: 0.882, green: 0.114, blue: 0.282) // #e11d48 玫红警示
        }
        if c.contains("网络") || c.contains("排障") {
            return Color(red: 0.898, green: 0.282, blue: 0.302) // #e5484d 珊瑚红
        }
        if c.contains("AI") || c.contains("动作") || c.contains("翻译") || c.contains("解释") {
            return Color(red: 0.557, green: 0.306, blue: 0.776) // #8e4ec6 紫罗兰
        }
        if c.contains("脚本") || c.contains("代码") || c.contains("开发") {
            return Color(red: 0.149, green: 0.502, blue: 0.922) // #2680eb 晴空蓝
        }
        if c.contains("平台") || c.contains("CLI") || c.contains("运维") || c.contains("容器") {
            return Color(red: 0.851, green: 0.467, blue: 0.024) // #d97706 琥珀橙
        }
        if c.contains("收藏") || c.contains("剪藏") || c.contains("笔记") {
            return Color(red: 0.031, green: 0.569, blue: 0.698) // #0891b2 青蓝
        }
        return emerald
    }
}

// MARK: - 强制浅色透亮磨砂玻璃背景层

struct FrostedPopoverBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .aqua)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .popover
        nsView.blendingMode = .behindWindow
        nsView.state = .active
        nsView.appearance = NSAppearance(named: .aqua)
    }
}

// MARK: - 差量重绘零延迟列表行（FastGlassRowView）

struct FastGlassRowView: View, Equatable {
    let index: Int?
    let category: String
    let title: String
    let subtitle: String
    let isFavorite: Bool
    let selected: Bool
    let hovered: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index
            && lhs.category == rhs.category
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.isFavorite == rhs.isFavorite
            && lhs.selected == rhs.selected
            && lhs.hovered == rhs.hovered
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let index {
                        Text("\(index)")
                            .font(.system(size: 12, weight: selected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(selected ? GlassTheme.emeraldDark : Color.black.opacity(0.42))
                            .frame(minWidth: 16, alignment: .leading)
                    }
                    Circle()
                        .fill(GlassTheme.dotColor(for: category))
                        .frame(width: 7.5, height: 7.5)
                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.ink)
                        .lineLimit(1)
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.8))
                        .foregroundStyle(selected ? GlassTheme.emeraldDark.opacity(0.88) : GlassTheme.inkSub)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.90, green: 0.65, blue: 0.10))
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(GlassTheme.emerald.opacity(0.115))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(GlassTheme.emerald.opacity(0.24), lineWidth: 0.6)
                    )
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(GlassTheme.emerald)
                            .frame(width: 3.5)
                            .padding(.vertical, 7)
                            .padding(.leading, 4)
                    }
            } else if hovered {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.black.opacity(0.045))
            }
        }
    }
}

// MARK: - 单行防折行毛玻璃动作按钮（GlassActionButton）

struct GlassActionButton: View {
    let title: String
    var primary: Bool = false
    var danger: Bool = false
    let action: () -> Void

    private var fgColor: Color {
        if danger { return Color(red: 0.82, green: 0.16, blue: 0.22) }
        return primary ? GlassTheme.emeraldDark : GlassTheme.ink
    }

    private var bgColor: Color {
        if danger { return Color.red.opacity(0.09) }
        return primary ? GlassTheme.emerald.opacity(0.15) : Color.white.opacity(0.76)
    }

    private var borderColor: Color {
        if danger { return Color.red.opacity(0.28) }
        return primary ? GlassTheme.emerald.opacity(0.35) : Color.black.opacity(0.13)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: primary ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(fgColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bgColor))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(borderColor, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 底栏极简按键徽章

struct GlassKeyHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.black.opacity(0.66))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.white.opacity(0.78), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.11), lineWidth: 0.6)
                )
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.black.opacity(0.55))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - 原生管理后台白卡与语义胶囊组件

struct SettingsWhiteCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(GlassTheme.divider, lineWidth: 1)
        )
    }
}

enum SettingsBadgeTone {
    case ok, danger, warn, neutral
}

struct SettingsPillBadge: View {
    let text: String
    var tone: SettingsBadgeTone = .neutral

    private var fg: Color {
        switch tone {
        case .ok: return GlassTheme.emeraldDark
        case .danger: return Color(red: 0.78, green: 0.14, blue: 0.24)
        case .warn: return Color(red: 0.72, green: 0.36, blue: 0.04)
        case .neutral: return Color.black.opacity(0.65)
        }
    }

    private var bg: Color {
        switch tone {
        case .ok: return GlassTheme.emerald.opacity(0.13)
        case .danger: return Color(red: 0.90, green: 0.15, blue: 0.28).opacity(0.11)
        case .warn: return Color.orange.opacity(0.14)
        case .neutral: return Color.black.opacity(0.06)
        }
    }

    private var border: Color {
        switch tone {
        case .ok: return GlassTheme.emerald.opacity(0.28)
        case .danger: return Color(red: 0.90, green: 0.15, blue: 0.28).opacity(0.26)
        case .warn: return Color.orange.opacity(0.28)
        case .neutral: return Color.black.opacity(0.10)
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 0.8))
    }
}
