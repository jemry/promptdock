import Foundation
import Testing
@testable import PromptDockCore

@Suite struct PromptBatchEditTests {

    private func prompt(_ id: String, group: String? = nil, category: String? = nil) -> Prompt {
        Prompt(id: id, title: id, group: group, category: category, content: "内容 \(id)")
    }

    private var prompts: [Prompt] {
        [
            prompt("a"),
            prompt("b", group: "想象力", category: "极限量化"),
            prompt("c", group: "想象力", category: "时空倒转"),
            prompt("d", group: "运维"),
        ]
    }

    @Test func setGroupMovesPrompt() {
        let result = PromptBatchEdit.setGroup(id: "a", group: "想象力").apply(to: prompts)
        #expect(result[0].group == "想象力")
        #expect(result[1].group == "想象力")   // 其余不动
        // 「常用」= 清空 group
        let backToDefault = PromptBatchEdit.setGroup(id: "b", group: "常用").apply(to: prompts)
        #expect(backToDefault[1].group == nil)
    }

    @Test func setCategoryAssignsAndClears() {
        let assigned = PromptBatchEdit.setCategory(id: "d", category: "别的分类").apply(to: prompts)
        #expect(assigned[3].category == "别的分类")

        let cleared = PromptBatchEdit.setCategory(id: "b", category: nil).apply(to: prompts)
        #expect(cleared[1].category == nil)
        #expect(cleared[1].group == "想象力")   // 组保留
    }

    @Test func renameGroupRewritesAllMembersAndMerges() {
        // 整组改名
        let renamed = PromptBatchEdit.renameGroup(from: "想象力", to: "灵感").apply(to: prompts)
        #expect(renamed[1].group == "灵感")
        #expect(renamed[2].group == "灵感")
        #expect(renamed[3].group == "运维")
        // 改到「常用」= 并入默认组
        let merged = PromptBatchEdit.renameGroup(from: "想象力", to: "常用").apply(to: prompts)
        #expect(merged[1].group == nil)
        #expect(merged[2].group == nil)
    }

    @Test func renameGroupNeverProducesFavoritesGroup() {
        // 「收藏」是保留名：不产出 group: 收藏 的条目
        let result = PromptBatchEdit.renameGroup(from: "想象力", to: "收藏").apply(to: prompts)
        #expect(result.allSatisfy { $0.group != "收藏" })
    }

    @Test func renameCategoryMergesIntoExisting() {
        let renamed = PromptBatchEdit.renameCategory(group: "想象力", from: "极限量化", to: "时空倒转").apply(to: prompts)
        #expect(renamed[1].category == "时空倒转")   // 合并进已有分类
        #expect(renamed[2].category == "时空倒转")
        // 其他组的同名分类不受影响
        let other = [prompt("x", group: "运维", category: "极限量化")]
        #expect(PromptBatchEdit.renameCategory(group: "想象力", from: "极限量化", to: "时空倒转")
            .apply(to: other)[0].category == "极限量化")
    }

    @Test func deleteGroupMovesMembersToDefaultAndClearsCategory() {
        let result = PromptBatchEdit.deleteGroup(group: "想象力").apply(to: prompts)
        #expect(result[1].group == nil)
        #expect(result[1].category == nil)   // 分类跟着组一起清
        #expect(result[3].group == "运维")   // 其他组不动
    }

    @Test func deleteCategoryKeepsGroup() {
        let result = PromptBatchEdit.deleteCategory(group: "想象力", category: "极限量化").apply(to: prompts)
        #expect(result[1].category == nil)
        #expect(result[1].group == "想象力")
        #expect(result[2].category == "时空倒转")   // 其他分类不动
    }

    @Test func applyingToMissingIDIsNoop() {
        let result = PromptBatchEdit.setGroup(id: "不存在", group: "新组").apply(to: prompts)
        #expect(result == prompts)
    }

    // MARK: - 移动到（组 + 分类一次落盘）

    @Test func moveSetsGroupAndCategoryTogether() {
        // 常用条目一步移入 想象力·极限量化
        let moved = PromptBatchEdit.move(id: "a", group: "想象力", category: "极限量化").apply(to: prompts)
        #expect(moved[0].group == "想象力")
        #expect(moved[0].category == "极限量化")
    }

    @Test func moveToDefaultClearsCategory() {
        // 移回「常用」：分类强制清空，不产生孤儿分类
        let moved = PromptBatchEdit.move(id: "b", group: "常用", category: "极限量化").apply(to: prompts)
        #expect(moved[1].group == nil)
        #expect(moved[1].category == nil)
    }

    @Test func moveWithinSameGroupKeepsOtherFields() {
        let moved = PromptBatchEdit.move(id: "b", group: "想象力", category: "时空倒转").apply(to: prompts)
        #expect(moved[1].group == "想象力")
        #expect(moved[1].category == "时空倒转")
        #expect(moved[1].content == "内容 b")
    }

    // MARK: 复查修复（2026-12-04）

    @Test func renameGroupIntoDefaultClearsCategories() {
        // 「常用」组不显示分类：并入后分类必须清空，否则成为看不见的残留数据
        let merged = PromptBatchEdit.renameGroup(from: "想象力", to: "常用").apply(to: prompts)
        #expect(merged[1].category == nil)
        #expect(merged[2].category == nil)
        // 普通改名保留分类
        let renamed = PromptBatchEdit.renameGroup(from: "想象力", to: "灵感").apply(to: prompts)
        #expect(renamed[1].category == "极限量化")
    }

    @Test func renameGroupToFavoritesIsNoOp() {
        let result = PromptBatchEdit.renameGroup(from: "想象力", to: "收藏").apply(to: prompts)
        #expect(result == prompts)
    }

    @Test func invalidReasonRejectsReservedAndEmptyTargets() {
        #expect(PromptBatchEdit.renameGroup(from: "想象力", to: "收藏").invalidReason != nil)
        #expect(PromptBatchEdit.renameGroup(from: "想象力", to: "  ").invalidReason != nil)
        #expect(PromptBatchEdit.renameCategory(group: "想象力", from: "极限量化", to: " ").invalidReason != nil)
        #expect(PromptBatchEdit.move(id: "a", group: "收藏", category: nil).invalidReason != nil)
        #expect(PromptBatchEdit.setGroup(id: "a", group: "收藏").invalidReason != nil)
        // 合法操作
        #expect(PromptBatchEdit.renameGroup(from: "想象力", to: "常用").invalidReason == nil)
        #expect(PromptBatchEdit.renameGroup(from: "想象力", to: "灵感").invalidReason == nil)
        #expect(PromptBatchEdit.deleteGroup(group: "想象力").invalidReason == nil)
    }
}
