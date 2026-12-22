import AppKit
import ApplicationServices
import PromptDockCore

/// 读取当前前台应用中选中的文本（spec 9.1）。依赖辅助功能权限。
@MainActor
enum SelectionService {

    enum Source: String { case accessibility, copy }

    /// 读取结果经 SelectionFilter 过滤：命中误判规则（如只有空白）按无选区处理（spec 9.2）。
    static func read() async -> (text: String, source: Source)? {
        if let raw = readViaAccessibility(), let text = SelectionFilter.accept(raw) { return (text, .accessibility) }
        if let raw = await readViaCopy() {
            guard let text = SelectionFilter.accept(raw) else {
                Log.info("降级读取到 \(raw.count) 字但判定为误判（空白），按无选区处理")
                return nil
            }
            return (text, .copy)
        }
        return nil
    }


    /// ⌥Space 智能分流的第一步，全部同步，在面板上屏前完成（spec 16.1，2026-12-21 改为先出面板）。
    ///
    /// - 有 AX 选区：直接返回，调用方打开动作面板。
    /// - 没有 AX 选区：能模拟 ⌘C 的应用（非终端、已授权）里已经发出 ⌘C，返回探测器；
    ///   调用方**先打开提示词面板**，再 `await` 探测器结果，读到选区且用户还没操作面板时切到动作面板。
    ///   无选区时 ⌘C 不会改动剪贴板，要轮询满才能确定——这段等待以前挡在面板上屏之前。
    /// - 终端（不发 ⌘C，避免蜂鸣与延迟）或未授权：返回 nil，调用方直接打开提示词面板。
    static func beginSmartDispatch(frontmostApp: NSRunningApplication?) -> (selection: String?, probe: CopySelectionProbe?) {
        let started = DispatchTime.now()
        if let raw = readViaAccessibility(), let text = SelectionFilter.accept(raw) {
            let ms = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
            Log.info("⌥Space 选区探测：AX 命中 \(text.count) 字，\(ms)ms")
            return (text, nil)
        }
        guard !PasteService.isTerminalApp(frontmostApp), PasteService.isTrusted else {
            Log.info("⌥Space 选区探测：AX 无选区，不发 ⌘C（终端或未授权）")
            return (nil, nil)
        }
        return (nil, CopySelectionProbe())
    }


    /// 优先：辅助功能接口直接读取焦点元素的选区。
    private static func readViaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, "AXFocusedUIElement" as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, "AXSelectedText" as CFString, &selected) == .success,
              let text = selected as? String, !text.isEmpty else { return nil }
        return text
    }

    /// 降级：模拟 ⌘C，最多等 300ms，读取后恢复原剪贴板。
    /// 部分 Electron 应用（VS Code、飞书等）辅助功能接口取不到选区，需要走这条路径。
    private static func readViaCopy() async -> String? {
        let pb = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(pb)
        let before = pb.changeCount

        KeyboardEvents.postCommand(key: 8)   // kVK_ANSI_C

        var text: String?
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(20))
            if pb.changeCount != before {
                text = pb.string(forType: .string)
                break
            }
        }
        if pb.changeCount != before { snapshot.restore(to: pb) }
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

/// ⌥Space 智能分流的 ⌘C 降级探测：创建时已向原应用发出 ⌘C，之后异步轮询剪贴板。
/// 面板此时已经上屏并拿到键盘焦点，所以探测只看剪贴板变化，不再发任何按键。
@MainActor
final class CopySelectionProbe {
    private let pasteboard = NSPasteboard.general
    private let snapshot = PasteboardSnapshot.capture(NSPasteboard.general)
    private let changeCountBefore: Int

    init() {
        changeCountBefore = pasteboard.changeCount
        KeyboardEvents.postCommand(key: 8)
    }

    /// 读到选区返回原文（未经 `SelectionFilter` 过滤），没读到返回 nil；剪贴板被改动过就恢复原内容。
    func result() async -> String? {
        var text: String?
        for _ in 0..<7 {
            try? await Task.sleep(for: .milliseconds(18))
            if pasteboard.changeCount != changeCountBefore {
                text = pasteboard.string(forType: .string)
                break
            }
        }
        if pasteboard.changeCount != changeCountBefore { snapshot.restore(to: pasteboard) }
        return text
    }
}

enum KeyboardEvents {
    /// 发送 ⌘ + 指定虚拟键码。
    /// 按下并松开一个键，可带修饰键。
    static func post(key: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    static func postCommand(key: CGKeyCode) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
