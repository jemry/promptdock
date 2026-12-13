import Testing
import Foundation
@testable import PromptDockCore

/// 覆盖层（spec 16.5）：Paste 条目不保存命令原文；只写改动的字段；关键词为替换语义。
@Suite struct CommandOverrideTests {

    private func item(_ kind: CommandSourceKind, cmd: String = "src-cmd", keywords: [String] = ["b", "c"],
                      comment: String = "# 源注释") -> CommandItem {
        CommandItem(id: "x", sourceKind: kind, sourceLabel: "来源", title: "源标题", cmd: cmd, category: "源分类",
                    keywords: keywords, desc: "源说明", comment: comment)
    }

    @Test func pinboardOverrideNeverReplacesCommandText() {
        var pin = item(.pinboard, cmd: "real-secret-from-paste")
        CommandStore.applyOverride(CommandOverride(title: "新标题", cmd: "stale-old-secret"), to: &pin)
        #expect(pin.cmd == "real-secret-from-paste")
        #expect(pin.title == "新标题")
    }

    @Test func zshrcOverrideCanReplaceCommandText() {
        var auto = item(.autoZshrc)
        CommandStore.applyOverride(CommandOverride(cmd: "edited"), to: &auto)
        #expect(auto.cmd == "edited")
    }

    @Test func keywordsOverrideReplacesSoKeywordsCanBeRemoved() {
        var auto = item(.autoZshrc, keywords: ["b", "c"])
        CommandStore.applyOverride(CommandOverride(keywords: ["a"]), to: &auto)
        #expect(auto.keywords == ["a"])
    }

    @Test func 覆盖层可标记敏感并剥参数() {
        var pin = item(.pinboard, cmd: "登录密码 <password>")
        pin.params = CommandParameterParser.extract(from: pin.cmd)
        #expect(!pin.params.isEmpty)
        CommandStore.applyOverride(CommandOverride(sensitive: true), to: &pin)
        #expect(pin.sensitive)
        #expect(pin.params.isEmpty)   // 敏感条目重新水化时剥掉参数，避免表单回显密码
    }

    @Test func 覆盖层可解除敏感并恢复参数() {
        var pin = item(.pinboard, cmd: " ssh <host> ")
        pin.sensitive = true
        CommandStore.applyOverride(CommandOverride(sensitive: false), to: &pin)
        #expect(!pin.sensitive)
        #expect(!pin.params.isEmpty)
    }

    @Test func 后续编辑保留已有敏感标记() throws {
        let existing = CommandOverride(sensitive: true)
        let shown = item(.pinboard, cmd: "real")
        var edited = shown
        edited.title = "改个标题"
        let ov = CommandOverride.updated(existing, from: shown, to: edited)
        #expect(ov?.sensitive == true)
        #expect(ov?.title == "改个标题")
    }

    @Test func 设置页切换敏感写入覆盖层() throws {
        let shown = item(.pinboard, cmd: "real")
        var edited = shown
        edited.sensitive = true
        #expect(CommandOverride.updated(nil, from: shown, to: edited)?.sensitive == true)
        // 解除自动判定的敏感：显式写 false
        var autoSensitive = shown
        autoSensitive.sensitive = true
        var unmarked = autoSensitive
        unmarked.sensitive = false
        #expect(CommandOverride.updated(nil, from: autoSensitive, to: unmarked)?.sensitive == false)
        // 没改敏感就不写
        #expect(CommandOverride.updated(nil, from: shown, to: shown) == nil)
    }

    @Test func 旧配置没有敏感字段时解码为空() throws {
        let ov = try JSONDecoder().decode(CommandOverride.self, from: Data(#"{"title":"x"}"#.utf8))
        #expect(ov.sensitive == nil)
    }

    @Test func onlyChangedFieldsAreWrittenAndExistingOnesKept() throws {
        let shown = item(.autoZshrc)
        var edited = shown
        edited.title = "改过的标题"
        let ov = try #require(CommandOverride.updated(CommandOverride(hidden: true), from: shown, to: edited))
        #expect(ov == CommandOverride(title: "改过的标题", hidden: true))
    }

    @Test func unchangedFieldsLeaveSourceUpdatesEffective() throws {
        // 只改了标题：之后 .zshrc 注释更新仍然生效
        let shown = item(.autoZshrc)
        var edited = shown
        edited.title = "新标题"
        let ov = try #require(CommandOverride.updated(nil, from: shown, to: edited))
        var refreshed = item(.autoZshrc, comment: "# 源注释已更新")
        CommandStore.applyOverride(ov, to: &refreshed)
        #expect(refreshed.comment == "# 源注释已更新")
        #expect(refreshed.title == "新标题")
    }

    @Test func pinboardEditNeverWritesCommandText() {
        let shown = item(.pinboard, cmd: "secret")
        var edited = shown
        edited.cmd = "changed-secret"
        edited.hidden = true
        let ov = CommandOverride.updated(nil, from: shown, to: edited)
        #expect(ov == CommandOverride(hidden: true))
        #expect(ov?.cmd == nil)
    }

    @Test func noChangeProducesNoOverride() {
        let shown = item(.autoScript)
        #expect(CommandOverride.updated(nil, from: shown, to: shown) == nil)
    }
}
