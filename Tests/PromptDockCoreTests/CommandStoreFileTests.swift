import Foundation
import Testing
@testable import PromptDockCore

/// commands.yaml 的读写保护（spec 16.5）。
@Suite struct CommandStoreFileTests {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func custom(_ id: String, _ cmd: String) -> CommandItem {
        CommandItem(id: id, sourceKind: .custom, sourceLabel: "自定义", title: id, cmd: cmd, category: "测试")
    }

    // MARK: 读取

    @Test func missingFileLoadsAsMissingWithoutBuiltIns() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        #expect(CommandStoreFile.load(url) == .missing)
        #expect(CommandStoreFile.load(url).data.custom.isEmpty)
    }

    @Test func invalidFileLoadsAsInvalid() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try "custom: [unclosed".write(to: url, atomically: true, encoding: .utf8)
        guard case .invalid = CommandStoreFile.load(url) else {
            Issue.record("应判定为格式错误"); return
        }
    }

    @Test func lenientDecodingAcceptsMinimalEntriesAndMissingTopLevelKeys() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try """
        custom:
          - id: cmd:hello
            title: 打招呼
            cmd: echo <name>
        """.write(to: url, atomically: true, encoding: .utf8)
        guard case .loaded(let data) = CommandStoreFile.load(url) else {
            Issue.record("最小条目应能读取"); return
        }
        #expect(data.version == 1)
        #expect(data.overrides.isEmpty)
        let item = try #require(data.custom.first)
        #expect(item.sourceKind == .custom)
        #expect(item.category == ShellCommandScanner.uncategorizedName)
        #expect(item.params.map(\.name) == ["name"])   // 派生字段读取时重建
    }

    @Test func entryMissingRequiredFieldMakesFileInvalid() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try "custom:\n  - id: cmd:x\n    title: 缺命令\n".write(to: url, atomically: true, encoding: .utf8)
        guard case .invalid = CommandStoreFile.load(url) else {
            Issue.record("缺 cmd 应判定为格式错误"); return
        }
    }

    @Test func readsLegacyJSON() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try #"{"version":1,"custom":[],"overrides":{"cct":{"title":"启动"}}}"#
            .write(to: url, atomically: true, encoding: .utf8)
        guard case .loaded(let data) = CommandStoreFile.load(url) else {
            Issue.record("应兼容 JSON"); return
        }
        #expect(data.overrides["cct"]?.title == "启动")
    }

    // MARK: 写入

    @Test func firstWriteContainsOnlyTheEditNoBuiltInsNoDerivedFields() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "echo <x>"))], to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("cmd:a"))
        #expect(!text.contains("cmd:port-listen"))     // 内置示例不落盘
        #expect(!text.contains("quickTokens"))
        #expect(!text.contains("params"))
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("写后应可读"); return }
        #expect(data.custom.map(\.id) == ["cmd:a"])
    }

    @Test func invalidFileRefusesAnyWriteAndStaysUnchanged() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        let original = "custom: [unclosed"
        try original.write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) {
            try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: url)
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
        #expect(!FileManager.default.fileExists(atPath: url.path + ".bak"))
    }

    @Test func writeBacksUpPreviousContent() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: url)
        let first = try String(contentsOf: url, encoding: .utf8)
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:b", "b"))], to: url)
        let bak = url.deletingLastPathComponent().appendingPathComponent("commands.yaml.bak")
        #expect(try String(contentsOf: bak, encoding: .utf8) == first)
    }

    @Test func editsApplyToCurrentDiskStateSoConcurrentHoldersDoNotOverwrite() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:panel", "p"))], to: url)    // 面板新增
        try CommandStoreFile.apply([.setOverride(key: "auto:zshrc:x", CommandOverride(title: "改名"))], to: url) // 设置页保存
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("应可读"); return }
        #expect(data.custom.map(\.id) == ["cmd:panel"])
        #expect(data.overrides["auto:zshrc:x"]?.title == "改名")
    }

    @Test func unchangedSectionKeepsComments() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try """
        version: 1
        custom: []
        # 覆盖层：手写注释要保留
        overrides:
          cct:
            # 行内注释
            title: 启动
        """.write(to: url, atomically: true, encoding: .utf8)
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("# 覆盖层：手写注释要保留"))
        #expect(text.contains("# 行内注释"))
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("应可读"); return }
        #expect(data.custom.map(\.id) == ["cmd:a"])
        #expect(data.overrides["cct"]?.title == "启动")
    }

    @Test func deleteAndOverrideRemoval() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a")), .upsertCustom(custom("cmd:b", "b")),
                                    .setOverride(key: "k", CommandOverride(hidden: true))], to: url)
        try CommandStoreFile.apply([.deleteCustom(id: "cmd:a"), .setOverride(key: "k", nil)], to: url)
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("应可读"); return }
        #expect(data.custom.map(\.id) == ["cmd:b"])
        #expect(data.overrides.isEmpty)
    }

    @Test func upsertReplacesExistingInPlaceAndNewGoesFirst() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: url)
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:b", "b"))], to: url)
        var edited = custom("cmd:a", "a2")
        edited.title = "改过"
        try CommandStoreFile.apply([.upsertCustom(edited)], to: url)
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("应可读"); return }
        #expect(data.custom.map(\.id) == ["cmd:b", "cmd:a"])
        #expect(data.custom.last?.cmd == "a2")
    }

    @Test func writesThroughSymlinkToRealFile() throws {
        let dir = try tempDir()
        let real = dir.appendingPathComponent("real.yaml")
        let link = dir.appendingPathComponent("commands.yaml")
        try "custom: []\n".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: link)
        let attrs = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attrs[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try String(contentsOf: real, encoding: .utf8).contains("cmd:a"))
    }

    @Test func legacyJSONIsRewrittenAsYAMLKeepingData() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try #"{"version":1,"custom":[],"overrides":{"cct":{"title":"启动"}}}"#
            .write(to: url, atomically: true, encoding: .utf8)
        try CommandStoreFile.apply([.upsertCustom(custom("cmd:a", "a"))], to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.hasPrefix("{"))
        guard case .loaded(let data) = CommandStoreFile.load(url) else { Issue.record("应可读"); return }
        #expect(data.overrides["cct"]?.title == "启动")
        #expect(data.custom.map(\.id) == ["cmd:a"])
    }
}
