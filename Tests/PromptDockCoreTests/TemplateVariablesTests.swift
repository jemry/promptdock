import Foundation
import Testing
@testable import PromptDockCore

@Suite struct TemplateVariablesTests {

    private static let shanghai = TimeZone(secondsFromGMT: 8 * 3600)!

    private func makeDate(_ y: Int, _ m: Int, _ d: Int, _ hh: Int, _ mm: Int, _ ss: Int, ms: Int = 0,
                          tz: TimeZone = shanghai) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = hh
        comps.minute = mm
        comps.second = ss
        comps.nanosecond = ms * 1_000_000
        return cal.date(from: comps)!
    }

    private func fixedContext(
        now: Date? = nil,
        tz: TimeZone = shanghai,
        clipboard: String? = "hello\nworld\n",
        includeClipboard: Bool = true,
        uuid: String = "12345678-abcd-ef01-2345-6789abcdef01"
    ) -> TemplateVariableContext {
        TemplateVariableContext(
            now: now ?? makeDate(2026, 12, 19, 16, 18, 53, ms: 456, tz: tz),
            timeZone: tz,
            locale: Locale(identifier: "en_US_POSIX"),
            uuid: { uuid },
            clipboard: { clipboard },
            includeClipboard: includeClipboard,
            homeDirectory: "/Users/tester",
            username: "tester",
            hostname: "mac.local"
        )
    }

    @Test func defaultBuiltInsExpandCorrectly() {
        let ctx = fixedContext()
        let out = TemplateVariables.expandBuiltInsOnly(
            "{{now}} | {{date}} | {{time}} | {{weekday}} | {{utc}} | {{ts}} | {{timestamp}} | {{home}} | {{whoami}} | {{hostname}}",
            context: ctx
        )
        let epoch = Int64(ctx.now.timeIntervalSince1970)
        #expect(out == "2026-12-19 16:18:53 | 2026-12-19 | 16:18:53 | 周六 | 2026-12-19T08:18:53Z | \(epoch) | \(epoch) | /Users/tester | tester | mac.local")
    }

    @Test func trimsAroundPipeAndBracesButPreservesInternalSpaces() {
        let ctx = fixedContext()
        #expect(TemplateVariables.expandBuiltInsOnly("{{ now | yyyy-MM-dd HH:mm }}", context: ctx) == "2026-12-19 16:18")
        #expect(TemplateVariables.expandBuiltInsOnly("{{NOW|HH mm ss}}", context: ctx) == "16 18 53")
    }

    @Test func supportsPresetTimeFormats() {
        let ctx = fixedContext()
        let epochSec = Int64(ctx.now.timeIntervalSince1970)
        let epochMs = Int64((ctx.now.timeIntervalSince1970 * 1000).rounded(.towardZero))
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|iso}}", context: ctx) == "2026-12-19T16:18:53+08:00")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|utc}}", context: ctx) == "2026-12-19T08:18:53Z")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|date}}", context: ctx) == "2026-12-19")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|time}}", context: ctx) == "16:18:53")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|compact}}", context: ctx) == "20261219_161853")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|unix}}", context: ctx) == "\(epochSec)")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|ts}}", context: ctx) == "\(epochSec)")
        #expect(TemplateVariables.expandBuiltInsOnly("{{ts|ms}}", context: ctx) == "\(epochMs)")
    }

    @Test func normalizesDayJsTokensEvenAtYearEnd() {
        // 2026-12-31 is Thursday (ISO week-year stays 2026, day-of-year would be 365; check YYYY & DD)
        // 2024-12-31 is Tuesday (ISO week-year YYYYjumps to 2025 if not normalized!)
        let yearEnd = makeDate(2024, 12, 31, 23, 59, 59)
        let ctx = fixedContext(now: yearEnd)
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|YYYY-MM-DD}}", context: ctx) == "2024-12-31")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|YYYYMMDD}}", context: ctx) == "20241231")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|YY/M/D}}", context: ctx) == "24/12/31")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|YYYY-MM-DD'T'HH:mm:ss}}", context: ctx) == "2024-12-31T23:59:59")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|YYYY'Y'MM'D'DD}}", context: ctx) == "2024Y12D31")
    }

    @Test func supportsStrftimeFormats() {
        let ctx = fixedContext()
        let epoch = Int64(ctx.now.timeIntervalSince1970)
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|%Y-%m-%d_%H%M%S}}", context: ctx) == "2026-12-19_161853")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|%F %T}}", context: ctx) == "2026-12-19 16:18:53")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|%I:%M %p %z %%}}", context: ctx) == "04:18 PM +0800 %")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now|%s %a %A %b %B}}", context: ctx) == "\(epoch) Sat Saturday Dec December")
    }

    @Test func supportsRelativeTimeOffsets() {
        let ctx = fixedContext()
        #expect(TemplateVariables.expandBuiltInsOnly("{{date-1d}}", context: ctx) == "2026-12-18")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now-7d|yyyy-MM-dd}}", context: ctx) == "2026-12-12")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now+2h|HH:mm}}", context: ctx) == "18:18")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now+30m|HH:mm}}", context: ctx) == "16:48")
        #expect(TemplateVariables.expandBuiltInsOnly("{{now+45s|HH:mm:ss}}", context: ctx) == "16:19:38")
        #expect(TemplateVariables.expandBuiltInsOnly("{{date+1w}}", context: ctx) == "2026-12-26")
        #expect(TemplateVariables.expandBuiltInsOnly("{{date-1M}}", context: ctx) == "2026-11-19")
        #expect(TemplateVariables.expandBuiltInsOnly("{{date+1y}}", context: ctx) == "2027-12-19")
    }

    @Test func supportsWeekdayClipboardAndUUIDModifiers() {
        let ctx = fixedContext(clipboard: "line1\nit's line2\n\n")
        #expect(TemplateVariables.expandBuiltInsOnly("{{weekday|zh}} {{weekday|zh_full}} {{weekday|en}} {{weekday|short}}", context: ctx)
                == "周六 星期六 Saturday Sat")
        #expect(TemplateVariables.expandBuiltInsOnly("{{clipboard}}", context: ctx) == "line1\nit's line2")
        #expect(TemplateVariables.expandBuiltInsOnly("{{clip|singleline}}", context: ctx) == "line1 it's line2")
        #expect(TemplateVariables.expandBuiltInsOnly("{{clipboard|quote}}", context: ctx) == "'line1\nit'\\''s line2'")
        #expect(TemplateVariables.expandBuiltInsOnly("{{clipboard|raw}}", context: ctx) == "line1\nit's line2\n\n")
        #expect(TemplateVariables.expandBuiltInsOnly("{{uuid}} {{uuid|upper}} {{uuid|short}} {{uuid|compact}}", context: ctx)
                == "12345678-abcd-ef01-2345-6789abcdef01 12345678-ABCD-EF01-2345-6789ABCDEF01 12345678 12345678abcdef0123456789abcdef01")
    }

    @Test func excludeClipboardPreservesTokenWhileExpandingOthers() {
        let ctx = fixedContext(clipboard: "TOP_SECRET", includeClipboard: false)
        let out = TemplateVariables.expandBuiltInsOnly("echo {{date}} {{clipboard}} {{clip|quote}}", context: ctx)
        #expect(out == "echo 2026-12-19 {{clipboard}} {{clip|quote}}")
    }

    @Test func commandParserSeparatesBuiltInsFromManualParamsAndPreventsReExpansion() {
        let template = "tar -czf <dir>_{{now|yyyyMMdd_HHmmss}}.tar.gz <dir> # {{date:2026-01-01}} {{user}} {{clipboard|quote}}"
        let params = CommandParameterParser.extract(from: template)
        #expect(params.map(\.name) == ["dir", "date", "user"])
        #expect(params.first { $0.name == "date" }?.defaultValue == "2026-01-01")

        // Single-pass: param value and clipboard containing {{now}} / <dir> must NOT be expanded again
        let ctx = fixedContext(clipboard: "{{now}} <dir>")
        let resolved = CommandParameterParser.resolve(
            template,
            params: params,
            values: ["dir": "{{date}}", "user": "alice"],
            context: ctx
        )
        #expect(resolved == "tar -czf {{date}}_20261219_161853.tar.gz {{date}} # 2026-01-01 alice '{{now}} <dir>'")
    }

    @Test func commandWithOnlyBuiltInsStillResolves() {
        let ctx = fixedContext()
        let template = "backup_{{now|compact}}.sql"
        let params = CommandParameterParser.extract(from: template)
        #expect(params.isEmpty)
        #expect(CommandParameterParser.resolve(template, params: params, values: [:], context: ctx) == "backup_20261219_161853.sql")
    }

    @Test func quickTokenExtractorIgnoresDottedDateFormats() {
        let tokens = QuickTokenExtractor.extract(
            title: "备份",
            desc: "",
            comment: "",
            cmd: "tar -czf backup_{{now|yyyy.MM.dd}}.tar.gz ./app",
            sensitive: false
        )
        #expect(!tokens.map(\.value).contains("yyyy.MM.dd"))
    }

    @Test func snippetTemplateExpandsBuiltInsWithoutCapturingCursor() {
        let ctx = fixedContext(clipboard: "{{fake}}")
        // Built-in only: cursor == nil and preserves trailing newline
        let onlyBuiltIn = SnippetTemplate.render("日报 {{date}}\n", context: ctx)
        #expect(onlyBuiltIn == RenderedSnippet(text: "日报 2026-12-19\n", cursor: nil))

        // Built-in + manual cursor placeholder: cursor targets {{主题}}
        let mixed = SnippetTemplate.render("{{date}} {{主题}} {{clipboard}}\n", context: ctx)
        #expect(mixed.text == "2026-12-19 主题 {{fake}}")
        #expect(mixed.cursor == CursorPlacement(moveLeft: 9, selectLength: 2))
    }

    @Test func promptRendererExpandsSystemAndContentBeforeSelection() {
        let ctx = fixedContext()
        let action = Prompt(
            id: "sum",
            title: "总结",
            type: .action,
            content: "基于 {{date}} 总结：\n{selection}\n参考 {{jsonKey}}",
            system: "当前时间 {{now|yyyy-MM-dd HH:mm}} {{weekday}}",
            output: .show
        )
        let rendered = PromptRenderer.render(action, selection: "原文 {{now}} {selection}", context: ctx)
        #expect(rendered.system == "当前时间 2026-12-19 16:18 周六")
        #expect(rendered.userMessage == "基于 2026-12-19 总结：\n原文 {{now}} {selection}\n参考 {{jsonKey}}")

        // renderSnippetRun expands built-ins once and does not re-expand input
        let snippet = Prompt(id: "s", title: "S", type: .snippet, content: "日期 {{date}}：{{备注}}")
        let run = PromptRenderer.renderSnippetRun(snippet, input: "输入 {{date}}", context: ctx)
        #expect(run.output == .show)
        #expect(run.userMessage == "日期 2026-12-19：备注\n\n输入 {{date}}")
    }

    @Test func schedulePromptExpandsBuiltInsMatchingNowAndCalendar() {
        let now = makeDate(2026, 12, 19, 16, 18, 53)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Self.shanghai
        let prompt = Prompt(
            id: "sched",
            title: "日程",
            type: .action,
            content: "附加说明（{{date}}）：{selection}",
            system: "用户提示 {{weekday}}",
            output: .schedule
        )
        let rendered = SchedulePrompt.render(prompt, selection: "明天开会", now: now, calendar: cal)
        #expect(rendered.system.hasPrefix("用户提示 周六\n\n"))
        #expect(rendered.userMessage == "附加说明（2026-12-19）：明天开会")
    }

    @Test func referencesClipboardAndExtractTokensWork() {
        let text = "A {{now|yyyy-MM-dd}} B {{now|yyyy-MM-dd}} C {{clip|quote}} D {{unknown}}"
        #expect(TemplateVariables.extractTokens(from: text) == ["{{now|yyyy-MM-dd}}", "{{clip|quote}}"])
        #expect(TemplateVariables.containsBuiltIn(in: text))
        #expect(TemplateVariables.referencesClipboard(in: text))
        #expect(!TemplateVariables.referencesClipboard(in: "only {{date}}"))
    }
}
