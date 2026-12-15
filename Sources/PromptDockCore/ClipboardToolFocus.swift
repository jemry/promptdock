/// 剪贴板工具（Paste ⇧⌘V）弹出时面板不关，工具关闭后面板拿回焦点（spec 8.1，2026-12-15）。
///
/// 只保证「面板还在、焦点回到输入框」，不保证工具选中后自动粘贴的 ⌘V 落进面板：
/// 面板不激活应用，工具记下的原应用是宿主，它的 ⌘V 会落进宿主。用法是在工具里 ⌘C 复制，回面板 ⌘V。
///
/// 判断工具是否打开看「屏幕上有没有它的窗口」，不看应用激活通知：Paste 有时激活自己、有时不激活，
/// 不激活时没有任何激活通知（2026-12-15 实测）；Paste 关闭时屏幕上没有它的窗口。
public enum ClipboardToolFocus {
    /// 会临时接管焦点的剪贴板工具（bundle id）。只收录实测过的。
    public static let tools: Set<String> = ["com.wiheads.paste"]

    public enum Decision: Equatable {
        /// 工具仍打开（或刚失焦时工具已弹出）：面板保持打开，继续等。
        case wait
        /// 工具已关闭、前台回到宿主：面板拿回焦点。
        case refocus
        /// 失焦不是工具引起的，或工具关闭后切去了别的应用：关闭面板。
        case hide
        /// 面板已经拿回焦点（用户点回面板）：结束等待。
        case done
    }

    /// 面板失焦一小段时间后的判断。
    public static func onResign(toolVisible: Bool) -> Decision {
        toolVisible ? .wait : .hide
    }

    /// 等待期间的周期判断。
    public static func onTick(toolVisible: Bool, panelIsKey: Bool,
                              frontmostPID: Int32?, hostPID: Int32?, ownPID: Int32) -> Decision {
        if panelIsKey { return .done }
        if toolVisible { return .wait }
        guard let frontmostPID else { return .hide }
        return frontmostPID == hostPID || frontmostPID == ownPID ? .refocus : .hide
    }
}
