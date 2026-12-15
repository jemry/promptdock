import Testing
@testable import PromptDockCore

@Suite struct ClipboardToolFocusTests {

    @Test func resignWithToolVisibleKeepsPanel() {
        #expect(ClipboardToolFocus.onResign(toolVisible: true) == .wait)
        #expect(ClipboardToolFocus.onResign(toolVisible: false) == .hide)
    }

    @Test func waitsWhileToolVisible() {
        #expect(ClipboardToolFocus.onTick(toolVisible: true, panelIsKey: false, frontmostPID: 9, hostPID: 1, ownPID: 2) == .wait)
    }

    @Test func toolClosedBackToHostRefocuses() {
        // Paste 两种弹窗方式结束后前台都是宿主（激活式会切回宿主，非激活式前台从未离开宿主）
        #expect(ClipboardToolFocus.onTick(toolVisible: false, panelIsKey: false, frontmostPID: 1, hostPID: 1, ownPID: 2) == .refocus)
        #expect(ClipboardToolFocus.onTick(toolVisible: false, panelIsKey: false, frontmostPID: 2, hostPID: 1, ownPID: 2) == .refocus)
    }

    @Test func toolClosedToOtherAppHides() {
        #expect(ClipboardToolFocus.onTick(toolVisible: false, panelIsKey: false, frontmostPID: 5, hostPID: 1, ownPID: 2) == .hide)
        #expect(ClipboardToolFocus.onTick(toolVisible: false, panelIsKey: false, frontmostPID: nil, hostPID: 1, ownPID: 2) == .hide)
    }

    @Test func panelAlreadyKeyStopsWaiting() {
        // 用户在 Paste 打开期间点回面板：面板已拿回焦点，结束等待
        #expect(ClipboardToolFocus.onTick(toolVisible: true, panelIsKey: true, frontmostPID: 1, hostPID: 1, ownPID: 2) == .done)
    }
}
