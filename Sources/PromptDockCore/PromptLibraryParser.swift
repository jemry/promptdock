import Foundation
import Yams

/// 解析过程中的非致命问题：对应条目被跳过或字段被忽略，其余内容照常加载。
public struct LoadWarning: Sendable, Equatable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// 致命错误：整个文件无法使用，调用方应保留上一次加载成功的数据。
public enum PromptLibraryError: Error, Equatable {
    /// YAML 语法错误；line 从 1 开始，无法定位时为 nil。
    case syntax(line: Int?, message: String)
    case unsupportedVersion(Int)
    /// 结构不符合预期（例如根节点不是映射、prompts 不是列表）。
    case invalidStructure(String)
    /// 文件不存在或无法读取。
    case unreadable(String)
}

public struct LoadResult: Sendable, Equatable {
    public var library: PromptLibrary
    public var warnings: [LoadWarning]
}

/// 解析 prompts.yaml。规则见 docs/spec.md 第 6.2 节。
public enum PromptLibraryParser {

    private static let rootKeys: Set<String> = ["version", "settings", "prompts"]
    private static let promptKeys: Set<String> = [
        "id", "title", "type", "keywords", "tags", "group", "category",
        "content", "provider", "model", "system", "output", "script",
        "created_at", "updated_at",
    ]
    private static let providerKeys: Set<String> = [
        "protocol", "base_url", "model", "max_tokens", "effort", "extra_body",
    ]

    public static func parse(_ yaml: String) throws -> LoadResult {
        let raw: Any?
        do {
            raw = try Yams.load(yaml: yaml)
        } catch let error as YamlError {
            throw syntaxError(from: error)
        } catch {
            throw PromptLibraryError.syntax(line: nil, message: "\(error)")
        }

        var warnings: [LoadWarning] = []

        guard let raw else {
            return LoadResult(library: PromptLibrary(), warnings: [])
        }
        guard let root = raw as? [String: Any] else {
            throw PromptLibraryError.invalidStructure("根节点必须是映射（key: value 形式）")
        }

        for key in root.keys.sorted() where !rootKeys.contains(key) {
            warnings.append(LoadWarning("忽略未知的顶层字段：\(key)"))
        }

        let version = try parseVersion(root["version"])
        let settings = parseSettings(root["settings"], warnings: &warnings)
        let prompts = try parsePrompts(root["prompts"], warnings: &warnings)

        return LoadResult(
            library: PromptLibrary(version: version, settings: settings, prompts: prompts),
            warnings: warnings
        )
    }

    // MARK: - 各部分

    private static func parseVersion(_ value: Any?) throws -> Int {
        guard let value else { return PromptLibrary.supportedVersion }
        guard let version = value as? Int else {
            throw PromptLibraryError.invalidStructure("version 必须是整数")
        }
        guard version == PromptLibrary.supportedVersion else {
            throw PromptLibraryError.unsupportedVersion(version)
        }
        return version
    }

    private static func parseSettings(_ value: Any?, warnings: inout [LoadWarning]) -> Settings {
        var settings = Settings()
        guard let value else { return settings }
        guard let dict = value as? [String: Any] else {
            warnings.append(LoadWarning("settings 必须是映射，已使用默认设置"))
            return settings
        }

        if let hotkeys = dict["hotkeys"] as? [String: Any] {
            if let v = string(hotkeys["prompt_panel"]) { settings.hotkeys.promptPanel = v }
            if let v = string(hotkeys["action_panel"]) { settings.hotkeys.actionPanel = v }
            if let v = optionalText(hotkeys["command_panel"]) { settings.hotkeys.commandPanel = v }
            if let v = hotkeys["smart_dispatch"] as? Bool { settings.hotkeys.smartDispatch = v }
        }
        if let paste = dict["paste"] as? [String: Any] {
            if let v = paste["restore_clipboard"] as? Bool { settings.paste.restoreClipboard = v }
            if let v = paste["restore_delay_ms"] as? Int, v >= 0 { settings.paste.restoreDelayMs = v }
        }
        if let llm = dict["llm"] as? [String: Any] {
            if llm["model"] != nil {
                warnings.append(LoadWarning("settings.llm.model 已废弃并被忽略：请在 settings.providers 中为每个服务配置 model"))
            }
            if let v = string(llm["provider"]), !v.isEmpty { settings.llm.provider = v }
            if let v = optionalText(llm["command_provider"]) { settings.llm.commandProvider = v }
            if let v = string(llm["effort"]) {
                if LLMSettings.allowedEfforts.contains(v) {
                    settings.llm.effort = v
                } else {
                    warnings.append(LoadWarning("settings.llm.effort「\(v)」无效（可选 low/medium/high/xhigh/max），已使用默认值 medium"))
                }
            }
        }
        if let panel = dict["panel"] as? [String: Any] {
            if let v = string(panel["default_page"]) {
                if let page = PanelPage(rawValue: v) {
                    settings.panel.defaultPage = page
                } else {
                    warnings.append(LoadWarning("settings.panel.default_page「\(v)」无效（可选 commands/actions/prompts），已使用默认值 prompts"))
                }
            }
            if let v = string(panel["empty_query_order"]) {
                if let order = EmptyQueryOrder(rawValue: v) {
                    settings.panel.emptyQueryOrder = order
                } else {
                    warnings.append(LoadWarning("settings.panel.empty_query_order「\(v)」无效（可选 manual/frecency），已使用默认值 manual"))
                }
            }
        }
        if let raw = dict["providers"] {
            if let providers = raw as? [String: Any] {
                settings.providers = parseProviders(providers, warnings: &warnings)
            } else {
                warnings.append(LoadWarning("settings.providers 必须是映射（服务名: 配置），已使用内置的 Anthropic 服务"))
            }
        }
        if settings.providers[settings.llm.provider] == nil {
            warnings.append(LoadWarning("默认服务「\(settings.llm.provider)」未在 settings.providers 中定义，未指定 provider 的动作将无法执行"))
        }
        if let network = dict["network"] as? [String: Any], let v = string(network["proxy"]) {
            if let proxy = ProxySetting.parse(v) {
                settings.network.proxy = proxy
            } else {
                warnings.append(LoadWarning("settings.network.proxy「\(v)」无效（格式如 http://127.0.0.1:7890），已改为跟随系统代理"))
            }
        }
        if let v = dict["keep_history"] as? Bool {
            settings.keepHistory = v
        }
        if let vocabulary = dict["vocabulary"] as? [String: Any] {
            if let v = string(vocabulary["dir"]) {
                let trimmed = v.trimmingCharacters(in: .whitespaces)
                settings.vocabulary.dir = trimmed.isEmpty ? nil : trimmed
            }
            if let v = string(vocabulary["split"]) {
                if let split = VocabularySplit(rawValue: v) {
                    settings.vocabulary.split = split
                } else {
                    warnings.append(LoadWarning("settings.vocabulary.split「\(v)」无效（可选 none/month/day），已按 month 处理"))
                }
            }
        }
        if let schedule = dict["schedule"] as? [String: Any] {
            if let v = optionalText(schedule["calendar"]) { settings.schedule.calendar = v }
            if let v = optionalText(schedule["reminder_list"]) { settings.schedule.reminderList = v }
            if let v = schedule["default_duration"] {
                if let n = v as? Int, n > 0 { settings.schedule.defaultDurationMinutes = n }
                else { warnings.append(LoadWarning("settings.schedule.default_duration 必须是正整数（分钟），已使用默认值 60")) }
            }
            if let v = schedule["alert_minutes"] {
                if let n = v as? Int, n >= 0 || n == ScheduleSettings.noAlert { settings.schedule.alertMinutes = n }
                else { warnings.append(LoadWarning("settings.schedule.alert_minutes 必须是 ≥0 的整数（-1 表示不提醒），已使用默认值 15")) }
            }
        }
        if let cmds = dict["commands"] as? [String: Any] {
            if let v = cmds["enabled"] as? Bool { settings.commands.enabled = v }
            if let v = cmds["scan_zshrc"] as? Bool { settings.commands.scanZshrc = v }
            if let v = cmds["scan_scripts"] as? Bool { settings.commands.scanScripts = v }
            if let v = cmds["scan_paste_pinboards"] as? Bool { settings.commands.scanPastePinboards = v }
            if let v = cmds["ai_generate"] as? Bool { settings.commands.aiGenerate = v }
            if let arr = cmds["extra_shell_files"] as? [Any] {
                settings.commands.extraShellFiles = arr.compactMap { optionalText($0) }
            } else if let s = optionalText(cmds["extra_shell_files"]) {
                settings.commands.extraShellFiles = s.split(whereSeparator: { ",，;；\n".contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if let arr = cmds["extra_script_dirs"] as? [Any] {
                settings.commands.extraScriptDirs = arr.compactMap { optionalText($0) }
            } else if let s = optionalText(cmds["extra_script_dirs"]) {
                settings.commands.extraScriptDirs = s.split(whereSeparator: { ",，;；\n".contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
        }
        if let clip = dict["clip_archive"] as? [String: Any] {
            if let v = optionalText(clip["dir"]) { settings.clipArchive.dir = v }
            if let v = string(clip["split"]), let sp = ClipArchiveSplit(rawValue: v) {
                settings.clipArchive.split = sp
            }
        }
        return settings
    }

    private static func parseProviders(_ dict: [String: Any], warnings: inout [LoadWarning]) -> [String: ProviderConfig] {
        var result: [String: ProviderConfig] = [:]
        for name in dict.keys.sorted() {
            let label = "服务「\(name)」"
            guard let entry = dict[name] as? [String: Any] else {
                warnings.append(LoadWarning("\(label)不是映射，已跳过"))
                continue
            }
            for key in entry.keys.sorted() where !providerKeys.contains(key) {
                warnings.append(LoadWarning("\(label)忽略未知字段：\(key)"))
            }
            guard let rawProtocol = string(entry["protocol"]), let proto = LLMProtocol(rawValue: rawProtocol) else {
                warnings.append(LoadWarning("\(label)的 protocol 必须是 anthropic 或 openai，已跳过"))
                continue
            }
            guard let rawURL = string(entry["base_url"]), let url = URL(string: rawURL),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
                warnings.append(LoadWarning("\(label)的 base_url 无效（需以 http:// 或 https:// 开头），已跳过"))
                continue
            }
            guard let model = string(entry["model"]), !model.isEmpty else {
                warnings.append(LoadWarning("\(label)缺少 model，已跳过"))
                continue
            }

            var provider = ProviderConfig(name: name, protocolType: proto, baseURL: url, model: model)
            if let v = entry["max_tokens"] {
                if let n = v as? Int, n > 0 { provider.maxTokens = n }
                else { warnings.append(LoadWarning("\(label)的 max_tokens 必须是正整数，已忽略")) }
            }
            if let v = string(entry["effort"]) {
                if LLMSettings.allowedEfforts.contains(v) { provider.effort = v }
                else { warnings.append(LoadWarning("\(label)的 effort「\(v)」无效，已忽略")) }
            }
            if let v = entry["extra_body"] {
                if let body = v as? [String: Any], JSONSerialization.isValidJSONObject(body),
                   let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) {
                    provider.extraBody = data
                } else {
                    warnings.append(LoadWarning("\(label)的 extra_body 必须是映射，已忽略"))
                }
            }
            result[name] = provider
        }
        return result
    }

    private static func parsePrompts(_ value: Any?, warnings: inout [LoadWarning]) throws -> [Prompt] {
        guard let value else { return [] }
        guard let list = value as? [Any] else {
            throw PromptLibraryError.invalidStructure("prompts 必须是列表")
        }

        var result: [Prompt] = []
        var seenIDs = Set<String>()

        for (index, item) in list.enumerated() {
            let position = "第 \(index + 1) 条"
            guard let dict = item as? [String: Any] else {
                warnings.append(LoadWarning("\(position)不是映射，已跳过"))
                continue
            }
            guard let id = string(dict["id"]), !id.isEmpty else {
                warnings.append(LoadWarning("\(position)缺少 id，已跳过"))
                continue
            }
            let label = "\(position)（id: \(id)）"
            guard let title = string(dict["title"]), !title.isEmpty else {
                warnings.append(LoadWarning("\(label)缺少 title，已跳过"))
                continue
            }

            var type = PromptType.snippet
            if let rawType = string(dict["type"]) {
                guard let parsed = PromptType(rawValue: rawType) else {
                    warnings.append(LoadWarning("\(label)的 type「\(rawType)」不受支持，已跳过"))
                    continue
                }
                type = parsed
            }

            guard let content = string(dict["content"]), !content.isEmpty else {
                warnings.append(LoadWarning("\(label)缺少 content，已跳过"))
                continue
            }
            guard !seenIDs.contains(id) else {
                warnings.append(LoadWarning("\(label)的 id 与前面的条目重复：\(id)，已跳过"))
                continue
            }

            for key in dict.keys.sorted() where !promptKeys.contains(key) {
                warnings.append(LoadWarning("\(label)忽略未知字段：\(key)"))
            }

            var output: OutputMode?
            if let rawOutput = string(dict["output"]) {
                output = OutputMode(rawValue: rawOutput)
                if output == nil {
                    warnings.append(LoadWarning("\(label)的 output「\(rawOutput)」无效，已忽略"))
                }
            }

            // 脚本动作（spec 9.10）：空脚本视为模型动作；只有 action 能带脚本
            var script: String?
            if let raw = string(dict["script"]), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if type == .action {
                    script = raw
                    if let o = output, !o.isSupportedByScript {
                        warnings.append(LoadWarning("\(label)是脚本动作，output「\(o.rawValue)」不适用，已按 replace 处理"))
                        output = nil
                    }
                } else {
                    warnings.append(LoadWarning("\(label)不是 action，script 字段已忽略"))
                }
            }

            let createdAt = parseTimestamp(dict["created_at"], field: "created_at", label: label, warnings: &warnings)
            let updatedAt = parseTimestamp(dict["updated_at"], field: "updated_at", label: label, warnings: &warnings)

            seenIDs.insert(id)
            result.append(Prompt(
                id: id, title: title, type: type,
                keywords: stringList(dict["keywords"]), tags: stringList(dict["tags"]),
                group: optionalText(dict["group"]), category: optionalText(dict["category"]),
                content: content,
                provider: string(dict["provider"]), model: string(dict["model"]),
                system: string(dict["system"]), output: output, script: script,
                createdAt: createdAt, updatedAt: updatedAt
            ))
        }
        return result
    }

    // MARK: - 工具

    /// 把 YAML 标量统一转成字符串（YAML 会把 42、true 解析成数字和布尔值）。
    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let b as Bool: return b ? "true" : "false"
        case let i as Int: return String(i)
        case let d as Double: return String(d)
        default: return nil
        }
    }

    /// 可选文本字段（group/category）：去首尾空白后为空按未设置处理。
    private static func optionalText(_ value: Any?) -> String? {
        guard let s = string(value) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseTimestamp(
        _ value: Any?, field: String, label: String, warnings: inout [LoadWarning]
    ) -> Date? {
        guard let value else { return nil }
        if let s = value as? String, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        if let date = PromptTimestamp.parse(value) { return date }
        warnings.append(LoadWarning("\(label)的 \(field) 格式无效，已忽略"))
        return nil
    }

    private static func stringList(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.compactMap { string($0) } }
        if let single = string(value) { return [single] }
        return []
    }

    private static func syntaxError(from error: YamlError) -> PromptLibraryError {
        switch error {
        case let .scanner(_, problem, mark, _),
             let .parser(_, problem, mark, _),
             let .composer(_, problem, mark, _):
            return .syntax(line: mark.line, message: problem)
        default:
            return .syntax(line: nil, message: "\(error)")
        }
    }
}
