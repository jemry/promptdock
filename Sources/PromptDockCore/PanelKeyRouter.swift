public enum PanelCommand: Sendable, Equatable {
    case moveUp, moveDown, paste, copy, close, back
    /// ⌘1–⌘9、⌘0 直选列表第 N 条并触发（与 ↩ 走同一路径）。
    case select(Int)
    /// ⌃, / ⌘, 打开设置窗口。
    case openSettings
    /// ⇥ Tab 切到下一个分组（2026-12-03）；是否生效由面板按模式与阶段判断。
    case cycleGroup
    /// ⇧⇥：命令参数框里向前移动；开启命令功能时切到上一个页签；关闭时与 ⇥ 相同（spec 16.3）。
    case cycleGroupBackward
    /// [ / ] 切换分类：-1 上一个、+1 下一个（「全部」参与循环）。
    case cycleCategory(Int)
    /// ⌘D 收藏 / 取消收藏当前选中条目（2026-12-03）。
    case toggleFavorite
    /// ⌘Z 撤销刚写入的日程/待办（spec 9.9）；其余场景放行。
    case undo
    /// ⌘E 原地拆解解释当前命令参数与风险。
    case explainCommand
    /// ⌘K 将搜索框意图交给大模型实时生成终端命令。
    case askAICommand
    /// ⇧↩ 强制将命令发送至终端（在非终端宿主呼出时使用）。
    case shiftPaste
}

/// 面板内按键到命令的映射（spec 8.1）。
public enum PanelKeyRouter {
    /// 数字键 1-9、0 的 keyCode（苹果键盘物理布局乱序：5 在 23、6 在 22 等）；0 映射第 10 条。
    public static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]

    /// - Parameter hasMarkedText: 输入法是否正在组字。组字时所有按键交给输入法处理。
    public static func command(keyCode: UInt16, commandKey: Bool, controlKey: Bool = false,
                               shiftKey: Bool = false, optionKey: Bool = false,
                               hasMarkedText: Bool) -> PanelCommand? {
        guard !hasMarkedText else { return nil }
        if keyCode == 43, commandKey || controlKey { return .openSettings }   // 逗号
        if keyCode == 2, commandKey, !controlKey { return .toggleFavorite }   // ⌘D 收藏
        if keyCode == 6, commandKey, !controlKey { return .undo }             // ⌘Z 撤销写入的日程
        if keyCode == 14, commandKey, !controlKey { return .explainCommand }  // ⌘E 命令解释
        if keyCode == 40, commandKey, !controlKey { return .askAICommand }    // ⌘K AI生成命令
        if !commandKey {
            if keyCode == 48 { return shiftKey ? .cycleGroupBackward : .cycleGroup }   // Tab / ⇧Tab
            if keyCode == 33 { return .cycleCategory(-1) }     // [
            if keyCode == 30 { return .cycleCategory(1) }      // ]
        }
        if commandKey, !controlKey, let digit = Self.digitKeyCodes.firstIndex(of: keyCode) {
            // ⌘1–⌘9、⌘0 直选（0 = 第 10 条）；裸数字键是输入内容，放行给输入框（spec 8.1，2026-12-10）
            return .select(digit + 1)
        }
        // ⌥↩ 放行给输入框插入换行（spec 9.2）。不能写成 `case 36, 76 where …`：where 只约束最后一个模式
        if keyCode == 36 || keyCode == 76, optionKey, !commandKey { return nil }
        switch keyCode {
        case 126: return .moveUp
        case 125: return .moveDown
        case 36, 76: return commandKey ? .copy : (shiftKey ? .shiftPaste : .paste)   // Return / 小键盘 Enter
        case 53: return .close
        case 123: return .back                             // ←：动作结果页返回列表，其余场景放行
        default: return nil
        }
    }
}
