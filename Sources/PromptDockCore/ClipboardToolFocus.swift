import Foundation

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

    /// 失焦当下立即关闭的判定路径。
    public enum ImmediateCloseReason: Equatable, Sendable {
        /// 剪贴板工具没在运行：失焦只可能是用户切走了。
        case noToolRunning
        /// 鼠标在面板外按下（或失焦瞬间仍按着鼠标键）。
        case externalClick
        /// 面板打开后，别的应用（不含剪贴板工具）刚被激活。
        case appActivated
    }

    /// 「用户自己切走了」的信号有效期（秒）：鼠标在面板外按下、别的应用被激活都算。
    public static let switchSignalWindow: TimeInterval = 0.2

    /// 面板刚失焦的那一刻能否立刻关，不必等 `onResign` 那 0.3s。
    ///
    /// 只有「工具在运行」又「看不出用户是自己切走的」才需要等：工具窗口在失焦后才完全出现，
    /// 此刻看不到它，分不清是 ⇧⌘V 弹工具还是用户点走了别的应用。
    /// 面板不抢激活状态，点回原应用时没有任何应用被激活，`userSwitchedAway` 里必须带上鼠标信号。
    public static func closesImmediatelyOnResign(toolRunning: Bool, userSwitchedAway: Bool) -> Bool {
        !toolRunning || userSwitchedAway
    }

    /// 面板刚失焦的那一刻能否立刻关；能立刻关则返回具体原因，否则返回 nil（进入 0.3s 等待）。
    ///
    /// 只采信**面板本次打开之后**（`>= shownAt`）且在 `switchSignalWindow`（0.2s）内的信号：
    /// 避免刚切到宿主应用 → 马上 ⌥Space → 马上 ⇧⌘V 呼出 Paste 时，把打开前的应用激活误判为「用户切走」。
    public static func immediateCloseReason(
        toolRunning: Bool,
        mousePressed: Bool,
        lastExternalClickAt: Date?,
        lastExternalActivationAt: Date?,
        shownAt: Date?,
        now: Date
    ) -> ImmediateCloseReason? {
        if !toolRunning { return .noToolRunning }
        if mousePressed || isRecentSignal(lastExternalClickAt, shownAt: shownAt, now: now) {
            return .externalClick
        }
        if isRecentSignal(lastExternalActivationAt, shownAt: shownAt, now: now) {
            return .appActivated
        }
        return nil
    }

    private static func isRecentSignal(_ timestamp: Date?, shownAt: Date?, now: Date) -> Bool {
        guard let timestamp else { return false }
        if let shownAt, timestamp < shownAt { return false }
        let elapsed = now.timeIntervalSince(timestamp)
        return elapsed >= 0 && elapsed <= switchSignalWindow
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
