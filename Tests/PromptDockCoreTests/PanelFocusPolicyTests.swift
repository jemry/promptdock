import Testing
@testable import PromptDockCore

/// 剪贴板工具接管焦点时面板不关闭（spec 8.1，2026-12-07）。
struct PanelFocusPolicyTests {

    @Test func Paste激活时保持面板() {
        #expect(PanelFocusPolicy.onActivate(bundleID: "com.wiheads.paste", pid: 9, hostPID: 1, awaitingTool: false) == .keepForTool)
    }

    @Test func Paste关闭切回原应用时重新聚焦() {
        #expect(PanelFocusPolicy.onActivate(bundleID: "com.superlogical.rex", pid: 1, hostPID: 1, awaitingTool: true) == .refocus)
    }

    @Test func Paste关闭后切去别的应用则关闭() {
        #expect(PanelFocusPolicy.onActivate(bundleID: "com.google.Chrome", pid: 2, hostPID: 1, awaitingTool: true) == .hide)
        #expect(PanelFocusPolicy.onActivate(bundleID: "x", pid: 2, hostPID: nil, awaitingTool: true) == .hide)
    }

    @Test func 平时的激活不处理() {
        #expect(PanelFocusPolicy.onActivate(bundleID: "com.google.Chrome", pid: 2, hostPID: 1, awaitingTool: false) == .ignore)
    }
}
