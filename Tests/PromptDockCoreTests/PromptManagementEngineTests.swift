import Foundation
import Testing
@testable import PromptDockCore

@Suite struct PromptTimestampConfigTests {

    @Test func 解析加引号与未加引号的ISO时间戳并往返一致() throws {
        let yaml = """
        version: 1
        prompts:
          - id: a
            title: 标题A
            content: 正文A
            created_at: "2026-12-25T06:55:58Z"
            updated_at: 2026-12-25T07:10:00Z
          - id: b
            title: 历史老条目
            content: 正文B
        """
        let parsed = try PromptLibraryParser.parse(yaml)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.library.prompts.count == 2)
        let a = parsed.library.prompts[0]
        let b = parsed.library.prompts[1]
        #expect(a.createdAt != nil)
        #expect(a.updatedAt != nil)
        #expect(PromptTimestamp.formatISO8601(a.createdAt!) == "2026-12-25T06:55:58Z")
        #expect(PromptTimestamp.formatISO8601(a.updatedAt!) == "2026-12-25T07:10:00Z")
        #expect(b.createdAt == nil)
        #expect(b.updatedAt == nil)

        // 写回再解析往返完全相等，且历史老条目不写出时间字段
        let original = "version: 1\nprompts: []\n"
        let base = try PromptLibraryParser.parse(original).library
        var target = base
        target.prompts = [a, b]
        let written = try ConfigWriter.update(original, from: base, to: target)
        #expect(written.contains(#"created_at: "2026-12-25T06:55:58Z""#))
        #expect(written.contains(#"updated_at: "2026-12-25T07:10:00Z""#))
        #expect(try PromptLibraryParser.parse(written).library == target)
    }

    @Test func 无效时间格式给警告并忽略() throws {
        let yaml = """
        version: 1
        prompts:
          - id: a
            title: 标题A
            content: 正文A
            created_at: not-a-date
        """
        let parsed = try PromptLibraryParser.parse(yaml)
        #expect(parsed.warnings.count == 1)
        #expect(parsed.library.prompts.first?.createdAt == nil)
    }

    @Test func PromptForm保留时间戳往返不丢失() throws {
        let t = PromptTimestamp.parse("2026-12-25T06:55:58Z")!
        let p = Prompt(id: "a", title: "A", content: "c", createdAt: t, updatedAt: t)
        let form = PromptForm(p)
        #expect(try form.validated(providers: []) == p)
    }
}

@Suite struct PromptManagementEngineTests {

    private let t1 = PromptTimestamp.parse("2026-12-20T08:00:00Z")!
    private let t2 = PromptTimestamp.parse("2026-12-24T08:00:00Z")!
    private let t3 = PromptTimestamp.parse("2026-12-25T08:00:00Z")!

    @Test func 按创建时间与修改时间倒序且无时间戳老条目排后() {
        let items = [
            Prompt(id: "old1", title: "老条目1", content: "c"),
            Prompt(id: "mid", title: "中条目", content: "c", createdAt: t1, updatedAt: t3),
            Prompt(id: "old2", title: "老条目2", content: "c"),
            Prompt(id: "newest", title: "新条目", content: "c", createdAt: t2, updatedAt: t2),
        ]

        let byCreated = PromptManagementEngine.sort(items, by: .createdDesc) { $0 }
        #expect(byCreated.map(\.id) == ["newest", "mid", "old1", "old2"])

        let byUpdated = PromptManagementEngine.sort(items, by: .updatedDesc) { $0 }
        #expect(byUpdated.map(\.id) == ["mid", "newest", "old1", "old2"])

        let manual = PromptManagementEngine.sort(items, by: .manual) { $0 }
        #expect(manual.map(\.id) == ["old1", "mid", "old2", "newest"])
    }

    @Test func 按标题升序稳定排序() {
        let items = [
            Prompt(id: "c", title: "Charlie", content: "c"),
            Prompt(id: "a", title: "Alpha", content: "c"),
            Prompt(id: "b", title: "Bravo", content: "c"),
        ]
        let sorted = PromptManagementEngine.sort(items, by: .titleAsc) { $0 }
        #expect(sorted.map(\.id) == ["a", "b", "c"])
    }

    @Test func 组合筛选类型分组新导入与关键词() {
        let items = [
            Prompt(id: "p1", title: "思考伙伴", type: .snippet, group: "思考", content: "c"),
            Prompt(id: "a1", title: "知识提取器", type: .action, group: "思考", content: "c"),
            Prompt(id: "p2", title: "周报模板", type: .snippet, group: nil, content: "c"),
        ]

        let actionsOnly = PromptManagementEngine.filter(
            items, type: .action, group: nil, recentOnly: false, recentIDs: [], query: ""
        ) { $0 }
        #expect(actionsOnly.map(\.id) == ["a1"])

        let defaultGroupOnly = PromptManagementEngine.filter(
            items, type: .all, group: PromptGroups.defaultName, recentOnly: false, recentIDs: [], query: ""
        ) { $0 }
        #expect(defaultGroupOnly.map(\.id) == ["p2"])

        let recentInGroup = PromptManagementEngine.filter(
            items, type: .all, group: "思考", recentOnly: true, recentIDs: ["a1", "p2"], query: ""
        ) { $0 }
        #expect(recentInGroup.map(\.id) == ["a1"])
    }

    @Test func 保存时仅给新增和实际修改的条目打时间戳() {
        let old1 = Prompt(id: "old1", title: "老1", content: "原内容")
        let old2 = Prompt(id: "old2", title: "老2", content: "原内容2", createdAt: t1, updatedAt: t1)

        // old1 改了内容；old2 仅换了顺序未改内容；new1 为新增
        let edited1 = Prompt(id: "old1", title: "老1", content: "改后内容")
        let new1 = Prompt(id: "new1", title: "新1", content: "新内容")
        let stamped = PromptManagementEngine.stampTimestampsOnSave(
            base: [old1, old2], target: [old2, edited1, new1], now: t3
        )
        #expect(stamped[0].updatedAt == t1) // old2 未改，保持原样
        #expect(stamped[1].createdAt == nil)
        #expect(stamped[1].updatedAt == t3) // old1 有修改，更新 updatedAt
        #expect(stamped[2].createdAt == t3)
        #expect(stamped[2].updatedAt == t3) // new1 新增，补齐两个时间
    }
}
