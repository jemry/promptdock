import Foundation

/// 提示词时间戳的规范解析、格式化与相对展示（spec 9.11）。
/// 统一截断到整秒精度，确保 ISO-8601 写回 YAML 后与内存中 `Date` 往返完全相等。
public enum PromptTimestamp {
    public static func now() -> Date {
        truncateToSecond(Date())
    }

    public static func truncateToSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    /// 格式化为 UTC ISO-8601 秒级字符串（如 `2026-12-25T06:55:58Z`）。
    public static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: truncateToSecond(date))
    }

    /// 解析 YAML 标量（Yams 会把未加引号的 ISO 时间解析成 `Date`，加引号的解析成 `String`）。
    public static func parse(_ value: Any?) -> Date? {
        if let date = value as? Date {
            return truncateToSecond(date)
        }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return truncateToSecond(d) }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return truncateToSecond(d) }

        let localFormats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        for fmt in localFormats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return truncateToSecond(d) }
        }
        return nil
    }

    /// 列表副标题用的短时间文案（如「刚刚」「5分钟前」「今天 14:02」「昨天」「12-25」「2025-12-25」）。
    public static func relativeLabel(for date: Date, relativeTo now: Date = Date(), calendar: Calendar = .current) -> String {
        let delta = now.timeIntervalSince(date)
        if delta >= -60 && delta < 60 { return "刚刚" }
        if delta >= 60 && delta < 3600 { return "\(Int(delta / 60))分钟前" }
        if delta >= 3600 && delta < 86400, calendar.isDate(date, inSameDayAs: now) {
            return formatLocal(date, "今天 HH:mm")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return formatLocal(date, "MM-dd")
        }
        return formatLocal(date, "yyyy-MM-dd")
    }

    /// 详情页顶部栏用的可读时间（如 `2026-12-25 14:55`）。
    public static func detailLabel(for date: Date) -> String {
        formatLocal(date, "yyyy-MM-dd HH:mm")
    }

    private static func formatLocal(_ date: Date, _ format: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = format
        return df.string(from: date)
    }
}

/// 设置页提示词管理：类型筛选。
public enum PromptTypeFilter: String, Sendable, Equatable, CaseIterable {
    case all
    case snippet
    case action
}

/// 设置页提示词管理：分组 vs 不分组（平铺）视图。
public enum PromptLayoutMode: String, Sendable, Equatable, CaseIterable {
    case grouped
    case flat
}

/// 设置页提示词管理：排序方式。
public enum PromptSortOrder: String, Sendable, Equatable, CaseIterable {
    /// 与配置文件及悬浮面板一致的手动顺序（仅此模式下支持拖拽 / ↑↓ 调序）。
    case manual
    /// 按创建时间倒序（最新添加在前；无时间戳的老条目排后，保持原序）。
    case createdDesc
    /// 按最后修改时间倒序（最近修改在前；无时间戳的老条目排后，保持原序）。
    case updatedDesc
    /// 按标题升序。
    case titleAsc

    public var shortLabel: String {
        switch self {
        case .manual: return "手动序"
        case .createdDesc: return "最新添加"
        case .updatedDesc: return "最近修改"
        case .titleAsc: return "按标题"
        }
    }
}

/// 设置页「提示词与动作」管理视图的纯逻辑筛选、排序与时间戳维护（spec 9.11）。
public enum PromptManagementEngine {

    /// 组合筛选：类型、可选单一分组、仅看新导入、关键词搜索。
    public static func filter<T>(
        _ items: [T],
        type: PromptTypeFilter,
        group: String?,
        recentOnly: Bool,
        recentIDs: Set<String>,
        query: String,
        asPrompt: (T) -> Prompt
    ) -> [T] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return items.filter { item in
            let p = asPrompt(item)
            switch type {
            case .all: break
            case .snippet: guard p.type == .snippet else { return false }
            case .action: guard p.type == .action else { return false }
            }
            if let group {
                let effective = p.group ?? PromptGroups.defaultName
                guard effective == group else { return false }
            }
            if recentOnly {
                guard recentIDs.contains(p.id) else { return false }
            }
            if !q.isEmpty {
                let haystack: [String] = [
                    p.title, p.id, p.keywords.joined(separator: " "),
                    p.tags.joined(separator: " "), p.group ?? PromptGroups.defaultName, p.category ?? "",
                ]
                guard haystack.contains(where: { $0.lowercased().contains(q) }) else { return false }
            }
            return true
        }
    }

    /// 稳定排序：时间排序时有时间戳的条目按倒序排前，无时间戳的历史条目按原始相对顺序排后。
    public static func sort<T>(
        _ items: [T],
        by order: PromptSortOrder,
        asPrompt: (T) -> Prompt
    ) -> [T] {
        switch order {
        case .manual:
            return items
        case .createdDesc:
            return stableTimestampSort(items, timestamp: { $0.createdAt ?? $0.updatedAt }, asPrompt: asPrompt)
        case .updatedDesc:
            return stableTimestampSort(items, timestamp: { $0.updatedAt ?? $0.createdAt }, asPrompt: asPrompt)
        case .titleAsc:
            return items.enumerated().sorted { lhs, rhs in
                let lt = asPrompt(lhs.element).title
                let rt = asPrompt(rhs.element).title
                let cmp = lt.localizedStandardCompare(rt)
                return cmp == .orderedSame ? lhs.offset < rhs.offset : cmp == .orderedAscending
            }.map(\.element)
        }
    }

    private static func stableTimestampSort<T>(
        _ items: [T],
        timestamp: (Prompt) -> Date?,
        asPrompt: (T) -> Prompt
    ) -> [T] {
        items.enumerated().sorted { lhs, rhs in
            let ld = timestamp(asPrompt(lhs.element))
            let rd = timestamp(asPrompt(rhs.element))
            switch (ld, rd) {
            case let (a?, b?):
                return a == b ? lhs.offset < rhs.offset : a > b
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// 设置页统一保存时维护时间戳：
    /// - 新增条目（base 中不存在）补齐 `createdAt` 与 `updatedAt`；
    /// - 实质内容有变化的条目刷新 `updatedAt`（不改动 `createdAt`）；
    /// - 未改动的条目（即使只是整体拖拽调序）原样保留，不制造多余的 YAML diff。
    public static func stampTimestampsOnSave(
        base: [Prompt],
        target: [Prompt],
        now: Date = PromptTimestamp.now()
    ) -> [Prompt] {
        let baseByID = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
        let stamp = PromptTimestamp.truncateToSecond(now)
        return target.map { item in
            var copy = item
            guard let old = baseByID[item.id] else {
                if copy.createdAt == nil { copy.createdAt = stamp }
                if copy.updatedAt == nil { copy.updatedAt = stamp }
                return copy
            }
            if hasSemanticChange(from: old, to: copy) {
                copy.updatedAt = stamp
            }
            return copy
        }
    }

    private static func hasSemanticChange(from old: Prompt, to new: Prompt) -> Bool {
        old.title != new.title
            || old.type != new.type
            || old.keywords != new.keywords
            || old.tags != new.tags
            || old.group != new.group
            || old.category != new.category
            || old.content != new.content
            || old.provider != new.provider
            || old.model != new.model
            || old.system != new.system
            || old.output != new.output
            || old.script != new.script
    }
}
