import Foundation

/// 分组/分类的批量管理操作（spec 8.1，2026-12-03）：面板右键菜单发起，
/// 一次应用到整个条目集后经 ConfigWriter 统一写盘。纯数据变换，无 IO。
public enum PromptBatchEdit: Equatable {
    /// 移入分组；`group` 传「常用」等价于 nil（归默认组）。
    case setGroup(id: String, group: String?)
    /// 设置分类；nil = 移出分类（保留分组）。
    case setCategory(id: String, category: String?)
    /// 右键「移动到」：组和分类一次落盘（归「常用」时分类强制清空）。
    case move(id: String, group: String?, category: String?)
    /// 整组重命名；改到已有组名 = 合并，改到「常用」= 并入默认组。
    case renameGroup(from: String, to: String)
    /// 组内分类重命名；改到已有分类名 = 合并。
    case renameCategory(group: String, from: String, to: String)
    /// 删除分组：成员移回默认组并清空分类。
    case deleteGroup(group: String)
    /// 删除分类：成员移入「全部」（保留分组）。
    case deleteCategory(group: String, category: String)

    /// 返回应用操作后的新条目列表（值拷贝，原列表不变）；id 不存在的操作整体无效果。
    public func apply(to prompts: [Prompt]) -> [Prompt] {
        var result = prompts
        switch self {
        case .setGroup(let id, let group):
            guard let index = result.firstIndex(where: { $0.id == id }) else { break }
            // 「常用」与「收藏」都是保留名：前者归默认组，后者不落盘
            result[index].group = normalizeGroup(group)
        case .setCategory(let id, let category):
            guard let index = result.firstIndex(where: { $0.id == id }) else { break }
            result[index].category = normalizeText(category)
        case .move(let id, let group, let category):
            guard let index = result.firstIndex(where: { $0.id == id }) else { break }
            let target = normalizeGroup(group)
            result[index].group = target
            // 「常用」组没有分类：归组为 nil 时分类一并清空
            result[index].category = target == nil ? nil : normalizeText(category)
        case .renameGroup(let from, let to):
            // 改到「收藏」是非法操作（invalidReason 已拦），这里兜底为无效果，避免整组被误并入默认组
            guard to.trimmingCharacters(in: .whitespaces) != PromptGroups.favoritesName else { break }
            let target = normalizeGroup(to)
            for index in result.indices where result[index].group == from {
                result[index].group = target
                // 并入「常用」时分类清空：默认组不显示分类，留着会成为看不见的残留数据
                if target == nil { result[index].category = nil }
            }
        case .renameCategory(let group, let from, let to):
            let target = normalizeText(to)
            for index in result.indices
            where result[index].group == group && result[index].category == from {
                result[index].category = target
            }
        case .deleteGroup(let group):
            for index in result.indices where result[index].group == group {
                result[index].group = nil
                result[index].category = nil
            }
        case .deleteCategory(let group, let category):
            for index in result.indices
            where result[index].group == group && result[index].category == category {
                result[index].category = nil
            }
        }
        return result
    }

    /// 操作参数不合法时返回给面板显示的原因，合法返回 nil。写盘前先校验，避免改了一半才失败。
    public var invalidReason: String? {
        func trimmed(_ s: String?) -> String? { s?.trimmingCharacters(in: .whitespaces) }
        switch self {
        case .setGroup(_, let group), .move(_, let group, _):
            if trimmed(group) == PromptGroups.favoritesName { return "「\(PromptGroups.favoritesName)」是保留名" }
        case .renameGroup(_, let to):
            let name = trimmed(to) ?? ""
            if name.isEmpty { return "分组名不能为空" }
            if name == PromptGroups.favoritesName { return "「\(PromptGroups.favoritesName)」是保留名" }
        case .renameCategory(_, _, let to):
            if (trimmed(to) ?? "").isEmpty { return "分类名不能为空" }
        case .setCategory, .deleteGroup, .deleteCategory:
            break
        }
        return nil
    }

    /// 「常用」是默认组的落盘形态（即无 group 字段）；「收藏」是收藏 tab 的保留名，不作为分组落盘。
    private func normalizeGroup(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == PromptGroups.defaultName { return nil }
        if trimmed == PromptGroups.favoritesName { return nil }
        return trimmed
    }

    private func normalizeText(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
