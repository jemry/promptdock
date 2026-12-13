import Foundation

/// 设置页提示词列表的一节：某类型下的一个分组（spec 9.7）。
public struct PromptSection: Sendable, Equatable {
    public struct Block: Sendable, Equatable {
        /// nil 表示未分类。
        public let category: String?
        public let ids: [String]
    }

    public let type: PromptType
    public let group: String
    public let blocks: [Block]
    public var count: Int { blocks.reduce(0) { $0 + $1.ids.count } }
}

extension PromptGroups {
    /// 按「提示词在前、划词动作在后」→ 分组 → 分类分节。分组顺序与面板 tab 一致（默认组最前，声明分组次之，
    /// 其余按首现）；没有条目的组不出现。组内未分类在前，分类按首现顺序；条目保持配置文件中的顺序。
    public static func sections(of prompts: [Prompt], declared: [String] = []) -> [PromptSection] {
        var result: [PromptSection] = []
        for type in [PromptType.snippet, .action] {
            let ofType = prompts.filter { $0.type == type }
            guard !ofType.isEmpty else { continue }
            let groupOrder = tabs(of: ofType, declared: type == .snippet ? declared : [])
            for group in groupOrder {
                let members = ofType.filter { ($0.group ?? defaultName) == group }
                guard !members.isEmpty else { continue }
                var categories: [String] = []
                for p in members {
                    if let c = p.category, !categories.contains(c) { categories.append(c) }
                }
                var blocks: [PromptSection.Block] = []
                let uncategorized = members.filter { $0.category == nil }.map(\.id)
                if !uncategorized.isEmpty { blocks.append(.init(category: nil, ids: uncategorized)) }
                for c in categories {
                    blocks.append(.init(category: c, ids: members.filter { $0.category == c }.map(\.id)))
                }
                result.append(PromptSection(type: type, group: group, blocks: blocks))
            }
        }
        return result
    }

    /// 将条目数组按设置页 `sections(of:)` 的视觉分节顺序（类型 → 分组 → 无分类优先、各分类首现序）对齐，
    /// 使设置页与悬浮面板在无搜索词时的展示顺序严格一致。
    public static func alignedWithSections(_ prompts: [Prompt], declared: [String] = []) -> [Prompt] {
        alignedBySectionOrder(prompts, declared: declared) { _, p in p }
    }

    /// 泛型分节顺序对齐（支持设置页未保存草稿中可能出现重复 form.id 的场景，内部按唯一槽位索引映射）。
    public static func alignedBySectionOrder<T>(
        _ items: [T],
        declared: [String] = [],
        asPrompt: (Int, T) -> Prompt
    ) -> [T] {
        guard items.count > 1 else { return items }
        let synthetic: [Prompt] = items.enumerated().map { idx, item in
            var p = asPrompt(idx, item)
            p.id = "__slot_\(idx)"
            return p
        }
        let orderedIDs = sections(of: synthetic, declared: declared)
            .flatMap(\.blocks)
            .flatMap(\.ids)
        var out: [T] = []
        out.reserveCapacity(items.count)
        var used = Set<Int>()
        for slotID in orderedIDs {
            if let raw = slotID.split(separator: "_").last, let idx = Int(raw),
               items.indices.contains(idx), used.insert(idx).inserted {
                out.append(items[idx])
            }
        }
        for idx in items.indices where !used.contains(idx) {
            out.append(items[idx])
        }
        return out
    }
}
