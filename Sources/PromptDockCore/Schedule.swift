import Foundation

/// 自然语言创建日程与待办（spec 9.9）：模型只负责把文字解析成草稿，写入前由用户在确认卡上确认。

public enum ScheduleKind: String, Sendable, Equatable {
    /// 系统「日历」中的日程。
    case event
    /// 系统「提醒事项」中的待办。
    case reminder
}

/// settings.schedule（spec 9.9）。
public struct ScheduleSettings: Sendable, Equatable {
    /// alert_minutes 取这个值表示不提醒。
    public static let noAlert = -1

    /// 默认写入的日历名；nil = 系统默认日历。
    public var calendar: String?
    /// 默认写入的提醒事项清单；nil = 系统默认清单。
    public var reminderList: String?
    /// 只给出开始时间时的默认时长（分钟）。
    public var defaultDurationMinutes = 60
    /// 日程默认提前提醒分钟数；0 = 准时，noAlert = 不提醒。
    public var alertMinutes = 15
    public init() {}
}

/// 解析出的日程/待办草稿。全天日程的 end 为结束日的次日零点（不含）。
public struct ScheduleDraft: Sendable, Equatable {
    public var kind: ScheduleKind
    public var title: String
    public var start: Date?
    public var end: Date?
    public var allDay: Bool
    public var due: Date?
    /// 待办截止是否带具体时刻；false 时只有日期。
    public var dueHasTime: Bool
    public var location: String?
    public var notes: String?

    public init(kind: ScheduleKind, title: String, start: Date? = nil, end: Date? = nil, allDay: Bool = false,
                due: Date? = nil, dueHasTime: Bool = false, location: String? = nil, notes: String? = nil) {
        self.kind = kind
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.due = due
        self.dueHasTime = dueHasTime
        self.location = location
        self.notes = notes
    }

    /// 确认卡上 ⇥ 切换日程/待办（spec 9.9）。
    public func toggled(calendar: Calendar, now: Date, defaultDurationMinutes: Int) -> ScheduleDraft {
        var d = self
        switch kind {
        case .event:
            d.kind = .reminder
            if let start {
                d.due = allDay ? calendar.startOfDay(for: start) : start
                d.dueHasTime = !allDay
            } else {
                d.due = nil
                d.dueHasTime = false
            }
        case .reminder:
            d.kind = .event
            let duration = TimeInterval(defaultDurationMinutes * 60)
            if let due, dueHasTime {
                d.start = due
                d.end = due.addingTimeInterval(duration)
                d.allDay = false
            } else if let due {
                let day = calendar.startOfDay(for: due)
                d.start = day
                d.end = calendar.date(byAdding: .day, value: 1, to: day)
                d.allDay = true
            } else {
                let next = Self.nextWholeHour(after: now, calendar: calendar)
                d.start = next
                d.end = next.addingTimeInterval(duration)
                d.allDay = false
            }
        }
        return d
    }

    // MARK: 确认卡编辑（spec 9.9）

    /// 改开始时间：保持原时长平移。
    public func withStart(_ date: Date) -> ScheduleDraft {
        var d = self
        let duration = (end ?? date).timeIntervalSince(start ?? date)
        d.start = date
        d.end = date.addingTimeInterval(max(duration, 0))
        return d
    }

    /// 改结束时间；全天日程传入的是包含在内的结束日。早于开始时按开始处理。
    public func withEnd(_ date: Date, calendar: Calendar) -> ScheduleDraft {
        var d = self
        guard let start else { return d }
        if allDay {
            let lastDay = max(calendar.startOfDay(for: date), calendar.startOfDay(for: start))
            d.end = calendar.date(byAdding: .day, value: 1, to: lastDay)
        } else {
            d.end = max(date, start)
        }
        return d
    }

    /// 全天开关：开 → 取整到天；关 → 当天 9:00 起默认时长。
    public func withAllDay(_ on: Bool, calendar: Calendar, defaultDurationMinutes: Int) -> ScheduleDraft {
        var d = self
        guard on != allDay, let start else { return d }
        let day = calendar.startOfDay(for: start)
        d.allDay = on
        if on {
            d.start = day
            d.end = calendar.date(byAdding: .day, value: 1, to: day)
        } else {
            let nine = calendar.date(byAdding: .hour, value: 9, to: day) ?? day
            d.start = nine
            d.end = nine.addingTimeInterval(TimeInterval(defaultDurationMinutes * 60))
        }
        return d
    }

    /// 待办「设定日期」开关：开 → 今天（不带时间）；关 → 无日期。
    public func withDue(_ on: Bool, calendar: Calendar, now: Date) -> ScheduleDraft {
        var d = self
        if on {
            if d.due == nil { d.due = calendar.startOfDay(for: now); d.dueHasTime = false }
        } else {
            d.due = nil
            d.dueHasTime = false
        }
        return d
    }

    /// 待办「指定时间」开关：开 → 当天 9:00；关 → 只保留日期。
    public func withDueTime(_ on: Bool, calendar: Calendar) -> ScheduleDraft {
        var d = self
        guard let due, on != dueHasTime else { return d }
        let day = calendar.startOfDay(for: due)
        d.due = on ? calendar.date(byAdding: .hour, value: 9, to: day) : day
        d.dueHasTime = on
        return d
    }

    static func nextWholeHour(after date: Date, calendar: Calendar) -> Date {
        let hourStart = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        return calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? date
    }
}

public struct ScheduleParseError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

// MARK: - 提示词

public enum SchedulePrompt {
    static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    /// 日期对照表天数（含今天）。
    static let tableDays = 14

    /// 组装请求：条目 content 作附加说明（占位符规则同 PromptRenderer），system 追加解析约束。
    public static func render(_ prompt: Prompt, selection: String, now: Date, calendar: Calendar) -> RenderedAction {
        var p = prompt
        p.output = .show            // 借用 PromptRenderer 组装 user，不要「只输出文本」约束
        p.system = nil
        let user = PromptRenderer.render(p, selection: selection).userMessage

        var systemParts: [String] = []
        if let s = prompt.system?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { systemParts.append(s) }
        systemParts.append(instruction(now: now, calendar: calendar))
        return RenderedAction(system: systemParts.joined(separator: "\n\n"), userMessage: user, output: .schedule)
    }

    static func instruction(now: Date, calendar: Calendar) -> String {
        let labels = ["（今天）", "（明天）", "（后天）"]
        var table: [String] = []
        for offset in 0..<tableDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { continue }
            let suffix = offset < labels.count ? labels[offset] : ""
            table.append("\(ymd(day, calendar)) \(weekday(day, calendar))\(suffix)")
        }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let clock = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return """
            你是日程助手，把用户给的内容解析成一条日程（event）或一条待办（reminder）。
            判断：有明确的开始时刻或时间段（开会、约见、航班、上课等）→ event；只有截止时间，或「记得/要/提醒我」做某事 → reminder。
            时间一律写本地时间、不带时区：有时刻写 yyyy-MM-ddTHH:mm，只有日期写 yyyy-MM-dd。
            相对日期（明天、周五、下周三）以下方「现在」为准，从日期表里查，不要自己推算星期。
            原文没有说时刻（如「周五前」「明天」）就只写日期，不要自己编时刻；只说「上午」按 10:00，「下午」按 15:00，「晚上」按 20:00；时刻一律换成 24 小时制。
            title 简短（不超过 20 字），去掉时间词；识别不到的字段填 null。
            只输出一个 JSON 对象，不要解释，不要代码块：
            {"kind":"event","title":"","start":"","end":null,"all_day":false,"due":null,"location":null,"notes":null}
            event 用 start/end/all_day，reminder 用 due。

            现在：\(ymd(now, calendar)) \(clock) \(weekday(now, calendar))（\(calendar.timeZone.identifier)）
            日期表：
            \(table.joined(separator: "\n"))
            """
    }

    static func ymd(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func weekday(_ date: Date, _ calendar: Calendar) -> String {
        weekdays[(calendar.component(.weekday, from: date) - 1) % 7]
    }
}

// MARK: - 解析

public enum ScheduleDraftParser {

    public static func parse(_ text: String, calendar: Calendar, defaultDurationMinutes: Int) throws(ScheduleParseError) -> ScheduleDraft {
        guard let dict = firstJSONObject(in: text) else {
            throw ScheduleParseError("模型返回的不是有效的日程数据，可以 ↩ 重试或换个说法")
        }

        guard let title = field(dict["title"]) else {
            throw ScheduleParseError("没能从内容中识别出事项")
        }
        let start = field(dict["start"]).flatMap { parseDate($0, calendar: calendar) }
        let kind = ScheduleKind(rawValue: field(dict["kind"]) ?? "") ?? (start != nil ? .event : .reminder)
        var draft = ScheduleDraft(kind: kind, title: title,
                                  location: field(dict["location"]), notes: field(dict["notes"]))

        switch kind {
        case .event:
            guard let start else {
                throw ScheduleParseError("没有识别出日程时间，可以 ⇥ 改成待办，或补充时间后重试")
            }
            let end = field(dict["end"]).flatMap { parseDate($0, calendar: calendar) }
            let allDay = bool(dict["all_day"]) || !start.hasTime
            draft.allDay = allDay
            if allDay {
                let day = calendar.startOfDay(for: start.date)
                draft.start = day
                // 全天的结束日包含在内：存为结束日次日零点
                let lastDay = end.map { calendar.startOfDay(for: $0.date) }.flatMap { $0 >= day ? $0 : nil } ?? day
                draft.end = calendar.date(byAdding: .day, value: 1, to: lastDay)
            } else {
                draft.start = start.date
                if let end, end.date > start.date {
                    draft.end = end.date
                } else {
                    draft.end = start.date.addingTimeInterval(TimeInterval(defaultDurationMinutes * 60))
                }
            }
        case .reminder:
            if let due = field(dict["due"]).flatMap({ parseDate($0, calendar: calendar) }) ?? start {
                draft.due = due.hasTime ? due.date : calendar.startOfDay(for: due.date)
                draft.dueHasTime = due.hasTime
            }
        }
        return draft
    }

    /// 取第一个能解析的 JSON 对象。思考内容泄漏时（qwen 会输出「JSON </think> JSON」）只看 </think> 之后；
    /// 按括号配对（跳过字符串里的括号）逐个尝试，前后的说明文字、代码块标记都忽略。
    static func firstJSONObject(in raw: String) -> [String: Any]? {
        var text = Substring(raw)
        if let end = raw.range(of: "</think>", options: .backwards) { text = raw[end.upperBound...] }
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard chars[i] == "{" else { i += 1; continue }
            var depth = 0, inString = false, escaped = false, j = i
            while j < chars.count {
                let c = chars[j]
                if inString {
                    if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                } else if c == "\"" {
                    inString = true
                } else if c == "{" {
                    depth += 1
                } else if c == "}" {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }
            guard j < chars.count else { return nil }
            if let data = String(chars[i...j]).data(using: .utf8),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return dict
            }
            i += 1
        }
        return nil
    }

    struct ParsedDate { var date: Date; var hasTime: Bool }

    private static let pattern = try! NSRegularExpression(pattern:
        #"^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?$"#)

    /// 本地时间 yyyy-MM-dd[THH:mm[:ss]]；带 Z 或 ±HH:mm 时按该偏移解释。
    static func parseDate(_ raw: String, calendar: Calendar) -> ParsedDate? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        guard let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        var cal = calendar
        if let zone = group(7) {
            if zone == "Z" {
                cal.timeZone = TimeZone(secondsFromGMT: 0)!
            } else {
                let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
                let hours = Int(digits.prefix(2)) ?? 0, minutes = Int(digits.suffix(2)) ?? 0
                let seconds = (hours * 3600 + minutes * 60) * (zone.hasPrefix("-") ? -1 : 1)
                guard let tz = TimeZone(secondsFromGMT: seconds) else { return nil }
                cal.timeZone = tz
            }
        }
        let hasTime = group(4) != nil
        var c = DateComponents(year: Int(group(1)!), month: Int(group(2)!), day: Int(group(3)!))
        c.hour = hasTime ? Int(group(4)!) : 0
        c.minute = hasTime ? Int(group(5)!) : 0
        c.second = group(6).flatMap(Int.init) ?? 0
        guard let month = c.month, (1...12).contains(month), let day = c.day, (1...31).contains(day),
              (0...23).contains(c.hour!), (0...59).contains(c.minute!),
              let date = cal.date(from: c),
              cal.component(.day, from: date) == day else { return nil }   // 拒绝 02-30 这类溢出日期
        return ParsedDate(date: date, hasTime: hasTime)
    }

    /// 字符串字段：去首尾空白，空串与 null 视为未设置。
    private static func field(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func bool(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String { return s.lowercased() == "true" }
        return false
    }
}

// MARK: - 摘要

public enum ScheduleFormatter {
    /// 确认卡上的只读摘要，写出星期几方便发现日期算错（spec 9.9）。
    public static func summary(_ d: ScheduleDraft, calendar: Calendar, now: Date) -> String {
        switch d.kind {
        case .event:
            guard let start = d.start else { return "未设置时间" }
            if d.allDay {
                let lastDay = d.end.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) } ?? start
                if calendar.isDate(lastDay, inSameDayAs: start) || lastDay < start {
                    return "\(day(start, calendar, now)) 全天"
                }
                return "\(day(start, calendar, now)) – \(day(lastDay, calendar, now)) 全天"
            }
            guard let end = d.end else { return "\(day(start, calendar, now)) \(clock(start, calendar))" }
            if calendar.isDate(start, inSameDayAs: end) {
                return "\(day(start, calendar, now)) \(clock(start, calendar)) – \(clock(end, calendar))"
            }
            return "\(day(start, calendar, now)) \(clock(start, calendar)) – \(day(end, calendar, now)) \(clock(end, calendar))"
        case .reminder:
            guard let due = d.due else { return "无截止日期" }
            return d.dueHasTime
                ? "截止 \(day(due, calendar, now)) \(clock(due, calendar))"
                : "截止 \(day(due, calendar, now))"
        }
    }

    static func day(_ date: Date, _ calendar: Calendar, _ now: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let md = String(format: "%02d-%02d", c.month ?? 0, c.day ?? 0)
        let year = calendar.component(.year, from: now) == c.year ? "" : "\(c.year ?? 0) "
        return "\(year)\(SchedulePrompt.weekday(date, calendar)) \(md)"
    }

    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
