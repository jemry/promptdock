import Foundation
import Testing
@testable import PromptDockCore

@Suite struct PromptGroupsTests {

    private func prompt(_ id: String, group: String? = nil, category: String? = nil) -> Prompt {
        Prompt(id: id, title: id, group: group, category: category, content: "内容 \(id)")
    }

    // MARK: - 分组逻辑

    @Test func tabsDefaultWhenNoGroups() {
        // 全部无分组：只有「常用」一个 tab，UI 以 count > 1 判断隐藏分组栏
        #expect(PromptGroups.tabs(of: [prompt("a"), prompt("b")]) == ["常用"])
        #expect(PromptGroups.tabs(of: []) == ["常用"])
    }

    @Test func tabsKeepFirstAppearanceOrder() {
        let prompts = [
            prompt("a"), prompt("b", group: "想象力"), prompt("c", group: "运维"),
            prompt("d", group: "想象力"), prompt("e", group: "写作"),
        ]
        #expect(PromptGroups.tabs(of: prompts) == ["常用", "想象力", "运维", "写作"])
    }

    @Test func categoriesOnlyForNamedGroup() {
        let prompts = [
            prompt("a", group: "想象力", category: "极限量化"),
            prompt("b", group: "想象力", category: "时空倒转"),
            prompt("c", group: "想象力"),   // 组内无分类的条目
            prompt("d", group: "想象力", category: "极限量化"),   // 重复分类去重
            prompt("e", group: "运维", category: "别的分类"),
            prompt("f", category: "无组不算"),
        ]
        #expect(PromptGroups.categories(of: prompts, group: "常用") == [])
        #expect(PromptGroups.categories(of: prompts, group: "想象力") == ["极限量化", "时空倒转"])
        #expect(PromptGroups.categories(of: prompts, group: "运维") == ["别的分类"])
    }

    @Test func filterByGroupAndCategory() {
        let prompts = [
            prompt("a"),
            prompt("b", group: "想象力", category: "极限量化"),
            prompt("c", group: "想象力", category: "时空倒转"),
            prompt("d", group: "想象力"),
            prompt("e", group: "运维"),
        ]
        // 无 group 归「常用」
        #expect(PromptGroups.filter(prompts, group: "常用", category: nil).map(\.id) == ["a"])
        // category = nil 表示该组全部
        #expect(PromptGroups.filter(prompts, group: "想象力", category: nil).map(\.id) == ["b", "c", "d"])
        #expect(PromptGroups.filter(prompts, group: "想象力", category: "极限量化").map(\.id) == ["b"])
        #expect(PromptGroups.filter(prompts, group: "运维", category: "不存在的分类").isEmpty)
    }

    // MARK: - 解析

    @Test func parsesGroupAndCategory() throws {
        let yaml = """
        version: 1
        prompts:
          - id: slim
            title: 百倍瘦身
            group: 想象力
            category: 极限量化
            keywords: [瘦身]
            content: |
              把项目缩小 10 倍
          - id: plain
            title: 无分组条目
            content: |
              普通条目
          - id: blank
            title: 空分组条目
            group: ""
            content: |
              空串按缺省处理
        """
        let result = try PromptLibraryParser.parse(yaml)
        #expect(result.warnings.isEmpty)   // group/category 是已知字段，不再报「忽略未知字段」

        let prompts = result.library.prompts
        #expect(prompts[0].group == "想象力")
        #expect(prompts[0].category == "极限量化")
        #expect(prompts[1].group == nil)
        #expect(prompts[2].group == nil)   // 空串归缺省组
        #expect(PromptGroups.tabs(of: prompts) == ["常用", "想象力"])
    }

    // MARK: - 写回往返（面板编辑不得丢分组字段）

    @Test func configWriterRoundTripKeepsGroupFields() throws {
        let yaml = """
        version: 1

        prompts:
          - id: slim
            title: 百倍瘦身
            group: 想象力
            category: 极限量化
            content: |
              把项目缩小 10 倍

          - id: keep
            title: 常用条目
            content: |
              普通条目
        """
        let base = try PromptLibraryParser.parse(yaml).library

        // 模拟面板内编辑第一条的 content：分组字段必须原样写回，不能被序列化丢掉
        var target = base
        target.prompts[0].content = "改过的内容\n"
        let updated = try ConfigWriter.update(yaml, from: base, to: target)

        let reparsed = try PromptLibraryParser.parse(updated).library
        #expect(reparsed.prompts == target.prompts)
        #expect(reparsed.prompts[0].group == "想象力")
        #expect(reparsed.prompts[0].category == "极限量化")
        #expect(reparsed.prompts[1].group == nil)
        // 无分组条目不写出 group 行，保持配置整洁
        #expect(updated.split(separator: "\n").filter { $0.contains("group:") }.count == 1)
    }

    // MARK: - 收藏 tab

    @Test func favoritesTabPrependedOnlyWhenPresent() {
        let prompts = [prompt("a"), prompt("b", group: "想象力")]
        // 没有收藏：不出现收藏 tab
        #expect(PromptGroups.tabs(of: prompts, favorites: []) == ["常用", "想象力"])
        #expect(PromptGroups.tabs(of: prompts, favorites: ["不存在的 id"]) == ["常用", "想象力"])
        // 有收藏：收藏 tab 打头
        #expect(PromptGroups.tabs(of: prompts, favorites: ["b"]) == ["收藏", "常用", "想象力"])
    }

    @Test func filterFavorites() {
        let prompts = [prompt("a"), prompt("b", group: "想象力"), prompt("c", group: "想象力")]
        let favorites: Set<String> = ["a", "c"]
        #expect(PromptGroups.filterFavorites(prompts, ids: favorites).map(\.id) == ["a", "c"])
        #expect(PromptGroups.filterFavorites(prompts, ids: []).isEmpty)
    }

    // MARK: - 按键路由

    @Test func routerMapsGroupAndCategoryKeys() {
        // Tab = 48、[ = 33、] = 30（美式键盘物理键码）
        #expect(PanelKeyRouter.command(keyCode: 48, commandKey: false, hasMarkedText: false) == .cycleGroup)
        #expect(PanelKeyRouter.command(keyCode: 33, commandKey: false, hasMarkedText: false) == .cycleCategory(-1))
        #expect(PanelKeyRouter.command(keyCode: 30, commandKey: false, hasMarkedText: false) == .cycleCategory(1))
        // ⌘ 组合不放行（⌘Tab 系统占用）；组字时全部交给输入法
        #expect(PanelKeyRouter.command(keyCode: 48, commandKey: true, hasMarkedText: false) == nil)
        #expect(PanelKeyRouter.command(keyCode: 33, commandKey: false, hasMarkedText: true) == nil)
    }

    @Test func routerMapsFavoriteShortcut() {
        // D = 2：⌘D 收藏选中条目；不带 ⌘ 的 d 是输入内容，放行给搜索框
        #expect(PanelKeyRouter.command(keyCode: 2, commandKey: true, hasMarkedText: false) == .toggleFavorite)
        #expect(PanelKeyRouter.command(keyCode: 2, commandKey: false, hasMarkedText: false) == nil)
    }
}
