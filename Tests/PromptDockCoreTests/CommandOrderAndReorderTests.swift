import Foundation
import Testing
@testable import PromptDockCore

@Suite struct CommandOrderAndReorderTests {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cmd(_ id: String, kind: CommandSourceKind = .custom, cmdText: String? = nil) -> CommandItem {
        CommandItem(id: id, sourceKind: kind, sourceLabel: kind.rawValue, title: id, cmd: cmdText ?? "run \(id)", category: "测试")
    }

    @Test func mergeCatalogHonorsStoredOrderAcrossAllSourcesAndAppendsNewItems() {
        let customA = cmd("cmd:a", kind: .custom)
        let autoZsh = cmd("auto:zshrc:deploy", kind: .autoZshrc)
        let autoNew = cmd("auto:script:new-tool", kind: .autoScript)
        let pinCred = cmd("pinboard:99", kind: .pinboard)

        let store = CommandStoreData(
            custom: [customA],
            overrides: [:],
            order: ["pinboard:99", "missing:stale", "auto:zshrc:deploy", "cmd:a"]
        )
        let merged = CommandStore.mergeCatalog(
            store: store,
            autoItems: [autoZsh, autoNew],
            pinboardItems: [pinCred],
            includeHidden: false
        )
        #expect(merged.map(\.id) == ["pinboard:99", "auto:zshrc:deploy", "cmd:a", "auto:script:new-tool"])
    }

    @Test func commandStoreFilePersistsOrderWithoutTouchingCommentsAndOmitsWhenEmpty() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        try """
        version: 1

        # 自定义区手写注释
        custom:
          - id: cmd:a
            title: A
            cmd: echo a

        # 覆盖层手写注释
        overrides:
          cct:
            title: 启动
        """.write(to: url, atomically: true, encoding: .utf8)

        try CommandStoreFile.apply([.setOrder(["pinboard:1", "cmd:a", "pinboard:1", ""])], to: url)
        let textWithOrder = try String(contentsOf: url, encoding: .utf8)
        #expect(textWithOrder.contains("# 自定义区手写注释"))
        #expect(textWithOrder.contains("# 覆盖层手写注释"))
        guard case .loaded(let loaded) = CommandStoreFile.load(url) else {
            Issue.record("写入 order 后应可正常读取"); return
        }
        #expect(loaded.order == ["pinboard:1", "cmd:a"])

        // 新增自定义命令时，已有 order 自动把新命令置顶；修改既有命令不改变其顺序
        try CommandStoreFile.apply([.upsertCustom(cmd("cmd:new", cmdText: "echo new"))], to: url)
        var editedA = cmd("cmd:a", cmdText: "echo a2")
        editedA.title = "A2"
        try CommandStoreFile.apply([.upsertCustom(editedA)], to: url)
        guard case .loaded(let afterUpsert) = CommandStoreFile.load(url) else {
            Issue.record("upsert 后应可读"); return
        }
        #expect(afterUpsert.order == ["cmd:new", "pinboard:1", "cmd:a"])

        // 删除自定义命令时同步从 order 移除
        try CommandStoreFile.apply([.deleteCustom(id: "cmd:new")], to: url)
        guard case .loaded(let afterDelete) = CommandStoreFile.load(url) else {
            Issue.record("delete 后应可读"); return
        }
        #expect(afterDelete.order == ["pinboard:1", "cmd:a"])

        // 重置为空排序时从 YAML 移除 order 段
        try CommandStoreFile.apply([.setOrder([])], to: url)
        let resetText = try String(contentsOf: url, encoding: .utf8)
        #expect(!resetText.contains("\norder:"))
        #expect(!resetText.hasPrefix("order:"))
        guard case .loaded(let afterReset) = CommandStoreFile.load(url) else {
            Issue.record("重置后应可读"); return
        }
        #expect(afterReset.order.isEmpty)
    }

    @Test func settingThenClearingOrderRestoresFileByteForByte() throws {
        let url = try tempDir().appendingPathComponent("commands.yaml")
        let original = "version: 1\n\n# 自定义区手写注释\ncustom:\n  - id: cmd:a\n    title: A\n    cmd: echo a\n\n# 覆盖层手写注释\noverrides:\n  cct:\n    title: 启动\n"
        try original.write(to: url, atomically: true, encoding: .utf8)

        try CommandStoreFile.apply([.setOrder(["cmd:a", "pinboard:1"])], to: url)
        let withOrder = try String(contentsOf: url, encoding: .utf8)
        // order 段与 version、后续段之间各隔一个空行
        #expect(withOrder.hasPrefix("version: 1\n\norder:\n- cmd:a\n- pinboard:1\n\n# 自定义区手写注释\n"))

        try CommandStoreFile.apply([.setOrder(["pinboard:1", "cmd:a"])], to: url)
        #expect(try String(contentsOf: url, encoding: .utf8).hasPrefix("version: 1\n\norder:\n- pinboard:1\n- cmd:a\n\n# 自定义区"))

        try CommandStoreFile.apply([.setOrder([])], to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @Test func itemReorderMoveRelativeWorksInFullAndFilteredViews() {
        // 全量 [a, b, c, d, e]，筛选视图仅见 [b, d]：把 d 拖到 b 位置，全量变为 [a, d, b, c, e]
        var list = ["a", "b", "c", "d", "e"]
        let movedUp = ItemReorder.move(in: &list, id: { $0 }, movingID: "d", toTargetID: "b")
        #expect(movedUp)
        #expect(list == ["a", "d", "b", "c", "e"])

        // 从上往下拖：把 d 拖到 c 位置，d 落到 c 之后 -> [a, b, c, d, e]
        let movedDown = ItemReorder.move(in: &list, id: { $0 }, movingID: "d", toTargetID: "c")
        #expect(movedDown)
        #expect(list == ["a", "b", "c", "d", "e"])

        // 在可见子集 [b, d] 内执行「上移 / 置顶 / 置底」
        let stepUp = ItemReorder.step(in: &list, id: { $0 }, targetID: "d", withinVisibleIDs: ["b", "d"], direction: .up)
        #expect(stepUp)
        #expect(list == ["a", "d", "b", "c", "e"])

        let toBottom = ItemReorder.step(in: &list, id: { $0 }, targetID: "d", withinVisibleIDs: ["d", "b", "e"], direction: .bottom)
        #expect(toBottom)
        #expect(list == ["a", "b", "c", "e", "d"])

        let toTop = ItemReorder.step(in: &list, id: { $0 }, targetID: "d", withinVisibleIDs: ["a", "b", "d"], direction: .top)
        #expect(toTop)
        #expect(list == ["d", "a", "b", "c", "e"])
    }

    @Test func promptSectionFlattenedOrderAlignsSettingsAndPanel() {
        let prompts = [
            Prompt(id: "cat1", title: "Cat1", type: .snippet, group: "开发", category: "后端", content: "1"),
            Prompt(id: "uncat", title: "Uncat", type: .snippet, group: "开发", content: "2"),
            Prompt(id: "cat2", title: "Cat2", type: .snippet, group: "开发", category: "后端", content: "3"),
            Prompt(id: "act2", title: "Act2", type: .action, content: "a2"),
            Prompt(id: "act1", title: "Act1", type: .action, content: "a1"),
        ]
        let aligned = PromptGroups.alignedWithSections(prompts)
        // 开发组内：无分类在前，后端分类在后；动作保持顺序
        #expect(aligned.map(\.id) == ["uncat", "cat1", "cat2", "act2", "act1"])
    }
}
