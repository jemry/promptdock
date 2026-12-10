import Testing
@testable import PromptDockCore

/// 设置页提示词列表按类型、分组、分类分节（spec 9.7）。
@Suite struct PromptSectionsTests {

    private func p(_ id: String, _ type: PromptType = .snippet, group: String? = nil, category: String? = nil) -> Prompt {
        Prompt(id: id, title: id, type: type, group: group, category: category, content: "x")
    }

    @Test func snippetsFirstThenActionsWithDefaultGroupFirst() {
        let prompts = [
            p("a1", .action), p("s1", group: "文章"), p("s2"), p("s3", group: "PR"), p("s4", group: "文章"),
        ]
        let sections = PromptGroups.sections(of: prompts)
        #expect(sections.map { "\($0.type.rawValue):\($0.group)" } == ["snippet:常用", "snippet:文章", "snippet:PR", "action:常用"])
        #expect(sections.map(\.count) == [1, 2, 1, 1])
    }

    @Test func uncategorizedFirstThenCategoriesInFirstAppearanceOrder() {
        let prompts = [
            p("x1", group: "文章", category: "润色"), p("x2", group: "文章"),
            p("x3", group: "文章", category: "翻译"), p("x4", group: "文章", category: "润色"),
        ]
        let blocks = PromptGroups.sections(of: prompts)[0].blocks
        #expect(blocks.map(\.category) == [nil, "润色", "翻译"])
        #expect(blocks.map(\.ids) == [["x2"], ["x1", "x4"], ["x3"]])
    }

    @Test func declaredGroupOrderIsRespectedButEmptyGroupsAreOmitted() {
        let prompts = [p("s1", group: "B"), p("s2", group: "A")]
        let sections = PromptGroups.sections(of: prompts, declared: ["A", "空组"])
        #expect(sections.map(\.group) == ["A", "B"])
    }

    @Test func explicitDefaultGroupNameMergesWithNilGroup() {
        let sections = PromptGroups.sections(of: [p("s1", group: "常用"), p("s2")])
        #expect(sections.count == 1)
        #expect(sections[0].blocks.flatMap(\.ids) == ["s1", "s2"])
    }
}
