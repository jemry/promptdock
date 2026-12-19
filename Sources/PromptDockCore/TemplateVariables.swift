import Foundation

/// 模板变量求值上下文（可注入时间、时区、UUID 与剪贴板，便于单元测试）。
public struct TemplateVariableContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    public var locale: Locale
    public var uuid: @Sendable () -> String
    public var clipboard: @Sendable () -> String?
    /// 为 false 时保留 `{{clipboard}}` / `{{clip}}` 原文不展开（例如 ⌘E 外发解释命令时）。
    public var includeClipboard: Bool
    public var homeDirectory: String
    public var username: String
    public var hostname: String

    public init(
        now: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX"),
        uuid: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        clipboard: @escaping @Sendable () -> String? = { nil },
        includeClipboard: Bool = true,
        homeDirectory: String = NSHomeDirectory(),
        username: String = NSUserName(),
        hostname: String = ProcessInfo.processInfo.hostName
    ) {
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.uuid = uuid
        self.clipboard = clipboard
        self.includeClipboard = includeClipboard
        self.homeDirectory = homeDirectory
        self.username = username
        self.hostname = hostname
    }

    public static func live(
        now: Date = Date(),
        timeZone: TimeZone = .current,
        uuid: (@Sendable () -> String)? = nil,
        clipboard: (@Sendable () -> String?)? = nil,
        includeClipboard: Bool = true
    ) -> TemplateVariableContext {
        TemplateVariableContext(
            now: now,
            timeZone: timeZone,
            locale: Locale(identifier: "en_US_POSIX"),
            uuid: uuid ?? { UUID().uuidString.lowercased() },
            clipboard: clipboard ?? { nil },
            includeClipboard: includeClipboard,
            homeDirectory: NSHomeDirectory(),
            username: NSUserName(),
            hostname: ProcessInfo.processInfo.hostName
        )
    }
}

/// 界面快捷插入变量清单条目（面板与设置页共用同一数据源）。
public struct TemplateVariableReference: Sendable, Equatable, Identifiable {
    public var id: String { token }
    public var token: String
    public var label: String
    public var detail: String

    public init(token: String, label: String, detail: String) {
        self.token = token
        self.label = label
        self.detail = detail
    }
}

/// 时间相对偏移：`[+-]<数字><s|m|h|d|w|M|y>`（单位区分大小写：`m`=分钟，`M`=月）。
public struct TimeOffset: Sendable, Equatable {
    public enum Unit: Character, Sendable, Equatable {
        case second = "s"
        case minute = "m"
        case hour = "h"
        case day = "d"
        case week = "w"
        case month = "M"
        case year = "y"
    }

    public var amount: Int
    public var unit: Unit

    public init(amount: Int, unit: Unit) {
        self.amount = amount
        self.unit = unit
    }

    fileprivate func applying(to date: Date, calendar: Calendar) -> Date {
        switch unit {
        case .second: return calendar.date(byAdding: .second, value: amount, to: date) ?? date
        case .minute: return calendar.date(byAdding: .minute, value: amount, to: date) ?? date
        case .hour: return calendar.date(byAdding: .hour, value: amount, to: date) ?? date
        case .day: return calendar.date(byAdding: .day, value: amount, to: date) ?? date
        case .week:
            let (days, overflow) = amount.multipliedReportingOverflow(by: 7)
            guard !overflow else { return date }
            return calendar.date(byAdding: .day, value: days, to: date) ?? date
        case .month: return calendar.date(byAdding: .month, value: amount, to: date) ?? date
        case .year: return calendar.date(byAdding: .year, value: amount, to: date) ?? date
        }
    }
}

/// 解析后的内置变量规格。
public enum TemplateVariableSpec: Sendable, Equatable {
    case now(offset: TimeOffset?, format: String?)
    case date(offset: TimeOffset?, format: String?)
    case time(offset: TimeOffset?, format: String?)
    case weekday(offset: TimeOffset?, format: String?)
    case utc(offset: TimeOffset?, format: String?)
    case timestamp(offset: TimeOffset?, format: String?)
    case clipboard(modifier: String?)
    case uuid(modifier: String?)
    case home
    case whoami
    case hostname
}

/// 统一内置模板变量引擎（spec 8.6 / 9.3 / 16.3）。
/// 语法：`{{变量名}}`、`{{变量名|格式}}`、时间变量另支持 `[+-]<数字><s|m|h|d|w|M|y>` 偏移。
public enum TemplateVariables {
    public static let quickInserts: [TemplateVariableReference] = [
        TemplateVariableReference(
            token: "{{now|yyyy-MM-dd HH:mm:ss}}",
            label: "现在",
            detail: "本地日期时间，支持 |格式 与偏移（如 {{now-7d|yyyy-MM-dd}}）"
        ),
        TemplateVariableReference(
            token: "{{date}}",
            label: "日期",
            detail: "本地日期 yyyy-MM-dd，支持偏移（如 {{date-1d}}）"
        ),
        TemplateVariableReference(
            token: "{{now|yyyyMMdd_HHmmss}}",
            label: "紧凑时间",
            detail: "适合文件名的紧凑时间戳，也可写 {{now|compact}}"
        ),
        TemplateVariableReference(
            token: "{{time}}",
            label: "时间",
            detail: "本地时间 HH:mm:ss，支持 |HH:mm 或 |%H:%M"
        ),
        TemplateVariableReference(
            token: "{{weekday}}",
            label: "星期",
            detail: "默认中文（如 周六），支持 |zh_full、|en、|short"
        ),
        TemplateVariableReference(
            token: "{{ts}}",
            label: "时间戳",
            detail: "Unix 秒级时间戳，支持 |ms 毫秒级"
        ),
        TemplateVariableReference(
            token: "{{clipboard}}",
            label: "剪贴板",
            detail: "当前剪贴板纯文本，支持 |singleline、|quote、|raw"
        ),
        TemplateVariableReference(
            token: "{{uuid|short}}",
            label: "短UUID",
            detail: "随机 UUID 前 8 位；完整用 {{uuid}}，大写用 {{uuid|upper}}"
        ),
    ]

    private static let zhShortWeekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private static let zhFullWeekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
    private static let enShortWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let enFullWeekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let enShortMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let enFullMonths = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
    private static let offsetMaxAmount = 100_000

    /// 解析 `{{` 与 `}}` 之间的内容；返回 nil 表示不是内置变量（留作手工参数或原样保留）。
    public static func parse(inner: Substring) -> TemplateVariableSpec? {
        guard !inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) else { return nil }
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let head: String
        let modifier: String?
        if let pipe = trimmed.firstIndex(of: "|") {
            head = trimmed[..<pipe].trimmingCharacters(in: .whitespaces)
            let right = trimmed[trimmed.index(after: pipe)...].trimmingCharacters(in: .whitespaces)
            modifier = right.isEmpty ? nil : right
        } else {
            head = trimmed
            modifier = nil
        }

        // 带 `:` 的写法视为命令手工参数（如 {{date:2026-01-01}}）
        guard !head.isEmpty, !head.contains(":") else { return nil }

        let (baseName, offset) = splitNameAndOffset(head)
        let lower = baseName.lowercased()

        switch lower {
        case "now":
            return .now(offset: offset, format: modifier)
        case "date":
            return .date(offset: offset, format: modifier)
        case "time":
            return .time(offset: offset, format: modifier)
        case "weekday":
            return .weekday(offset: offset, format: modifier)
        case "utc":
            return .utc(offset: offset, format: modifier)
        case "timestamp", "ts":
            return .timestamp(offset: offset, format: modifier)
        case "clipboard", "clip":
            guard offset == nil else { return nil }
            return .clipboard(modifier: modifier)
        case "uuid":
            guard offset == nil else { return nil }
            return .uuid(modifier: modifier)
        case "home":
            guard offset == nil else { return nil }
            return .home
        case "whoami":
            guard offset == nil else { return nil }
            return .whoami
        case "hostname":
            guard offset == nil else { return nil }
            return .hostname
        default:
            return nil
        }
    }

    /// 求值内置变量；仅当 `clipboard` 且 `context.includeClipboard == false` 时返回 nil（保留原占位符）。
    public static func evaluate(_ spec: TemplateVariableSpec, context: TemplateVariableContext) -> String? {
        switch spec {
        case .now(let offset, let format):
            let date = applyOffset(offset, to: context.now, timeZone: context.timeZone)
            return formatDate(date, format: format ?? "yyyy-MM-dd HH:mm:ss", timeZone: context.timeZone, locale: context.locale)
        case .date(let offset, let format):
            let date = applyOffset(offset, to: context.now, timeZone: context.timeZone)
            return formatDate(date, format: format ?? "yyyy-MM-dd", timeZone: context.timeZone, locale: context.locale)
        case .time(let offset, let format):
            let date = applyOffset(offset, to: context.now, timeZone: context.timeZone)
            return formatDate(date, format: format ?? "HH:mm:ss", timeZone: context.timeZone, locale: context.locale)
        case .utc(let offset, let format):
            let utcTZ = TimeZone(secondsFromGMT: 0)!
            let date = applyOffset(offset, to: context.now, timeZone: utcTZ)
            return formatDate(date, format: format ?? "yyyy-MM-dd'T'HH:mm:ss'Z'", timeZone: utcTZ, locale: context.locale)
        case .timestamp(let offset, let format):
            let date = applyOffset(offset, to: context.now, timeZone: context.timeZone)
            guard let format else {
                return String(Int64(date.timeIntervalSince1970))
            }
            switch format.lowercased() {
            case "s", "unix", "ts":
                return String(Int64(date.timeIntervalSince1970))
            case "ms":
                return String(Int64((date.timeIntervalSince1970 * 1000).rounded(.towardZero)))
            default:
                return formatDate(date, format: format, timeZone: context.timeZone, locale: context.locale)
            }
        case .weekday(let offset, let format):
            let date = applyOffset(offset, to: context.now, timeZone: context.timeZone)
            let cal = gregorianCalendar(timeZone: context.timeZone)
            let idx = (cal.component(.weekday, from: date) - 1) % 7
            guard let format else { return zhShortWeekdays[idx] }
            switch format.lowercased() {
            case "zh", "cn":
                return zhShortWeekdays[idx]
            case "zh_full", "xingqi":
                return zhFullWeekdays[idx]
            case "en", "full":
                return enFullWeekdays[idx]
            case "short":
                return enShortWeekdays[idx]
            default:
                return formatDate(date, format: format, timeZone: context.timeZone, locale: context.locale)
            }
        case .clipboard(let modifier):
            guard context.includeClipboard else { return nil }
            let raw = context.clipboard() ?? ""
            switch modifier?.lowercased() {
            case "raw":
                return raw
            case "singleline":
                return collapseToSingleLine(raw)
            case "quote":
                let v = raw.trimmingCharacters(in: .newlines)
                return "'" + v.replacingOccurrences(of: "'", with: "'\\''") + "'"
            default:
                return raw.trimmingCharacters(in: .newlines)
            }
        case .uuid(let modifier):
            let base = context.uuid().lowercased()
            switch modifier?.lowercased() {
            case "upper":
                return base.uppercased()
            case "short":
                return String(base.prefix(8))
            case "compact":
                return base.replacingOccurrences(of: "-", with: "")
            default:
                return base
            }
        case .home:
            return context.homeDirectory
        case .whoami:
            return context.username
        case .hostname:
            return context.hostname
        }
    }

    /// 提取模板中出现的内置变量原文（去重，保持首次出现顺序）。
    public static func extractTokens(from template: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else { break }
            let inner = afterOpen[..<close.lowerBound]
            if parse(inner: inner) != nil {
                let raw = String(rest[open.lowerBound..<close.upperBound])
                if seen.insert(raw).inserted { out.append(raw) }
                rest = afterOpen[close.upperBound...]
            } else if inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                rest = afterOpen
            } else {
                rest = afterOpen[close.upperBound...]
            }
        }
        return out
    }

    public static func containsBuiltIn(in template: String) -> Bool {
        !extractTokens(from: template).isEmpty
    }

    public static func referencesClipboard(in template: String) -> Bool {
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else { break }
            let inner = afterOpen[..<close.lowerBound]
            if let spec = parse(inner: inner) {
                if case .clipboard = spec { return true }
                rest = afterOpen[close.upperBound...]
            } else if inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                rest = afterOpen
            } else {
                rest = afterOpen[close.upperBound...]
            }
        }
        return false
    }

    /// 仅展开内置变量，其余 `{{...}}` 与未闭合 `{{` 原样保留（单遍扫描，防二次展开）。
    public static func expandBuiltInsOnly(_ template: String, context: TemplateVariableContext = .live()) -> String {
        guard template.contains("{{") else { return template }
        var output = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else { break }
            let inner = afterOpen[..<close.lowerBound]
            if inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                output += rest[..<open.upperBound]
                rest = afterOpen
                continue
            }
            output += rest[..<open.lowerBound]
            if let spec = parse(inner: inner), let expanded = evaluate(spec, context: context) {
                output += expanded
            } else {
                output += rest[open.lowerBound..<close.upperBound]
            }
            rest = afterOpen[close.upperBound...]
        }
        output += rest
        return output
    }

    /// 将内置变量片段替换为空格，避免 `QuickTokenExtractor` 将 `{{now|yyyy.MM.dd}}` 误判为域名。
    public static func stripBuiltInTokens(_ template: String) -> String {
        guard template.contains("{{") else { return template }
        var output = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else { break }
            let inner = afterOpen[..<close.lowerBound]
            if inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                output += rest[..<open.upperBound]
                rest = afterOpen
                continue
            }
            output += rest[..<open.lowerBound]
            if parse(inner: inner) != nil {
                output += " "
            } else {
                output += rest[open.lowerBound..<close.upperBound]
            }
            rest = afterOpen[close.upperBound...]
        }
        output += rest
        return output
    }

    // MARK: - 内部辅助

    private static func splitNameAndOffset(_ head: String) -> (name: String, offset: TimeOffset?) {
        guard let signIndex = head.firstIndex(where: { $0 == "+" || $0 == "-" }) else {
            return (head, nil)
        }
        let name = String(head[..<signIndex])
        let sign: Int = head[signIndex] == "-" ? -1 : 1
        let tail = head[head.index(after: signIndex)...]
        guard tail.count >= 2, let unitChar = tail.last, let unit = TimeOffset.Unit(rawValue: unitChar) else {
            return (head, nil)
        }
        let digits = tail.dropLast()
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(digits), value <= offsetMaxAmount else {
            return (head, nil)
        }
        return (name, TimeOffset(amount: sign * value, unit: unit))
    }

    private static func gregorianCalendar(timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    private static func applyOffset(_ offset: TimeOffset?, to date: Date, timeZone: TimeZone) -> Date {
        guard let offset else { return date }
        return offset.applying(to: date, calendar: gregorianCalendar(timeZone: timeZone))
    }

    private static func collapseToSingleLine(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var out = ""
        out.reserveCapacity(trimmed.count)
        var pendingSpace = false
        for ch in trimmed {
            if ch.isNewline {
                pendingSpace = true
            } else {
                if pendingSpace {
                    out.append(" ")
                    pendingSpace = false
                }
                out.append(ch)
            }
        }
        return out
    }

    private static func formatDate(_ date: Date, format: String, timeZone: TimeZone, locale: Locale) -> String {
        switch format.lowercased() {
        case "iso":
            return unicodeFormat(date, pattern: "yyyy-MM-dd'T'HH:mm:ssXXX", timeZone: timeZone, locale: locale)
        case "utc":
            return unicodeFormat(date, pattern: "yyyy-MM-dd'T'HH:mm:ss'Z'", timeZone: TimeZone(secondsFromGMT: 0)!, locale: locale)
        case "date":
            return unicodeFormat(date, pattern: "yyyy-MM-dd", timeZone: timeZone, locale: locale)
        case "time":
            return unicodeFormat(date, pattern: "HH:mm:ss", timeZone: timeZone, locale: locale)
        case "compact":
            return unicodeFormat(date, pattern: "yyyyMMdd_HHmmss", timeZone: timeZone, locale: locale)
        case "unix", "ts":
            return String(Int64(date.timeIntervalSince1970))
        case "ms":
            return String(Int64((date.timeIntervalSince1970 * 1000).rounded(.towardZero)))
        default:
            break
        }

        if format.contains("%") {
            return strftimeFormat(date, pattern: format, timeZone: timeZone)
        }
        let normalized = normalizeUnicodePattern(format)
        return unicodeFormat(date, pattern: normalized, timeZone: timeZone, locale: locale)
    }

    private static func unicodeFormat(_ date: Date, pattern: String, timeZone: TimeZone, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = gregorianCalendar(timeZone: timeZone)
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// 将非引号内的 Day.js 常用 token（`YYYY`/`YY`/`DD`/`D`）归一化为 Unicode DateFormatter token，
    /// 避免 `YYYY`（周年）跨年跳变及 `DD`（年积日）输出 353 等常见误用。
    private static func normalizeUnicodePattern(_ pattern: String) -> String {
        var result = ""
        result.reserveCapacity(pattern.count)
        let chars = Array(pattern)
        var i = 0
        var inQuote = false

        while i < chars.count {
            let ch = chars[i]
            if ch == "'" {
                if inQuote && i + 1 < chars.count && chars[i + 1] == "'" {
                    result.append("''")
                    i += 2
                    continue
                }
                inQuote.toggle()
                result.append(ch)
                i += 1
                continue
            }
            if !inQuote && (ch == "Y" || ch == "D") {
                var j = i
                while j < chars.count && chars[j] == ch { j += 1 }
                let count = j - i
                if ch == "Y" && (count == 4 || count == 2) {
                    result += String(repeating: "y", count: count)
                } else if ch == "D" && (count == 2 || count == 1) {
                    result += String(repeating: "d", count: count)
                } else {
                    result += String(repeating: ch, count: count)
                }
                i = j
                continue
            }
            result.append(ch)
            i += 1
        }
        return result
    }

    /// 纯 Swift 实现常用 strftime token（线程安全，不修改全局 C TZ 环境）。
    private static func strftimeFormat(_ date: Date, pattern: String, timeZone: TimeZone) -> String {
        let cal = gregorianCalendar(timeZone: timeZone)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        let year = c.year ?? 1970
        let month = c.month ?? 1
        let day = c.day ?? 1
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = c.second ?? 0
        let weekdaySun0 = ((c.weekday ?? 1) - 1) % 7
        let weekdayMon1 = weekdaySun0 == 0 ? 7 : weekdaySun0
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        let secondsFromGMT = timeZone.secondsFromGMT(for: date)
        let tzSign = secondsFromGMT >= 0 ? "+" : "-"
        let tzAbs = abs(secondsFromGMT)

        var out = ""
        out.reserveCapacity(pattern.count + 16)
        var i = pattern.startIndex
        while i < pattern.endIndex {
            let ch = pattern[i]
            if ch == "%" {
                let next = pattern.index(after: i)
                guard next < pattern.endIndex else {
                    out.append("%")
                    break
                }
                let code = pattern[next]
                switch code {
                case "Y": out += String(format: "%04d", year)
                case "y": out += String(format: "%02d", abs(year) % 100)
                case "m": out += String(format: "%02d", month)
                case "d": out += String(format: "%02d", day)
                case "e": out += String(format: "%2d", day)
                case "H": out += String(format: "%02d", hour)
                case "I": out += String(format: "%02d", hour12)
                case "M": out += String(format: "%02d", minute)
                case "S": out += String(format: "%02d", second)
                case "p": out += hour < 12 ? "AM" : "PM"
                case "s": out += String(Int64(date.timeIntervalSince1970))
                case "z": out += String(format: "%@%02d%02d", tzSign, tzAbs / 3600, (tzAbs % 3600) / 60)
                case "Z": out += timeZone.abbreviation(for: date) ?? "UTC"
                case "a": out += enShortWeekdays[weekdaySun0]
                case "A": out += enFullWeekdays[weekdaySun0]
                case "b": out += enShortMonths[max(0, min(11, month - 1))]
                case "B": out += enFullMonths[max(0, min(11, month - 1))]
                case "F": out += String(format: "%04d-%02d-%02d", year, month, day)
                case "T": out += String(format: "%02d:%02d:%02d", hour, minute, second)
                case "w": out += String(weekdaySun0)
                case "u": out += String(weekdayMon1)
                case "%": out.append("%")
                default:
                    out.append("%")
                    out.append(code)
                }
                i = pattern.index(after: next)
            } else {
                out.append(ch)
                i = pattern.index(after: i)
            }
        }
        return out
    }
}
