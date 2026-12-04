import Foundation
import Testing
@testable import PromptDockCore

@Suite struct DeclaredGroupsTests {

    // MARK: tabs 合并

    private func prompt(_ id: String, group: String?) -> Prompt {
        Prompt(id: id, title: id, group: group, content: "x")
    }

    @Test func declaredGroupsAppearEvenWhenEmpty() {
        let tabs = PromptGroups.tabs(of: [prompt("a", group: nil)], declared: ["空组"])
        #expect(tabs == ["常用", "空组"])
    }

    @Test func declaredAndDerivedMergeWithoutDuplicates() {
        let prompts = [prompt("a", group: "想象力"), prompt("b", group: "运维")]
        let tabs = PromptGroups.tabs(of: prompts, declared: ["空组", "想象力"])
        // 常用 → 声明顺序（空组、想象力）→ 派生新增（运维）
        #expect(tabs == ["常用", "空组", "想象力", "运维"])
    }

    @Test func reservedNamesNeverBecomeGroups() {
        let tabs = PromptGroups.tabs(of: [prompt("a", group: nil)], declared: ["收藏", "常用", "组一"])
        #expect(tabs == ["常用", "组一"])
    }

    @Test func favoritesTabStillLeads() {
        let prompts = [prompt("a", group: nil)]
        let tabs = PromptGroups.tabs(of: prompts, favorites: ["a"], declared: ["组一"])
        #expect(tabs == ["收藏", "常用", "组一"])
    }

    // MARK: 存储

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("declared-groups-\(UUID().uuidString).json")
    }

    @Test func storePersistsOrderAndReloads() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredGroupsStore(fileURL: url)
        try store.add("乙")
        try store.add("甲")
        // 顺序按添加顺序保留，供 tab 排序
        #expect(store.groups == ["乙", "甲"])

        let reloaded = DeclaredGroupsStore(fileURL: url)
        #expect(reloaded.groups == ["乙", "甲"])
    }

    @Test func storeRejectsReservedAndDuplicates() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredGroupsStore(fileURL: url)
        #expect(throws: DeclaredGroupsStore.StoreError.reservedName) { try store.add("常用") }
        #expect(throws: DeclaredGroupsStore.StoreError.reservedName) { try store.add("收藏") }
        #expect(throws: DeclaredGroupsStore.StoreError.emptyName) { try store.add("   ") }
        try store.add("组一")
        #expect(throws: DeclaredGroupsStore.StoreError.duplicate) { try store.add("组一") }
    }

    @Test func storeRenameRemoveKeepOrder() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredGroupsStore(fileURL: url)
        try store.add("A"); try store.add("B"); try store.add("C")
        try store.rename("B", to: "B2")
        #expect(store.groups == ["A", "B2", "C"])
        try store.remove("A")
        #expect(store.groups == ["B2", "C"])
        // 改到已有名字 = 合并去重
        try store.rename("B2", to: "C")
        #expect(store.groups == ["C"])
    }

    @Test func corruptFileStartsEmpty() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        let store = DeclaredGroupsStore(fileURL: url)
        #expect(store.groups.isEmpty)
    }

    @Test func renameIntoDefaultRemovesDeclaration() throws {
        // 改到「常用」= 并入默认组：声明项直接移除，不报保留名错误
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredGroupsStore(fileURL: url)
        try store.add("A"); try store.add("B")
        try store.rename("A", to: "常用")
        #expect(store.groups == ["B"])
        #expect(throws: DeclaredGroupsStore.StoreError.reservedName) { try store.rename("B", to: "收藏") }
    }

    @Test func groupOptionsExcludeReservedNames() {
        // 设置页下拉（2026-12-04）：声明分组在前、派生分组按首现顺序，不含「常用」「收藏」
        let prompts = [prompt("a", group: nil), prompt("b", group: "运维"), prompt("c", group: "想象力")]
        #expect(PromptGroups.groupOptions(of: prompts, declared: ["空组", "运维"]) == ["空组", "运维", "想象力"])
        #expect(PromptGroups.groupOptions(of: [prompt("a", group: nil)]).isEmpty)
    }
}
