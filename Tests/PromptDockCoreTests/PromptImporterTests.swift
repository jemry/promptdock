import Foundation
import Testing
@testable import PromptDockCore

@Suite struct RecentImportsStoreTests {

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("promptdock-recent-imports-\(UUID().uuidString)")
            .appendingPathComponent("recent_imports.json")
    }

    @Test func 不存在或损坏的文件按空处理() throws {
        let url = tempFile()
        #expect(RecentImportsStore(fileURL: url).ids.isEmpty)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: url)
        #expect(RecentImportsStore(fileURL: url).ids.isEmpty)
    }

    @Test func 新增移除与清空跨重启持久化() throws {
        let url = tempFile()
        let store = RecentImportsStore(fileURL: url)
        try store.add(["a", "b", " ", "a"])
        #expect(store.ids == ["a", "b"])
        #expect(store.contains("a"))

        let reopened = RecentImportsStore(fileURL: url)
        #expect(reopened.ids == ["a", "b"])

        try reopened.remove(["a"])
        #expect(RecentImportsStore(fileURL: url).ids == ["b"])

        try reopened.clear()
        #expect(RecentImportsStore(fileURL: url).ids.isEmpty)
    }
}

@Suite struct PromptImportChunkerTests {

    @Test func 空白返回空数组() {
        #expect(PromptImportChunker.chunk("  \n\t  ").isEmpty)
    }

    @Test func 短文不分块() {
        let text = "1. 思考伙伴\n«不要立即回答我的问题。»"
        #expect(PromptImportChunker.chunk(text) == [text])
    }

    @Test func 长编号列表按条边界切分不截断单条() {
        let items = (1...10).map { i in
            "\(i). 条目\(i)\n«这是第 \(i) 条提示词的正文内容，包含若干描述文字用于撑开长度。»"
        }
        let full = items.joined(separator: "\n")
        let chunks = PromptImportChunker.chunk(full, maxChars: 220)
        #expect(chunks.count >= 2)
        // 每块都应以完整条目结束（包含闭合引号 »）
        for chunk in chunks {
            #expect(chunk.hasSuffix("»"))
        }
        // 所有条目都在分块结果中保留
        let merged = chunks.joined(separator: "\n")
        for i in 1...10 {
            #expect(merged.contains("\(i). 条目\(i)"))
        }
    }

    @Test func Markdown标题与分割线安全切分() {
        let text = """
        ## 第一组
        \(String(repeating: "甲", count: 160))
        ---
        ## 第二组
        \(String(repeating: "乙", count: 160))
        """
        let chunks = PromptImportChunker.chunk(text, maxChars: 220)
        #expect(chunks.count == 2)
        #expect(chunks[0].contains("第一组"))
        #expect(chunks[1].contains("第二组"))
    }
}

@Suite struct PromptImportDiffTests {

    @Test func 剥离外层引号与代码块且不误伤并列引号() {
        #expect(PromptImportDiff.stripOuterDecorations("«不要立即回答。»") == "不要立即回答。")
        #expect(PromptImportDiff.stripOuterDecorations("“我要给你一个想法。”") == "我要给你一个想法。")
        #expect(PromptImportDiff.stripOuterDecorations("```text\n“内部正文”\n```") == "内部正文")
        // 两段并列引号不应剥成一段
        #expect(PromptImportDiff.stripOuterDecorations("“选项A”和“选项B”") == "“选项A”和“选项B”")
    }

    @Test func 原样提取判定为exact() {
        let source = "1. 思考伙伴\n«不要立即回答我的问题。首先，识别我真正想要解决的问题。»"
        let analysis = PromptImportDiff.analyze(
            original: "«不要立即回答我的问题。首先，识别我真正想要解决的问题。»",
            cleaned: "不要立即回答我的问题。首先，识别我真正想要解决的问题。",
            sourceText: source
        )
        #expect(analysis.level == .exact)
        #expect(analysis.sourceAnchored)
        #expect(analysis.segments.allSatisfy { $0.kind == .equal })
    }

    @Test func 仅换占位符与追加selection判定为placeholderOnly() {
        let original = "我在[选项A]和[选项B]之间犹豫不决。"
        let cleaned = "我在{{选项A}}和{{选项B}}之间犹豫不决。"
        let a1 = PromptImportDiff.analyze(original: original, cleaned: cleaned, sourceText: original)
        #expect(a1.level == .placeholderOnly)
        #expect(a1.sourceAnchored)
        // 验证片段可精确还原原文与新文
        let reconstructedOld = a1.segments.filter { $0.kind != .insert }.map(\.text).joined()
        let reconstructedNew = a1.segments.filter { $0.kind != .delete }.map(\.text).joined()
        #expect(reconstructedOld == original)
        #expect(reconstructedNew == cleaned)

        let origAction = "我要给你一个想法。找出它的5个最大弱点。"
        let cleanAction = "我要给你一个想法。找出它的5个最大弱点。\n\n{selection}"
        let a2 = PromptImportDiff.analyze(original: origAction, cleaned: cleanAction, sourceText: origAction)
        #expect(a2.level == .placeholderOnly)
    }

    @Test func 文字微调诚实判定为modified且生成可读Diff() {
        let original = "我将给你[文章、书籍、转录或文档]。不要仅仅满足于总结它。"
        let cleaned = "我将给你以下内容。不要仅仅满足于总结它。\n\n{selection}"
        let analysis = PromptImportDiff.analyze(original: original, cleaned: cleaned, sourceText: original)
        #expect(analysis.level == .modified)
        #expect(analysis.sourceAnchored)
        #expect(analysis.segments.contains { $0.kind == .delete && $0.text == "[文章、书籍、转录或文档]" })
        #expect(analysis.segments.contains { $0.kind == .insert && $0.text == "以下内容" })
        let reconstructedOld = analysis.segments.filter { $0.kind != .insert }.map(\.text).joined()
        let reconstructedNew = analysis.segments.filter { $0.kind != .delete }.map(\.text).joined()
        #expect(reconstructedOld == original)
        #expect(reconstructedNew == cleaned)
    }

    @Test func 编造的原始摘录标记为未锚定() {
        let analysis = PromptImportDiff.analyze(
            original: "这是一段原文里根本不存在的文字",
            cleaned: "这是一段原文里根本不存在的文字",
            sourceText: "1. 思考伙伴\n«不要立即回答我的问题。»"
        )
        #expect(!analysis.sourceAnchored)
    }
}

@Suite struct PromptDuplicateDetectorTests {

    private let existing = [
        Prompt(id: "critic", title: "毫不留情的批评者", content: "我要给你一个想法。你的任务不是认同我。找出它的5个最大弱点，质疑我的假设。"),
        Prompt(id: "translate", title: "翻译成英文", type: .action, content: "把下面的文字翻译成自然的英文：\n{selection}"),
    ]

    @Test func 标题相同命中重复() {
        let match = PromptDuplicateDetector.findSimilar(title: "毫不留情的批评者", content: "其他内容", in: existing)
        #expect(match?.id == "critic")
        #expect(match?.score == 1.0)
    }

    @Test func 正文高相似度命中重复() {
        let match = PromptDuplicateDetector.findSimilar(
            title: "想法批评家",
            content: "我要给你一个想法。你的任务不是认同我。找出它的5个最大弱点，质疑我的假设，并指出忽略的地方。",
            in: existing
        )
        #expect(match?.id == "critic")
        #expect((match?.score ?? 0) >= 0.65)
    }

    @Test func 不相关条目不误报() {
        let match = PromptDuplicateDetector.findSimilar(
            title: "学习加速器",
            content: "我想要尽可能高效地掌握{{技能}}。为我构建学习系统。",
            in: existing
        )
        #expect(match == nil)
    }
}

@Suite struct PromptImportServiceTests {

    @Test func 构造提示词只附带分类树不泄露已有正文() {
        let (system, user) = PromptImportService.buildPrompts(
            text: "1. 思考伙伴\n«不要立即回答我的问题。»",
            existingGroups: ["写作", "研发"],
            existingCategories: ["写作": ["周报", "润色"], "研发": ["排查"]]
        )
        #expect(system.contains("写作：周报、润色"))
        #expect(system.contains("研发：排查"))
        #expect(system.contains("严格保持原文"))
        #expect(system.contains("积极识别划词动作"))
        #expect(user.contains("思考伙伴"))
    }

    @Test func 解析带思考泄漏与代码块的模型返回() throws {
        let article = """
        1. 思考伙伴
        «不要立即回答我的问题。首先，识别我真正想要解决的问题。»
        2. 毫不留情的批评者
        “我要给你一个想法。你的任务不是认同我。找出它的5个最大弱点。”
        """
        let raw = """
        我先分析一下……
        [{"title": "思考草稿"}]
        </think>
        ```json
        [
          {
            "title": "思考伙伴",
            "type": "snippet",
            "output": null,
            "action_reason": "",
            "keywords": ["思考", "提问", "think"],
            "group": "思考与决策",
            "category": "批判思考",
            "source_excerpt": "不要立即回答我的问题。首先，识别我真正想要解决的问题。",
            "content": "不要立即回答我的问题。首先，识别我真正想要解决的问题。"
          },
          {
            "title": "毫不留情的批评者",
            "type": "action",
            "output": "show",
            "action_reason": "适合选中一段想法后直接找出弱点与盲区",
            "keywords": ["批评", "弱点", "质疑"],
            "group": "收藏",
            "category": "不应该保留",
            "source_excerpt": "我要给你一个想法。你的任务不是认同我。找出它的5个最大弱点。",
            "content": "我要给你一个想法。你的任务不是认同我。找出它的5个最大弱点。\\n\\n{selection}"
          }
        ]
        ```
        """
        let existing = [Prompt(id: "old", title: "思考伙伴", content: "完全不同")]
        let drafts = try PromptImportService.parse(
            raw, sourceText: article, existingPrompts: existing,
            existingGroups: ["写作"], existingCategories: [:]
        )
        #expect(drafts.count == 2)

        // 第一条：命中重复标题默认不勾选、原样提取、新分组
        #expect(drafts[0].title == "思考伙伴")
        #expect(drafts[0].type == .snippet)
        #expect(drafts[0].diff.level == .exact)
        #expect(drafts[0].duplicateMatch?.id == "old")
        #expect(!drafts[0].selected)
        #expect(PromptImportService.isNewGroup(drafts[0].group, existingGroups: ["写作"]))

        // 第二条：积极识别为动作、保留名「收藏」已归为空并清空分类、仅追加 selection
        #expect(drafts[1].type == .action)
        #expect(drafts[1].aiSuggestedAction)
        #expect(drafts[1].output == .show)
        #expect(drafts[1].actionReason.contains("弱点"))
        #expect(drafts[1].group.isEmpty)
        #expect(drafts[1].category.isEmpty)
        #expect(drafts[1].diff.level == .placeholderOnly)
        #expect(drafts[1].selected)
    }

    @Test func 兼容包装对象与空结果报错() throws {
        let wrapped = #"{"prompts": [{"title": "测试", "content": "正文", "source_excerpt": "正文"}]}"#
        let drafts = try PromptImportService.parse(wrapped, sourceText: "正文", existingPrompts: [])
        #expect(drafts.count == 1)

        #expect(throws: PromptImportError.noPromptsFound) {
            try PromptImportService.parse("[]", sourceText: "纯水文", existingPrompts: [])
        }
        #expect(throws: PromptImportError.invalidResponse) {
            try PromptImportService.parse("抱歉无法处理", sourceText: "xxx", existingPrompts: [])
        }
    }

    @Test func 草稿类型切换与还原原文与批量落盘ID避重() throws {
        let orig = "我要给你一个想法。找出它的5个最大弱点。"
        var draft = PromptImportDraft(
            title: "批评者",
            type: .action,
            aiSuggestedAction: true,
            actionReason: "可划词运行",
            output: .show,
            keywords: "批评, 弱点",
            group: "思考",
            category: "批判",
            content: orig + "\n\n{selection}",
            sourceExcerpt: orig,
            diff: PromptImportDiff.analyze(original: orig, cleaned: orig + "\n\n{selection}", sourceText: orig)
        )

        // 用户选择不是动作 -> 切回 snippet，自动去掉末尾 {selection}，Diff 回到 exact
        draft.switchType(to: .snippet, sourceText: orig)
        #expect(draft.type == .snippet)
        #expect(draft.output == nil)
        #expect(draft.content == orig)
        #expect(draft.diff.level == .exact)

        // 再切回 action -> 自动补 {selection} 和默认 show
        draft.switchType(to: .action, sourceText: orig)
        #expect(draft.type == .action)
        #expect(draft.output == .show)
        #expect(draft.content.hasSuffix("{selection}"))

        // 修改内容后一键还原原文
        draft.content = "乱改一通"
        draft.refreshDiff(sourceText: orig)
        #expect(draft.diff.level == .modified)
        draft.restoreOriginal(sourceText: orig)
        #expect(draft.content == orig)
        #expect(draft.diff.level == .exact)

        // 批量生成 Prompt：跳过未勾选，同批自动避重 ID
        var d2 = draft
        d2.id = UUID()
        var d3 = draft
        d3.id = UUID()
        d3.selected = false
        let prompts = try PromptImportService.buildPromptsToImport(from: [draft, d2, d3], existingIDs: ["prompt"])
        #expect(prompts.count == 2)
        #expect(prompts[0].id != prompts[1].id)
        #expect(prompts[0].id != "prompt")
        #expect(prompts[0].group == "思考")
        #expect(prompts[0].category == "批判")
    }
}

@Suite struct DefaultSavePromptActionTests {

    @Test func 默认存为提示词动作与示例配置一致且可往返() throws {
        let library = PromptLibrary(prompts: [Prompt(id: "translate", title: "翻译", type: .action, content: "{selection}")])
        let (updated, id) = try #require(library.addingDefaultSavePromptAction())
        #expect(id == "save-as-prompt")
        let added = try #require(updated.prompts.last)
        #expect(added.type == .action && added.output == .savePrompt && added.title == "存为提示词")
        #expect(updated.prompts.count == 2)

        let exampleURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/prompts.example.yaml")
        let example = try PromptLibraryParser.parse(String(contentsOf: exampleURL, encoding: .utf8)).library
        let fromExample = try #require(example.prompts.first { $0.id == "save-as-prompt" })
        #expect(added == fromExample)

        // ConfigWriter 往返测试
        let original = "version: 1\nprompts: []\n"
        let base = try PromptLibraryParser.parse(original).library
        var target = base
        target.prompts = [added]
        let written = try ConfigWriter.update(original, from: base, to: target)
        #expect(written.contains("output: save_prompt"))
        #expect(try PromptLibraryParser.parse(written).library == target)
    }

    @Test func 已有存为提示词动作时不再追加且ID冲突自动加后缀() throws {
        let hasOne = PromptLibrary(prompts: [
            Prompt(id: "my-save", title: "收进库", type: .action, content: "x", output: .savePrompt),
        ])
        #expect(hasOne.addingDefaultSavePromptAction() == nil)

        let idTaken = PromptLibrary(prompts: [
            Prompt(id: "save-as-prompt", title: "别的东西", content: "x"),
        ])
        let (_, id) = try #require(idTaken.addingDefaultSavePromptAction())
        #expect(id == "save-as-prompt-2")
    }

    @Test func 简短指令直接兜底为单条原样草稿且提示词明确要求保留短指令() throws {
        let (system, user) = PromptImportService.buildPrompts(
            text: "更新源端代码", existingGroups: [], existingCategories: [:]
        )
        #expect(system.contains("绝不丢弃短指令"))
        #expect(user.contains("不要返回空数组"))

        let draft = try #require(PromptImportService.makeDirectDraft(from: "“更新源端代码”", existingPrompts: []))
        #expect(draft.title == "更新源端代码")
        #expect(draft.content == "更新源端代码")
        #expect(draft.type == .snippet)
        #expect(draft.diff.level == .exact)
        #expect(draft.selected)
        #expect(PromptImportService.makeDirectDraft(from: "  \n ", existingPrompts: []) == nil)

        // 启发式多条提示检测：短句不误报，多条带引号/标题能识别
        #expect(!PromptImportChunker.looksLikeMultiplePrompts("更新源端代码"))
        #expect(PromptImportChunker.looksLikeMultiplePrompts("1. 思考伙伴\n«不要立即回答。»\n2. 批评者\n“找出弱点。”"))
        #expect(PromptImportChunker.looksLikeMultiplePrompts("## 提示词A\n内容足够长的一段文字说明\n## 提示词B\n另一段文字内容说明"))
    }
}
