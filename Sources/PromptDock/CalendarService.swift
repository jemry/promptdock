import AppKit
import EventKit
import PromptDockCore

/// 确认卡「日历 / 清单」下拉的一项。
struct ScheduleCalendarOption: Hashable {
    var id: String
    var title: String
    var color: NSColor?
}

/// 写入成功的日程/待办：撤销时按 id 删除。
struct SavedSchedule: Equatable {
    var id: String
    var kind: ScheduleKind
    var calendarTitle: String
}

/// 系统日历 / 提醒事项读写（spec 9.9）。日程与提醒都申请完整访问：只写权限列不出日历、也无法撤销。
@MainActor
final class CalendarService {
    enum Access { case granted, denied, notDetermined }

    /// 授权后需要新建：授权前创建的 store 读不到日历列表。
    private var store = EKEventStore()

    private static func entity(_ kind: ScheduleKind) -> EKEntityType {
        kind == .event ? .event : .reminder
    }

    func access(for kind: ScheduleKind) -> Access {
        switch EKEventStore.authorizationStatus(for: Self.entity(kind)) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// 弹系统授权框。用回调版本包一层：async 版本会把非 Sendable 的 store 跨隔离域传递。
    func requestAccess(for kind: ScheduleKind) async -> Bool {
        let store = self.store
        let granted: Bool = await withCheckedContinuation { continuation in
            let done: EKEventStoreRequestAccessCompletionHandler = { granted, error in
                if let error { Log.error("申请\(kind == .event ? "日历" : "提醒事项")权限失败：\(error.localizedDescription)") }
                continuation.resume(returning: granted)
            }
            if kind == .event { store.requestFullAccessToEvents(completion: done) }
            else { store.requestFullAccessToReminders(completion: done) }
        }
        if granted { self.store = EKEventStore() }
        Log.info("\(kind == .event ? "日历" : "提醒事项")权限：\(granted ? "已授权" : "被拒绝")")
        return granted
    }

    /// 可写的日历（日程）或清单（待办）；未授权时为空。同名的追加账户名区分。
    func options(for kind: ScheduleKind) -> [ScheduleCalendarOption] {
        guard access(for: kind) == .granted else { return [] }
        let calendars = store.calendars(for: Self.entity(kind)).filter(\.allowsContentModifications)
        let counts = Dictionary(grouping: calendars, by: \.title).mapValues(\.count)
        return calendars
            .sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
            .map { c in
                let title = (counts[c.title] ?? 0) > 1 ? "\(c.title)（\(c.source.title)）" : c.title
                return ScheduleCalendarOption(id: c.calendarIdentifier, title: title, color: NSColor(cgColor: c.cgColor))
            }
    }

    /// 配置的默认日历名对应的 id；找不到或未配置时 nil（= 系统默认）。
    func calendarID(named name: String?, for kind: ScheduleKind) -> String? {
        guard let name, access(for: kind) == .granted else { return nil }
        return store.calendars(for: Self.entity(kind))
            .first { $0.title == name && $0.allowsContentModifications }?.calendarIdentifier
    }

    func defaultCalendarTitle(for kind: ScheduleKind) -> String? {
        guard access(for: kind) == .granted else { return nil }
        return (kind == .event ? store.defaultCalendarForNewEvents : store.defaultCalendarForNewReminders())?.title
    }

    /// 写入。calendarID 为 nil 用系统默认；alertMinutes 只对日程生效（noAlert = 不提醒）。
    func save(_ draft: ScheduleDraft, calendarID: String?, alertMinutes: Int) throws -> SavedSchedule {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw LLMError("标题不能为空") }
        let chosen = calendarID.flatMap { store.calendar(withIdentifier: $0) }

        switch draft.kind {
        case .event:
            guard let start = draft.start, let end = draft.end else { throw LLMError("日程缺少时间") }
            guard let calendar = chosen ?? store.defaultCalendarForNewEvents else {
                throw LLMError("没有可写入的日历：请先在「日历」应用里添加一个日历")
            }
            let event = EKEvent(eventStore: store)
            event.title = title
            event.calendar = calendar
            event.isAllDay = draft.allDay
            event.startDate = start
            // 草稿里全天的 end 是次日零点（不含），EventKit 的全天结束日是包含在内的
            event.endDate = draft.allDay ? end.addingTimeInterval(-1) : end
            event.location = draft.location
            event.notes = draft.notes
            if alertMinutes >= 0 { event.addAlarm(EKAlarm(relativeOffset: -TimeInterval(alertMinutes * 60))) }
            try store.save(event, span: .thisEvent, commit: true)
            return SavedSchedule(id: event.eventIdentifier, kind: .event, calendarTitle: calendar.title)
        case .reminder:
            guard let list = chosen ?? store.defaultCalendarForNewReminders() else {
                throw LLMError("没有可写入的提醒事项清单：请先在「提醒事项」应用里新建一个清单")
            }
            let reminder = EKReminder(eventStore: store)
            reminder.title = title
            reminder.calendar = list
            reminder.notes = [draft.location.map { "地点：\($0)" }, draft.notes].compactMap { $0 }.joined(separator: "\n").nilIfEmpty
            if let due = draft.due {
                let units: Set<Calendar.Component> = draft.dueHasTime
                    ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
                var components = Calendar.current.dateComponents(units, from: due)
                components.calendar = Calendar.current
                if draft.dueHasTime {
                    components.timeZone = Calendar.current.timeZone
                    reminder.addAlarm(EKAlarm(absoluteDate: due))   // 有具体时间才在截止时刻提醒
                }
                reminder.dueDateComponents = components
            }
            try store.save(reminder, commit: true)
            return SavedSchedule(id: reminder.calendarItemIdentifier, kind: .reminder, calendarTitle: list.title)
        }
    }

    /// 撤销刚写入的一条。
    func remove(_ saved: SavedSchedule) throws {
        switch saved.kind {
        case .event:
            guard let event = store.event(withIdentifier: saved.id) else { throw LLMError("日程已不存在，可能已被删除") }
            try store.remove(event, span: .thisEvent, commit: true)
        case .reminder:
            guard let reminder = store.calendarItem(withIdentifier: saved.id) as? EKReminder else {
                throw LLMError("待办已不存在，可能已被删除")
            }
            try store.remove(reminder, commit: true)
        }
    }

    /// 打开「日历」或「提醒事项」应用。
    static func openApp(for kind: ScheduleKind) {
        let bundleID = kind == .event ? "com.apple.iCal" : "com.apple.reminders"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// 系统设置的隐私页。
    static func openPrivacySettings(for kind: ScheduleKind) {
        let anchor = kind == .event ? "Privacy_Calendars" : "Privacy_Reminders"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
