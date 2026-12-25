import Foundation

/// 设置窗口「模型服务」页的可编辑表单。所有字段都是文本，保存时统一校验。
public struct ProviderForm: Sendable, Equatable {
    public var name: String
    public var protocolType: LLMProtocol
    public var baseURL: String
    public var model: String
    /// 空串表示不设置。
    public var maxTokens: String
    /// 空串表示不设置。
    public var effort: String
    /// JSON 对象文本；空串表示不设置。
    public var extraBody: String

    public init(name: String = "", protocolType: LLMProtocol = .openai, baseURL: String = "",
                model: String = "", maxTokens: String = "", effort: String = "", extraBody: String = "") {
        self.name = name
        self.protocolType = protocolType
        self.baseURL = baseURL
        self.model = model
        self.maxTokens = maxTokens
        self.effort = effort
        self.extraBody = extraBody
    }

    public init(_ p: ProviderConfig) {
        var body = ""
        if let data = p.extraBody, let object = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
            body = String(decoding: pretty, as: UTF8.self)
        }
        self.init(name: p.name, protocolType: p.protocolType, baseURL: p.baseURL.absoluteString, model: p.model,
                  maxTokens: p.maxTokens.map(String.init) ?? "", effort: p.effort ?? "", extraBody: body)
    }

    /// 服务名同时用作 YAML 键和钥匙串账户名，只允许字母、数字、- 和 _。
    public static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public func validated() throws -> ProviderConfig {
        let name = self.name.trimmingCharacters(in: .whitespaces)
        guard Self.isValidName(name) else {
            throw SettingsWriterError("服务名只能包含字母、数字、- 和 _")
        }
        let rawURL = baseURL.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: rawURL), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else {
            throw SettingsWriterError("「\(name)」的地址需以 http:// 或 https:// 开头")
        }
        let model = self.model.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else { throw SettingsWriterError("「\(name)」缺少模型名") }

        var config = ProviderConfig(name: name, protocolType: protocolType, baseURL: url, model: model)
        let tokens = maxTokens.trimmingCharacters(in: .whitespaces)
        if !tokens.isEmpty {
            guard let n = Int(tokens), n > 0 else { throw SettingsWriterError("「\(name)」的 max_tokens 必须是正整数") }
            config.maxTokens = n
        }
        if !effort.isEmpty {
            guard LLMSettings.allowedEfforts.contains(effort) else { throw SettingsWriterError("「\(name)」的 effort 无效") }
            config.effort = effort
        }
        let body = extraBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)), object is [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
                throw SettingsWriterError("「\(name)」的附加参数必须是 JSON 对象，例如 {\"thinking\": {\"type\": \"disabled\"}}")
            }
            config.extraBody = data
        }
        return config
    }
}

/// 设置窗口「通用」页的可编辑表单。
public struct GeneralForm: Sendable, Equatable {
    public var promptPanel: String
    public var actionPanel: String
    public var commandPanel: String
    public var smartDispatch: Bool
    /// ⌥Space 普通打开时落在的顶层页（spec 16.3）；prompts = 历史默认。
    public var panelDefaultPage: PanelPage
    /// 面板无搜索词时的排序（spec 7.3）。
    public var emptyQueryOrder: EmptyQueryOrder
    public var restoreClipboard: Bool
    public var restoreDelayMs: Int
    public var effort: String
    /// ⌘K 命令生成/解释专用服务；空 = 跟随默认服务。
    public var commandProvider: String
    /// 空串表示跟随系统代理。
    public var proxy: String
    /// 词汇表目录（spec 9.8）：空串表示自动。
    public var vocabularyDir: String
    public var vocabularySplit: VocabularySplit
    /// 日程（spec 9.9）：默认日历 / 清单，空串 = 系统默认。
    public var scheduleCalendar: String
    public var scheduleReminderList: String
    public var scheduleDuration: Int
    /// 提前提醒分钟数，ScheduleSettings.noAlert = 不提醒。
    public var scheduleAlert: Int
    public var clipArchiveDir: String
    public var clipArchiveSplit: ClipArchiveSplit
    public var commandsEnabled: Bool
    public var scanZshrc: Bool
    public var scanScripts: Bool
    public var scanPastePinboards: Bool
    public var aiGenerate: Bool
    public var extraShellFiles: String
    public var extraScriptDirs: String
    public var keepHistory: Bool

    public init(_ s: Settings) {
        promptPanel = s.hotkeys.promptPanel
        actionPanel = s.hotkeys.actionPanel
        commandPanel = s.hotkeys.commandPanel ?? ""
        smartDispatch = s.hotkeys.smartDispatch
        panelDefaultPage = s.panel.defaultPage ?? .prompts
        emptyQueryOrder = s.panel.emptyQueryOrder
        restoreClipboard = s.paste.restoreClipboard
        restoreDelayMs = s.paste.restoreDelayMs
        effort = s.llm.effort
        commandProvider = s.llm.commandProvider ?? ""
        proxy = s.network.proxy.map { "http://\($0.host):\($0.port)" } ?? ""
        vocabularyDir = s.vocabulary.dir ?? ""
        vocabularySplit = s.vocabulary.split
        scheduleCalendar = s.schedule.calendar ?? ""
        scheduleReminderList = s.schedule.reminderList ?? ""
        scheduleDuration = s.schedule.defaultDurationMinutes
        scheduleAlert = s.schedule.alertMinutes
        clipArchiveDir = s.clipArchive.dir ?? ""
        clipArchiveSplit = s.clipArchive.split
        commandsEnabled = s.commands.enabled
        scanZshrc = s.commands.scanZshrc
        scanScripts = s.commands.scanScripts
        scanPastePinboards = s.commands.scanPastePinboards
        aiGenerate = s.commands.aiGenerate
        extraShellFiles = s.commands.extraShellFiles.joined(separator: ", ")
        extraScriptDirs = s.commands.extraScriptDirs.joined(separator: ", ")
        keepHistory = s.keepHistory
    }

    public func apply(to s: inout Settings) throws {
        let prompt = promptPanel.trimmingCharacters(in: .whitespaces)
        let action = actionPanel.trimmingCharacters(in: .whitespaces)
        let promptSpec: HotkeySpec
        let actionSpec: HotkeySpec
        do { promptSpec = try HotkeySpec.parse(prompt) } catch {
            throw SettingsWriterError("提示词面板快捷键「\(prompt)」无效：\(error)")
        }
        do { actionSpec = try HotkeySpec.parse(action) } catch {
            throw SettingsWriterError("动作面板快捷键「\(action)」无效：\(error)")
        }
        guard promptSpec != actionSpec else { throw SettingsWriterError("两个快捷键不能相同") }
        guard restoreDelayMs >= 0 else { throw SettingsWriterError("恢复剪贴板延迟不能为负数") }
        guard LLMSettings.allowedEfforts.contains(effort) else { throw SettingsWriterError("effort 无效") }
        guard scheduleDuration > 0 else { throw SettingsWriterError("日程默认时长必须大于 0 分钟") }
        guard scheduleAlert >= 0 || scheduleAlert == ScheduleSettings.noAlert else {
            throw SettingsWriterError("日程提前提醒分钟数无效")
        }

        var proxySetting: ProxySetting?
        let rawProxy = proxy.trimmingCharacters(in: .whitespaces)
        if !rawProxy.isEmpty {
            guard let p = ProxySetting.parse(rawProxy) else {
                throw SettingsWriterError("代理格式应为 http://127.0.0.1:7890，留空表示跟随系统代理")
            }
            proxySetting = p
        }

        let cmdRaw = commandPanel.trimmingCharacters(in: .whitespaces)
        if !cmdRaw.isEmpty {
            let cmdSpec: HotkeySpec
            do { cmdSpec = try HotkeySpec.parse(cmdRaw) } catch {
                throw SettingsWriterError("终端命令面板快捷键「\(cmdRaw)」无效：\(error)")
            }
            if cmdSpec == promptSpec || cmdSpec == actionSpec {
                throw SettingsWriterError("终端命令面板快捷键不能与其他面板快捷键相同")
            }
        }
        s.llm.commandProvider = commandProvider.trimmingCharacters(in: .whitespaces).isEmpty ? nil : commandProvider.trimmingCharacters(in: .whitespaces)
        s.hotkeys.promptPanel = prompt
        s.hotkeys.actionPanel = action
        s.hotkeys.commandPanel = cmdRaw.isEmpty ? nil : cmdRaw
        s.hotkeys.smartDispatch = smartDispatch
        // 提示词库是历史默认，选它不落盘，保持配置整洁
        s.panel.defaultPage = panelDefaultPage == .prompts ? nil : panelDefaultPage
        s.panel.emptyQueryOrder = emptyQueryOrder
        s.paste.restoreClipboard = restoreClipboard
        s.paste.restoreDelayMs = restoreDelayMs
        s.llm.effort = effort
        s.network.proxy = proxySetting
        let dir = vocabularyDir.trimmingCharacters(in: .whitespaces)
        s.vocabulary.dir = dir.isEmpty ? nil : dir
        s.vocabulary.split = vocabularySplit
        let calendar = scheduleCalendar.trimmingCharacters(in: .whitespaces)
        let list = scheduleReminderList.trimmingCharacters(in: .whitespaces)
        s.schedule.calendar = calendar.isEmpty ? nil : calendar
        s.schedule.reminderList = list.isEmpty ? nil : list
        s.schedule.defaultDurationMinutes = scheduleDuration
        s.schedule.alertMinutes = scheduleAlert
        let cDir = clipArchiveDir.trimmingCharacters(in: .whitespaces)
        s.clipArchive.dir = cDir.isEmpty ? nil : cDir
        s.clipArchive.split = clipArchiveSplit
        s.commands.enabled = commandsEnabled
        s.commands.scanZshrc = scanZshrc
        s.commands.scanScripts = scanScripts
        s.commands.scanPastePinboards = scanPastePinboards
        s.commands.aiGenerate = aiGenerate
        s.commands.extraShellFiles = Self.parsePathList(extraShellFiles)
        s.commands.extraScriptDirs = Self.parsePathList(extraScriptDirs)
        s.keepHistory = keepHistory
    }

    private static func parsePathList(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for part in raw.split(whereSeparator: { ",，;；\n".contains($0) }) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                out.append(trimmed)
            }
        }
        return out
    }
}

/// 把服务表单列表合并进设置。
public enum ProviderListValidator {
    public static func apply(_ forms: [ProviderForm], defaultProvider: String, to s: inout Settings) throws {
        var result: [String: ProviderConfig] = [:]
        for form in forms {
            let config = try form.validated()
            guard result[config.name] == nil else { throw SettingsWriterError("服务名「\(config.name)」重复") }
            result[config.name] = config
        }
        guard result[defaultProvider] != nil else {
            throw SettingsWriterError("请选择一个默认服务")
        }
        s.providers = result
        s.llm.provider = defaultProvider
    }
}

/// 设置窗口「提示词」页的可编辑表单。未改动的条目转回 Prompt 必须与原值完全相同，避免无谓重写。
public struct PromptForm: Sendable, Equatable {
    public var id: String
    public var title: String
    public var type: PromptType
    /// 逗号分隔（中英文逗号均可）。
    public var keywords: String
    public var tags: String
    public var content: String
    /// 空串表示使用默认服务。
    public var provider: String
    /// 空串表示使用服务的默认模型。
    public var model: String
    /// nil 表示默认（replace）。
    public var output: OutputMode?
    /// 空串表示不设置。
    public var system: String
    /// 分组（spec 6.2）：空串或「常用」表示默认组，不落盘。
    public var group: String
    /// 组内分类：空串表示不分类；分组为默认组时忽略。
    public var category: String
    /// 处理方式为本地脚本（spec 9.10）；仅 action 有效，关掉后保存时丢弃 script。
    public var usesScript: Bool
    public var script: String
    /// 保留原有时间戳（未改动条目往返完全相等；保存时对改动条目刷新 updatedAt）。
    public var createdAt: Date?
    public var updatedAt: Date?

    public init(id: String, title: String = "", type: PromptType = .snippet, keywords: String = "", tags: String = "",
                content: String = "", provider: String = "", model: String = "", output: OutputMode? = nil, system: String = "",
                group: String = "", category: String = "", usesScript: Bool = false, script: String = "",
                createdAt: Date? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.type = type
        self.keywords = keywords
        self.tags = tags
        self.content = content
        self.provider = provider
        self.model = model
        self.output = output
        self.system = system
        self.group = group
        self.category = category
        self.usesScript = usesScript
        self.script = script
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(_ p: Prompt) {
        self.init(id: p.id, title: p.title, type: p.type,
                  keywords: p.keywords.joined(separator: ", "), tags: p.tags.joined(separator: ", "),
                  content: p.content, provider: p.provider ?? "", model: p.model ?? "",
                  output: p.output, system: p.system ?? "",
                  group: p.group ?? "", category: p.category ?? "",
                  usesScript: p.script != nil, script: p.script ?? "",
                  createdAt: p.createdAt, updatedAt: p.updatedAt)
    }

    public static func splitList(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public func validated(providers: Set<String>) throws -> Prompt {
        let id = self.id.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { throw SettingsWriterError("提示词 id 不能为空") }
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SettingsWriterError("提示词「\(id)」缺少标题")
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsWriterError("提示词「\(title)」缺少内容")
        }
        let isScript = type == .action && usesScript
        if isScript, !ScriptGenerator.definesTransform(script) {
            throw SettingsWriterError("脚本动作「\(title)」缺少 transform 函数")
        }
        if !isScript, !provider.isEmpty, !providers.contains(provider) {
            throw SettingsWriterError("提示词「\(title)」使用的服务「\(provider)」不存在，请改选其他服务")
        }
        let model = self.model.trimmingCharacters(in: .whitespaces)
        // 分组：空或「常用」= 默认组（不落盘、分类清空），「收藏」是收藏 tab 的保留名
        let groupName = self.group.trimmingCharacters(in: .whitespaces)
        guard groupName != PromptGroups.favoritesName else {
            throw SettingsWriterError("提示词「\(title)」的分组不能叫「\(PromptGroups.favoritesName)」（保留名）")
        }
        let group = groupName.isEmpty || groupName == PromptGroups.defaultName ? nil : groupName
        let categoryName = self.category.trimmingCharacters(in: .whitespaces)
        let category = group == nil || categoryName.isEmpty ? nil : categoryName
        return Prompt(id: id, title: title, type: type,
                      keywords: Self.splitList(keywords), tags: Self.splitList(tags),
                      group: group, category: category, content: content,
                      provider: provider.isEmpty ? nil : provider, model: model.isEmpty ? nil : model,
                      system: system.isEmpty ? nil : system,
                      output: isScript && output.map({ !$0.isSupportedByScript }) == true ? nil : output,
                      script: isScript ? script : nil,
                      createdAt: createdAt, updatedAt: updatedAt)
    }
}

public enum PromptListValidator {
    public static func validate(_ forms: [PromptForm], providers: Set<String>) throws -> [Prompt] {
        var seen = Set<String>()
        return try forms.map { form in
            let prompt = try form.validated(providers: providers)
            guard seen.insert(prompt.id).inserted else { throw SettingsWriterError("提示词 id「\(prompt.id)」重复") }
            return prompt
        }
    }
}
