import Foundation

/// 提示词的分组与分类（spec 6.2 / 8.1，2026-12-03）。
/// 纯函数：组与分类的排列都按配置文件中的首现顺序，保证面板顺序稳定。
public enum PromptGroups {
    /// 无 `group` 条目归属的默认组（面板第一个 tab）。
    public static let defaultName = "常用"
    /// 收藏 tab 名（spec 8.1，2026-12-03）：当前 type 下有收藏时置于 tab 列表最前，跨分组混合显示。
    public static let favoritesName = "收藏"
    public static let commandsGroupName = "终端命令"
    public static let credentialsGroupName = "服务器与凭据"

    /// 顶部 tab 列表：有收藏时收藏 tab 打头；默认组次之，声明分组按声明顺序，派生分组按首现顺序追加（去重）。
    /// 收藏 tab 只在收藏的 id 命中当前条目集时出现。
    /// - Parameter declared: 「新增分组」Tab 创建的空分组（`DeclaredGroupsStore`），
    ///   使尚无条目的分组也能显示为 tab（2026-12-03）。
    public static func tabs(of prompts: [Prompt], favorites: Set<String> = [],
                            declared: [String] = []) -> [String] {
        var tabs: [String] = []
        if !favorites.isEmpty, prompts.contains(where: { favorites.contains($0.id) }) {
            tabs.append(favoritesName)
        }
        tabs.append(defaultName)
        for group in declared where group != defaultName && group != favoritesName {
            if !tabs.contains(group) { tabs.append(group) }
        }
        for p in prompts {
            if let group = p.group, group != defaultName, !tabs.contains(group) {
                tabs.append(group)
            }
        }
        return tabs
    }

    /// 可选分组（设置页下拉，2026-12-04）：与 tab 同序，但去掉「常用」与「收藏」两个保留项。
    public static func groupOptions(of prompts: [Prompt], declared: [String] = []) -> [String] {
        tabs(of: prompts, declared: declared).filter { $0 != defaultName && $0 != favoritesName }
    }

    /// 组内分类（首现顺序，去重）；默认组与收藏 tab 不参与分类，恒为空数组。
    /// - Parameter declared: 该组「新增分组」Tab 声明的空分类（`DeclaredCategoriesStore`），
    ///   排在派生分类之前，使 0 条分类也显示（2026-12-03）。
    public static func categories(of prompts: [Prompt], group: String,
                                  declared: [String] = []) -> [String] {
        guard group != defaultName, group != favoritesName else { return [] }
        var result: [String] = []
        for category in declared where !result.contains(category) {
            result.append(category)
        }
        for p in prompts where p.group == group {
            if let category = p.category, !result.contains(category) {
                result.append(category)
            }
        }
        return result
    }

    /// 按组 + 分类过滤；`category` 为 nil 表示该组全部。
    public static func filter(_ prompts: [Prompt], group: String, category: String?) -> [Prompt] {
        prompts.filter { p in
            (p.group ?? defaultName) == group && (category == nil || p.category == category)
        }
    }

    /// 收藏过滤：保留 id 命中的条目，保持原有顺序（排序交给 Matcher）。
    public static func filterFavorites(_ prompts: [Prompt], ids: Set<String>) -> [Prompt] {
        prompts.filter { ids.contains($0.id) }
    }
}
