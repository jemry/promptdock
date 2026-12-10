import Foundation

extension PromptLibrary {
    /// 示例配置中的「加入日程」动作（`Resources/prompts.example.yaml` 的 `add-schedule`，有测试保证两处一致）。
    public static func defaultScheduleAction(id: String) -> Prompt {
        Prompt(
            id: id, title: "加入日程", type: .action,
            keywords: ["日程", "待办", "提醒", "calendar", "todo"],
            content: "把下面的内容整理成一条日程或待办：\n",
            output: .schedule
        )
    }

    /// 没有任何日程动作时追加「加入日程」，返回新配置与条目 id；已有日程动作返回 nil（spec 9.9）。
    /// 示例配置只在首次启动复制，老配置没有这一条，由用户在菜单或设置页确认后添加，不自动迁移。
    public func addingDefaultScheduleAction() -> (library: PromptLibrary, id: String)? {
        guard !prompts.contains(where: { $0.type == .action && $0.output == .schedule }) else { return nil }
        let existing = Set(prompts.map(\.id))
        var id = "add-schedule"
        var suffix = 2
        while existing.contains(id) {
            id = "add-schedule-\(suffix)"
            suffix += 1
        }
        var updated = self
        updated.prompts.append(Self.defaultScheduleAction(id: id))
        return (updated, id)
    }
}
