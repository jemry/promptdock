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
}
