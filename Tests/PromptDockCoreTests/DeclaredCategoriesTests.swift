import Foundation
import Testing
@testable import PromptDockCore

@Suite struct DeclaredCategoriesTests {

    private func prompt(_ id: String, group: String?, category: String?) -> Prompt {
        Prompt(id: id, title: id, group: group, category: category, content: "x")
    }

    // MARK: 合并

    @Test func declaredCategoriesMergeWithDerived() {
        let prompts = [prompt("a", group: "G", category: "已有")]
        let merged = PromptGroups.categories(of: prompts, group: "G", declared: ["空分类", "已有"])
        #expect(merged == ["空分类", "已有"])
    }

    @Test func declaredCategoryForOtherGroupDoesNotLeak() {
        let prompts = [prompt("a", group: "G", category: "C")]
        #expect(PromptGroups.categories(of: prompts, group: "G", declared: []) == ["C"])
    }

    // MARK: 存储

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("declared-cats-\(UUID().uuidString).json")
    }

    @Test func storeAddPersistsPerGroup() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        try store.add("一级", to: "组A")
        try store.add("二级", to: "组A")
        try store.add("别的", to: "组B")
        #expect(store.categories(of: "组A") == ["一级", "二级"])

        let reloaded = DeclaredCategoriesStore(fileURL: url)
        #expect(reloaded.categories(of: "组A") == ["一级", "二级"])
        #expect(reloaded.categories(of: "组B") == ["别的"])
    }

    @Test func storeRejectsEmptyAndDuplicate() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        #expect(throws: DeclaredCategoriesStore.StoreError.emptyName) { try store.add("  ", to: "组A") }
        try store.add("C", to: "组A")
        #expect(throws: DeclaredCategoriesStore.StoreError.duplicate) { try store.add("C", to: "组A") }
        // 不同组同名分类允许
        try store.add("C", to: "组B")
    }

    @Test func renameAndRemoveWithinGroup() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        try store.add("A", to: "G"); try store.add("B", to: "G")
        try store.rename(in: "G", from: "A", to: "A2")
        #expect(store.categories(of: "G") == ["A2", "B"])
        try store.remove("A2", from: "G")
        #expect(store.categories(of: "G") == ["B"])
    }

    @Test func renameGroupMovesItsCategories() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        try store.add("C", to: "旧名")
        try store.renameGroup(from: "旧名", to: "新名")
        #expect(store.categories(of: "新名") == ["C"])
        #expect(store.categories(of: "旧名").isEmpty)
        // 改到已有组名 = 合并
        try store.add("D", to: "另一组")
        try store.renameGroup(from: "另一组", to: "新名")
        #expect(store.categories(of: "新名") == ["C", "D"])
    }

    @Test func removeGroupDropsItsCategories() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        try store.add("C", to: "G")
        try store.removeGroup("G")
        #expect(store.categories(of: "G").isEmpty)
    }

    @Test func renameGroupIntoDefaultDropsCategories() throws {
        // 「常用」组不承载分类：并入时声明分类一并丢弃
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DeclaredCategoriesStore(fileURL: url)
        try store.add("C", to: "G")
        try store.renameGroup(from: "G", to: "常用")
        #expect(store.categories(of: "常用").isEmpty)
        #expect(store.all.isEmpty)
    }
}
