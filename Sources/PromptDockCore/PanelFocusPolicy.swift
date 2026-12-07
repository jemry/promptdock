/// 面板失焦时是否关闭（spec 8.1，2026-12-07）。
///
/// 面板默认失焦即关；剪贴板工具（如 Paste 的 ⇧⌘V）弹窗会抢走焦点并把自己设为前台，
/// 关掉面板就没法把历史条目粘进输入框。实测 Paste 选中条目后会切回原前台应用再模拟 ⌘V，
/// 所以工具关闭、切回原应用时面板要立刻重新拿回焦点，让这次 ⌘V 落进面板。
public enum PanelFocusPolicy {
    /// 会临时接管焦点的剪贴板工具（bundle id）。只收录实测过的。
    public static let clipboardTools: Set<String> = ["com.wiheads.paste"]

    public enum Decision: Equatable {
        /// 剪贴板工具接管焦点：面板保持打开，等它关闭。
        case keepForTool
        /// 工具关闭并切回原应用：面板重新拿回焦点。
        case refocus
        /// 工具关闭后切去了别的应用：照常关闭面板。
        case hide
        /// 与面板无关的激活（失焦关闭由失焦路径处理）。
        case ignore
    }

    /// 面板可见期间有应用被激活时的处理。
    /// - Parameters:
    ///   - hostPID: 呼出面板时的前台应用（面板不抢激活，Paste 结束后会切回它）。
    ///   - awaitingTool: 当前是否在等剪贴板工具关闭。
    public static func onActivate(bundleID: String?, pid: Int32, hostPID: Int32?, awaitingTool: Bool) -> Decision {
        if let bundleID, clipboardTools.contains(bundleID) { return .keepForTool }
        guard awaitingTool else { return .ignore }
        return pid == hostPID ? .refocus : .hide
    }
}
