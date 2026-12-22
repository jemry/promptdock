import Foundation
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

    // MARK: 失焦当下能否立刻关（spec 8.1，2026-12-22）：不再一律等 0.3s

    @Test func noToolRunningClosesImmediately() {
        // 唯一要等的就是剪贴板工具；它没开，失焦只能是用户切走了
        #expect(ClipboardToolFocus.closesImmediatelyOnResign(toolRunning: false, userSwitchedAway: false))
        #expect(ClipboardToolFocus.closesImmediatelyOnResign(toolRunning: false, userSwitchedAway: true))
    }

    @Test func userSwitchedAwayClosesImmediatelyEvenWithToolRunning() {
        // 鼠标在面板外按下过，或别的应用刚被激活：不是 ⇧⌘V 弹工具（工具窗口在失焦后才完全出现，此刻看不到）
        #expect(ClipboardToolFocus.closesImmediatelyOnResign(toolRunning: true, userSwitchedAway: true))
    }

    @Test func toolRunningWithoutSwitchSignalWaits() {
        #expect(!ClipboardToolFocus.closesImmediatelyOnResign(toolRunning: true, userSwitchedAway: false))
    }

    @Test func immediateCloseReasonIgnoresActivationBeforePanelShown() {
        // 刚切到宿主应用（t=0）→ 马上 ⌥Space 开面板（t=0.05）→ 马上 ⇧⌘V 呼出 Paste（t=0.15）：
        // 应用激活发生在打开面板之前，不能误判为「用户切走」，应进入 0.3s 等待。
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        let reason = ClipboardToolFocus.immediateCloseReason(
            toolRunning: true,
            mousePressed: false,
            lastExternalClickAt: nil,
            lastExternalActivationAt: t0,
            shownAt: t0.addingTimeInterval(0.05),
            now: t0.addingTimeInterval(0.15)
        )
        #expect(reason == nil)
    }

    @Test func immediateCloseReasonDistinguishesSignalsAndWindow() {
        let t0 = Date(timeIntervalSinceReferenceDate: 2000)
        // 工具未运行：直接关闭
        #expect(ClipboardToolFocus.immediateCloseReason(
            toolRunning: false, mousePressed: false,
            lastExternalClickAt: nil, lastExternalActivationAt: nil,
            shownAt: t0, now: t0.addingTimeInterval(1)
        ) == .noToolRunning)

        // 鼠标正按着：直接关闭
        #expect(ClipboardToolFocus.immediateCloseReason(
            toolRunning: true, mousePressed: true,
            lastExternalClickAt: nil, lastExternalActivationAt: nil,
            shownAt: t0, now: t0.addingTimeInterval(1)
        ) == .externalClick)

        // 打开后 0.2s 内鼠标在面板外按下：直接关闭
        #expect(ClipboardToolFocus.immediateCloseReason(
            toolRunning: true, mousePressed: false,
            lastExternalClickAt: t0.addingTimeInterval(0.5), lastExternalActivationAt: nil,
            shownAt: t0, now: t0.addingTimeInterval(0.68)
        ) == .externalClick)

        // 打开后 0.2s 内外部应用激活：直接关闭
        #expect(ClipboardToolFocus.immediateCloseReason(
            toolRunning: true, mousePressed: false,
            lastExternalClickAt: nil, lastExternalActivationAt: t0.addingTimeInterval(0.5),
            shownAt: t0, now: t0.addingTimeInterval(0.65)
        ) == .appActivated)

        // 超过 0.2s 窗口的旧点击/旧激活：不立即关闭
        #expect(ClipboardToolFocus.immediateCloseReason(
            toolRunning: true, mousePressed: false,
            lastExternalClickAt: t0.addingTimeInterval(0.1),
            lastExternalActivationAt: t0.addingTimeInterval(0.1),
            shownAt: t0, now: t0.addingTimeInterval(0.35)
        ) == nil)
    }

    @Test func panelAlreadyKeyStopsWaiting() {
        // 用户在 Paste 打开期间点回面板：面板已拿回焦点，结束等待
        #expect(ClipboardToolFocus.onTick(toolVisible: true, panelIsKey: true, frontmostPID: 1, hostPID: 1, ownPID: 2) == .done)
    }
}
