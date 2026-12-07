import Foundation
import Testing
@testable import PromptDockCore

/// 自然语言创建日程与待办（spec 9.9）：提示词组装、JSON 解析校验、日程/待办互转、摘要、配置往返。
struct ScheduleTests {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// 2026-12-07 周一 14:32
    private var now: Date { date(2026, 12, 7, 14, 32) }

    private func parse(_ json: String, duration: Int = 60) throws -> ScheduleDraft {
        try ScheduleDraftParser.parse(json, calendar: cal, defaultDurationMinutes: duration)
    }

    // MARK: - 提示词

    @Test func 提示词带当前时间与日期表() {
        let prompt = Prompt(id: "s", title: "加入日程", type: .action, content: "整理成日程", output: .schedule)
        let r = SchedulePrompt.render(prompt, selection: "明天下午3点开会", now: now, calendar: cal)
        #expect(r.output == .schedule)
        #expect(r.system.contains("2026-12-07 14:32 周一"))
        #expect(r.system.contains("Asia/Shanghai"))
        #expect(r.system.contains("2026-12-08 周二（明天）"))
        #expect(r.system.contains("2026-12-20 周日"))      // 14 天表的最后一天
        #expect(!r.system.contains("2026-12-21"))
        #expect(r.userMessage == "整理成日程\n\n明天下午3点开会")
    }

    @Test func 提示词保留条目system并支持占位符() {
        let prompt = Prompt(id: "s", title: "t", type: .action, content: "原文：{selection}。", system: "标题用英文", output: .schedule)
        let r = SchedulePrompt.render(prompt, selection: "周五交报告", now: now, calendar: cal)
        #expect(r.system.hasPrefix("标题用英文"))
        #expect(r.userMessage == "原文：周五交报告。")
    }

    // MARK: - 解析

    @Test func 解析日程并补默认时长() throws {
        let d = try parse(#"{"kind":"event","title":"和老王对方案","start":"2026-12-08T15:00","end":null,"all_day":false,"location":"3楼会议室"}"#)
        #expect(d.kind == .event)
        #expect(d.title == "和老王对方案")
        #expect(d.start == date(2026, 12, 8, 15))
        #expect(d.end == date(2026, 12, 8, 16))
        #expect(!d.allDay)
        #expect(d.location == "3楼会议室")
        #expect(d.notes == nil)
    }

    @Test func 去掉代码块包裹和前后说明() throws {
        let text = "好的：\n```json\n{\"kind\":\"reminder\",\"title\":\"交周报\",\"due\":\"2026-12-11\"}\n```\n"
        let d = try parse(text)
        #expect(d.kind == .reminder)
        #expect(d.due == date(2026, 12, 11))
        #expect(!d.dueHasTime)
    }

    @Test func 思考内容泄漏时取最后一段() throws {
        // 实测 qwen3.8 输出（2026-12-07）：同一个 JSON 出现两次，中间夹着 </think>
        let json = #"{"kind":"reminder","title":"给客户回电话","due":null}"#
        let d = try parse(json + "\n</think>\n\n" + json)
        #expect(d.title == "给客户回电话")
    }

    @Test func 多个对象取第一个且字符串里的括号不干扰() throws {
        let d = try parse(#"结果 {"kind":"event","title":"讨论 {架构}","start":"2026-12-08T10:00"} 另一个 {"title":"x"}"#)
        #expect(d.title == "讨论 {架构}")
    }

    @Test func 只有日期的日程是全天() throws {
        let d = try parse(#"{"kind":"event","title":"团建","start":"2026-12-12"}"#)
        #expect(d.allDay)
        #expect(d.start == date(2026, 12, 12))
        #expect(d.end == date(2026, 12, 13))
    }

    @Test func allDay为真时时间取整到天() throws {
        let d = try parse(#"{"kind":"event","title":"出差","start":"2026-12-14T09:00","end":"2026-12-16","all_day":true}"#)
        #expect(d.allDay)
        #expect(d.start == date(2026, 12, 14))
        #expect(d.end == date(2026, 12, 17))   // 结束日当天包含在内
    }

    @Test func 结束不晚于开始时按默认时长修正() throws {
        let d = try parse(#"{"kind":"event","title":"站会","start":"2026-12-08T10:00","end":"2026-12-08T09:00"}"#, duration: 30)
        #expect(d.end == date(2026, 12, 8, 10, 30))
    }

    @Test func 接受秒空格和时区偏移() throws {
        let a = try parse(#"{"kind":"event","title":"a","start":"2026-12-08 15:00:00"}"#)
        #expect(a.start == date(2026, 12, 8, 15))
        let b = try parse(#"{"kind":"event","title":"b","start":"2026-12-08T07:00:00Z"}"#)
        #expect(b.start == date(2026, 12, 8, 15))
        let c = try parse(#"{"kind":"event","title":"c","start":"2026-12-08T15:00+08:00"}"#)
        #expect(c.start == date(2026, 12, 8, 15))
    }

    @Test func 待办带时间() throws {
        let d = try parse(#"{"kind":"reminder","title":"给客户回电话","due":"2026-12-08T18:00"}"#)
        #expect(d.due == date(2026, 12, 8, 18))
        #expect(d.dueHasTime)
    }

    @Test func 待办可以没有日期() throws {
        let d = try parse(#"{"kind":"reminder","title":"买牛奶","due":null}"#)
        #expect(d.due == nil)
    }

    @Test func kind缺失时按有无start推断() throws {
        #expect(try parse(#"{"title":"a","start":"2026-12-08T10:00"}"#).kind == .event)
        #expect(try parse(#"{"title":"b","due":"2026-12-08"}"#).kind == .reminder)
        #expect(try parse(#"{"kind":"meeting","title":"c"}"#).kind == .reminder)
    }

    @Test func 标题为空失败() {
        #expect(throws: ScheduleParseError.self) { try parse(#"{"kind":"event","title":"  ","start":"2026-12-08T10:00"}"#) }
    }

    @Test func 日程没有时间失败() {
        #expect(throws: ScheduleParseError.self) { try parse(#"{"kind":"event","title":"开会","start":null}"#) }
        #expect(throws: ScheduleParseError.self) { try parse(#"{"kind":"event","title":"开会","start":"下周"}"#) }
    }

    @Test func 不是JSON失败() {
        #expect(throws: ScheduleParseError.self) { try parse("我无法理解这段内容") }
        #expect(throws: ScheduleParseError.self) { try parse("[1,2]") }
    }

    @Test func 空字符串字段视为未设置() throws {
        let d = try parse(#"{"kind":"event","title":" 开会 ","start":"2026-12-08T10:00","location":"","notes":"  "}"#)
        #expect(d.title == "开会")
        #expect(d.location == nil)
        #expect(d.notes == nil)
    }

    // MARK: - 互转

    @Test func 日程转待办截止取开始() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-08T15:00"}"#)
        let t = d.toggled(calendar: cal, now: now, defaultDurationMinutes: 60)
        #expect(t.kind == .reminder)
        #expect(t.due == date(2026, 12, 8, 15))
        #expect(t.dueHasTime)
    }

    @Test func 全天日程转待办只保留日期() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-12"}"#)
        let t = d.toggled(calendar: cal, now: now, defaultDurationMinutes: 60)
        #expect(t.due == date(2026, 12, 12))
        #expect(!t.dueHasTime)
    }

    @Test func 待办转日程() throws {
        let timed = try parse(#"{"kind":"reminder","title":"a","due":"2026-12-08T18:00"}"#)
            .toggled(calendar: cal, now: now, defaultDurationMinutes: 30)
        #expect(timed.kind == .event)
        #expect(timed.start == date(2026, 12, 8, 18))
        #expect(timed.end == date(2026, 12, 8, 18, 30))
        #expect(!timed.allDay)

        let dated = try parse(#"{"kind":"reminder","title":"a","due":"2026-12-09"}"#)
            .toggled(calendar: cal, now: now, defaultDurationMinutes: 30)
        #expect(dated.allDay)
        #expect(dated.start == date(2026, 12, 9))
        #expect(dated.end == date(2026, 12, 10))

        let none = try parse(#"{"kind":"reminder","title":"a"}"#)
            .toggled(calendar: cal, now: now, defaultDurationMinutes: 60)
        #expect(none.start == date(2026, 12, 7, 15))   // 下一个整点
        #expect(none.end == date(2026, 12, 7, 16))
    }

    @Test func 来回切换保持一致() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-08T15:00","end":"2026-12-08T15:45"}"#)
        let back = d.toggled(calendar: cal, now: now, defaultDurationMinutes: 60)
            .toggled(calendar: cal, now: now, defaultDurationMinutes: 60)
        #expect(back.kind == .event)
        #expect(back.start == d.start)
    }

    // MARK: - 确认卡编辑

    @Test func 改开始时间保持时长() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-08T15:00","end":"2026-12-08T15:45"}"#)
        let m = d.withStart(date(2026, 12, 9, 10))
        #expect(m.start == date(2026, 12, 9, 10))
        #expect(m.end == date(2026, 12, 9, 10, 45))
    }

    @Test func 改结束时间不早于开始() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-08T15:00"}"#)
        #expect(d.withEnd(date(2026, 12, 8, 17), calendar: cal).end == date(2026, 12, 8, 17))
        #expect(d.withEnd(date(2026, 12, 8, 14), calendar: cal).end == date(2026, 12, 8, 15))   // 不早于开始
        // 全天：选的是包含在内的结束日
        let all = try parse(#"{"kind":"event","title":"a","start":"2026-12-12"}"#)
        #expect(all.withEnd(date(2026, 12, 14), calendar: cal).end == date(2026, 12, 15))
        #expect(all.withEnd(date(2026, 12, 10), calendar: cal).end == date(2026, 12, 13))
    }

    @Test func 全天开关() throws {
        let d = try parse(#"{"kind":"event","title":"a","start":"2026-12-08T15:00"}"#)
        let on = d.withAllDay(true, calendar: cal, defaultDurationMinutes: 60)
        #expect(on.allDay)
        #expect(on.start == date(2026, 12, 8))
        #expect(on.end == date(2026, 12, 9))
        let off = on.withAllDay(false, calendar: cal, defaultDurationMinutes: 30)
        #expect(!off.allDay)
        #expect(off.start == date(2026, 12, 8, 9))
        #expect(off.end == date(2026, 12, 8, 9, 30))
    }

    @Test func 待办日期与时间开关() throws {
        let d = try parse(#"{"kind":"reminder","title":"a"}"#)
        let dated = d.withDue(true, calendar: cal, now: now)
        #expect(dated.due == date(2026, 12, 7))
        #expect(!dated.dueHasTime)
        let timed = dated.withDueTime(true, calendar: cal)
        #expect(timed.due == date(2026, 12, 7, 9))
        #expect(timed.dueHasTime)
        #expect(timed.withDueTime(false, calendar: cal).due == date(2026, 12, 7))
        let cleared = timed.withDue(false, calendar: cal, now: now)
        #expect(cleared.due == nil)
        #expect(!cleared.dueHasTime)
    }

    // MARK: - 摘要

    @Test func 摘要写出星期() throws {
        let fmt = { (json: String) in ScheduleFormatter.summary(try self.parse(json), calendar: self.cal, now: self.now) }
        #expect(try fmt(#"{"kind":"event","title":"a","start":"2026-12-08T15:00"}"#) == "周二 12-08 15:00 – 16:00")
        #expect(try fmt(#"{"kind":"event","title":"a","start":"2026-12-08T23:00","end":"2026-12-09T01:00"}"#)
            == "周二 12-08 23:00 – 周三 12-09 01:00")
        #expect(try fmt(#"{"kind":"event","title":"a","start":"2026-12-12"}"#) == "周六 12-12 全天")
        #expect(try fmt(#"{"kind":"event","title":"a","start":"2026-12-14","end":"2026-12-16","all_day":true}"#)
            == "周一 12-14 – 周三 12-16 全天")
        #expect(try fmt(#"{"kind":"reminder","title":"a","due":"2026-12-08T18:00"}"#) == "截止 周二 12-08 18:00")
        #expect(try fmt(#"{"kind":"reminder","title":"a","due":"2026-12-08"}"#) == "截止 周二 12-08")
        #expect(try fmt(#"{"kind":"reminder","title":"a"}"#) == "无截止日期")
        // 跨年带年份
        #expect(try fmt(#"{"kind":"reminder","title":"a","due":"2027-01-04"}"#) == "截止 2027 周一 01-04")
    }

    // MARK: - 配置

    @Test func 配置默认值() {
        let s = Settings()
        #expect(s.schedule.calendar == nil)
        #expect(s.schedule.reminderList == nil)
        #expect(s.schedule.defaultDurationMinutes == 60)
        #expect(s.schedule.alertMinutes == 15)
    }

    @Test func 解析配置() throws {
        let yaml = "version: 1\nsettings:\n  schedule:\n    calendar: 工作\n    reminder_list: 提醒\n    default_duration: 30\n    alert_minutes: -1\nprompts: []\n"
        let r = try PromptLibraryParser.parse(yaml)
        #expect(r.warnings.isEmpty)
        let s = r.library.settings.schedule
        #expect(s.calendar == "工作")
        #expect(s.reminderList == "提醒")
        #expect(s.defaultDurationMinutes == 30)
        #expect(s.alertMinutes == ScheduleSettings.noAlert)
    }

    @Test func 无效配置给警告() throws {
        let yaml = "version: 1\nsettings:\n  schedule:\n    default_duration: 0\n    alert_minutes: -5\nprompts: []\n"
        let r = try PromptLibraryParser.parse(yaml)
        #expect(r.library.settings.schedule == ScheduleSettings())
        #expect(r.warnings.count == 2)
    }

    @Test func 默认配置不写出非默认可往返() throws {
        #expect(!(try ConfigWriter.serialize(Settings())).contains("schedule"))
        var s = Settings()
        s.schedule.calendar = "工作"
        s.schedule.alertMinutes = 0
        let updated = try ConfigWriter.replacingSettings(in: "version: 1\nprompts: []\n", with: s)
        #expect(try PromptLibraryParser.parse(updated).library.settings.schedule == s.schedule)
    }

    @Test func output_schedule可解析并往返() throws {
        let yaml = "version: 1\nprompts:\n  - id: s\n    title: 加入日程\n    type: action\n    output: schedule\n    content: x\n"
        let lib = try PromptLibraryParser.parse(yaml).library
        #expect(lib.prompts.first?.output == .schedule)
        let text = try ConfigWriter.serialize(lib.prompts)
        #expect(text.contains("output: schedule"))
    }

    @Test func 设置表单读写日程配置() throws {
        var s = Settings()
        var form = GeneralForm(s)
        form.scheduleCalendar = " 工作 "
        form.scheduleReminderList = ""
        form.scheduleDuration = 45
        form.scheduleAlert = 30
        try form.apply(to: &s)
        #expect(s.schedule.calendar == "工作")
        #expect(s.schedule.reminderList == nil)
        #expect(s.schedule.defaultDurationMinutes == 45)
        #expect(s.schedule.alertMinutes == 30)

        form.scheduleDuration = 0
        #expect(throws: SettingsWriterError.self) { try form.apply(to: &s) }
    }

    @Test func 撤销快捷键() {
        #expect(PanelKeyRouter.command(keyCode: 6, commandKey: true, hasMarkedText: false) == .undo)
        #expect(PanelKeyRouter.command(keyCode: 6, commandKey: false, hasMarkedText: false) == nil)
    }
}

/// 真实调用本机 Ollama 解析日程（spec 9.9）：设置 PROMPTDOCK_LIVE_OLLAMA_MODEL 时才运行。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PROMPTDOCK_LIVE_OLLAMA_MODEL"] != nil))
struct LiveOllamaScheduleTests {

    @Test(.timeLimit(.minutes(5)))
    func parsesCommonSentences() async throws {
        let model = ProcessInfo.processInfo.environment["PROMPTDOCK_LIVE_OLLAMA_MODEL"]!
        let extra = try JSONSerialization.data(withJSONObject: ["reasoning_effort": "none"])
        let provider = ProviderConfig(name: "ollama", protocolType: .openai,
                                      baseURL: URL(string: "http://localhost:11434/v1")!, model: model, extraBody: extra)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = { (d: Int, h: Int, m: Int) in cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        let now = day(7, 14, 32)   // 周一
        let prompt = Prompt(id: "s", title: "加入日程", type: .action, content: "把下面的内容整理成一条日程或待办：", output: .schedule)

        // (原文, 期望类型, 期望时间：日程看 start，待办看 due；nil = 无日期)
        let cases: [(String, ScheduleKind, Date?)] = [
            ("明天下午3点和老王对一下方案", .event, day(8, 15, 0)),
            ("周五前把周报交了", .reminder, day(11, 0, 0)),
            ("下周三上午十点在3楼会议室评审架构", .event, day(16, 10, 0)),
            ("记得给客户回电话", .reminder, nil),
            ("12月20号全天团建", .event, day(20, 0, 0)),
        ]
        var failures = 0
        for (text, kind, expected) in cases {
            let rendered = SchedulePrompt.render(prompt, selection: text, now: now, calendar: cal)
            let request = try LLMRequestBuilder.build(rendered, target: LLMTarget(provider: provider, model: model),
                                                      apiKey: nil, defaultEffort: "medium")
            let started = Date()
            var output = ""
            for try await event in LLMClient.stream(request, protocol: .openai, configuration: { LLMClient.sessionConfiguration(proxy: nil) }) {
                if case .text(let t) = event { output += t }
            }
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
            do {
                let d = try ScheduleDraftParser.parse(output, calendar: cal, defaultDurationMinutes: 60)
                let actual = d.kind == .event ? d.start : d.due
                let ok = d.kind == kind && actual == expected
                if !ok { failures += 1 }
                print("LIVE \(ok ? "✓" : "✗") \(text) → \(d.kind.rawValue) 「\(d.title)」 \(ScheduleFormatter.summary(d, calendar: cal, now: now)) location=\(d.location ?? "-") (\(elapsed))")
            } catch {
                failures += 1
                print("LIVE ✗ \(text) → 解析失败 \(error)：\(output.debugDescription) (\(elapsed))")
            }
        }
        #expect(failures == 0)
    }
}
