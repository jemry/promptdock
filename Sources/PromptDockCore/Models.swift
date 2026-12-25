import Foundation

/// 提示词条目类型。
public enum PromptType: String, Sendable, Equatable, CaseIterable {
    /// 直接粘贴内容。
    case snippet
    /// 与选中文本组合后调用模型（P1）。
    case action
    /// 交给外部脚本处理（P2）。
    case script
}

/// action 类条目的结果处理方式（P1）。
public enum OutputMode: String, Sendable, Equatable {
    case replace, copy, show
    /// 解析为日程或待办，确认后写入系统日历 / 提醒事项（spec 9.9）。
    case schedule
    /// 不调用大模型，直接将选中原文复制到剪贴板。
    case copyRaw = "copy_raw"
    /// 不调用大模型，直接将选中原文归档至 Obsidian 剪藏笔记目录。
    case obsidianClip = "obsidian_clip"
    /// 将选中的单条或多条内容交给模型整理、分类并打开审核工作台存为提示词（spec 9.11）。
    case savePrompt = "save_prompt"

    /// 是否为免大模型本地直出动作。
    public var isLocalAction: Bool {
        self == .copyRaw || self == .obsidianClip
    }

    /// 脚本动作（spec 9.10）支持的输出方式；其余值按默认（replace）处理。
    public var isSupportedByScript: Bool {
        self == .replace || self == .copy || self == .show
    }
}

public struct Prompt: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var type: PromptType
    public var keywords: [String]
    public var tags: [String]
    /// 面板顶部分组 tab（spec 6.2，2026-12-03）；nil 归入 PromptGroups.defaultName。
    public var group: String?
    /// 组内二级分类（tab 下方 chips）；nil 表示组内不分类。
    public var category: String?
    public var content: String
    public var provider: String?
    public var model: String?
    public var system: String?
    public var output: OutputMode?
    /// 脚本动作（spec 9.10）：JavaScript 代码，定义 `transform(text)`；有值时执行不调模型，`content` 为需求描述。
    public var script: String?
    /// 创建与最后修改时间（spec 9.11，可选，ISO-8601 随 prompts.yaml 同步；历史条目为 nil）。
    public var createdAt: Date?
    public var updatedAt: Date?

    /// 是否为本地脚本动作。
    public var isScriptAction: Bool { type == .action && script != nil }

    public init(
        id: String, title: String, type: PromptType = .snippet,
        keywords: [String] = [], tags: [String] = [],
        group: String? = nil, category: String? = nil, content: String,
        provider: String? = nil, model: String? = nil, system: String? = nil, output: OutputMode? = nil,
        script: String? = nil, createdAt: Date? = nil, updatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.type = type
        self.keywords = keywords
        self.tags = tags
        self.group = group
        self.category = category
        self.content = content
        self.provider = provider
        self.model = model
        self.system = system
        self.output = output
        self.script = script
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 面板内新增条目时生成稳定 id：取 title 中的英文字母与数字作 kebab-case，
    /// 中文等其余字符作分隔符；没有可用字符时用 "prompt"，与现有 id 冲突时追加 -2、-3 …
    public static func uniqueID(title: String, existing: Set<String>) -> String {
        let allowed = "abcdefghijklmnopqrstuvwxyz0123456789"
        let base = title.lowercased().map { char -> String in allowed.contains(char) ? String(char) : "-" }.joined()
        let slug = base.split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        var candidate = slug.isEmpty ? "prompt" : slug
        var suffix = 2
        while existing.contains(candidate) {
            candidate = "\(slug.isEmpty ? "prompt" : slug)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}

public struct HotkeySettings: Sendable, Equatable {
    public var promptPanel = "option+space"
    public var actionPanel = "option+shift+space"
    /// 命令页直达快捷键（spec 16.1）：nil = 不注册。
    public var commandPanel: String? = nil
    /// ⌥Space 智能分流（spec 16.1）：默认关闭。
    public var smartDispatch = false
    public init() {}
}

public struct PasteSettings: Sendable, Equatable {
    public var restoreClipboard = true
    public var restoreDelayMs = 500
    public init() {}
}

public struct LLMSettings: Sendable, Equatable {
    public static let allowedEfforts: Set<String> = ["low", "medium", "high", "xhigh", "max"]
    /// 默认使用的服务（providers 中的名字）。
    public var provider = ProviderConfig.defaultAnthropic.name
    /// 命令生成/解释专用服务；nil 表示跟随默认 provider。
    public var commandProvider: String? = nil
    /// Anthropic 官方接口的默认 effort。
    public var effort = "medium"
    public init() {}
}

public enum LLMProtocol: String, Sendable, Equatable {
    case anthropic, openai
}

/// 一个模型服务（spec 9.3）。
public struct ProviderConfig: Sendable, Equatable {
    public var name: String
    public var protocolType: LLMProtocol
    /// anthropic 协议不带 /v1（如 https://api.anthropic.com）；openai 协议按服务商文档（如 https://api.deepseek.com）。
    public var baseURL: URL
    public var model: String
    public var maxTokens: Int?
    public var effort: String?
    /// 合并进请求体的额外字段（JSON 对象），例如 {"thinking": {"type": "disabled"}}。
    public var extraBody: Data?

    public init(name: String, protocolType: LLMProtocol, baseURL: URL, model: String,
                maxTokens: Int? = nil, effort: String? = nil, extraBody: Data? = nil) {
        self.name = name
        self.protocolType = protocolType
        self.baseURL = baseURL
        self.model = model
        self.maxTokens = maxTokens
        self.effort = effort
        self.extraBody = extraBody
    }

    /// 明文 http 且不是本机回环地址：此时不允许发送 API Key。
    public var isInsecureRemote: Bool {
        guard baseURL.scheme?.lowercased() == "http" else { return false }
        let host = (baseURL.host ?? "").lowercased()
        let loopback = host == "localhost" || host.hasSuffix(".localhost") || host == "::1" || host.hasPrefix("127.")
        return !loopback
    }

    /// Anthropic 官方地址才发送 fallbacks、effort 等专属参数，第三方兼容接口可能不认。
    public var isOfficialAnthropic: Bool {
        protocolType == .anthropic && baseURL.host?.lowercased() == "api.anthropic.com"
    }

    public static let defaultAnthropic = ProviderConfig(
        name: "anthropic", protocolType: .anthropic,
        baseURL: URL(string: "https://api.anthropic.com")!, model: "claude-opus-5-5"
    )
}

/// 显式指定的 HTTP 代理；为 nil 时跟随系统代理。
public struct ProxySetting: Sendable, Equatable {
    public var host: String
    public var port: Int
    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// 解析 "http://127.0.0.1:7890" 形式；只支持 http 代理。
    public static func parse(_ text: String) -> ProxySetting? {
        guard let url = URL(string: text), url.scheme?.lowercased() == "http",
              let host = url.host, !host.isEmpty, let port = url.port else { return nil }
        return ProxySetting(host: host, port: port)
    }
}

public struct NetworkSettings: Sendable, Equatable {
    public var proxy: ProxySetting?
    public init() {}
}

/// 词汇表文件拆分方式（spec 9.8）。
public enum VocabularySplit: String, Sendable, Equatable, CaseIterable {
    case none, month, day
}

/// 词汇表配置（spec 9.8）：dir 为 nil 时按 VocabularyLocation 自动解析。
public struct VocabularySettings: Sendable, Equatable {
    public var dir: String?
    public var split: VocabularySplit = .month
    public init() {}
}


/// 终端命令开关（spec 16.1）：默认全部关闭；子开关只在总开关开启时生效。
public struct CommandScanSettings: Sendable, Equatable {
    public var enabled: Bool
    public var scanZshrc: Bool
    public var scanScripts: Bool
    public var scanPastePinboards: Bool
    public var aiGenerate: Bool
    /// 用户自定义的额外 Shell 配置文件（如 ~/.zsh/aliases.zsh、~/.bashrc）
    public var extraShellFiles: [String]
    /// 用户自定义的额外脚本扫描目录（如 ~/bin、~/work/scripts）
    public var extraScriptDirs: [String]

    public static let `default` = CommandScanSettings()

    public init(enabled: Bool = false, scanZshrc: Bool = false, scanScripts: Bool = false,
                scanPastePinboards: Bool = false, aiGenerate: Bool = false,
                extraShellFiles: [String] = [], extraScriptDirs: [String] = []) {
        self.enabled = enabled
        self.scanZshrc = scanZshrc
        self.scanScripts = scanScripts
        self.scanPastePinboards = scanPastePinboards
        self.aiGenerate = aiGenerate
        self.extraShellFiles = extraShellFiles
        self.extraScriptDirs = extraScriptDirs
    }

    public var zshrcActive: Bool { enabled && scanZshrc }
    public var scriptsActive: Bool { enabled && scanScripts }
    public var pastePinboardsActive: Bool { enabled && scanPastePinboards }
    public var aiGenerateActive: Bool { enabled && aiGenerate }
}

/// 划词与结果收藏笔记归档拆分粒度。
public enum ClipArchiveSplit: String, Sendable, Equatable, CaseIterable {
    case topic
    case month
    case day
    case single
}

/// 划词剪藏与笔记归档配置（默认自动关联活跃 Obsidian 库的 剪藏/划词收集/）。
public struct ClipArchiveSettings: Sendable, Equatable {
    public var dir: String?
    public var split: ClipArchiveSplit

    public static let `default` = ClipArchiveSettings()

    public init(dir: String? = nil, split: ClipArchiveSplit = .topic) {
        self.dir = dir
        self.split = split
    }
}

/// 面板顶层页（spec 16.3），与 App 层 PaletteDomain 一一对应。
public enum PanelPage: String, Sendable, Equatable, CaseIterable {
    case commands
    case actions
    case prompts
}

/// 面板无搜索词时的排序方式（spec 7.3）。
public enum EmptyQueryOrder: String, Sendable, Equatable, CaseIterable {
    /// 严格保持设置页 / 配置文件的顺序（默认）。
    case manual
    /// 按 frecency 降序，相同按标题（2026-12-13 之前的行为）。
    case frecency
}

public struct PanelSettings: Sendable, Equatable {
    /// ⌥Space 普通打开时落在的顶层页；nil = 提示词库（历史默认）。
    /// 显式入口（⌥C、promptdock://actions、智能分流带选区）不受影响；
    /// 终端命令功能关闭时一律回落 prompts（spec 16.2：关闭时与引入前一致）。
    public var defaultPage: PanelPage?
    /// 无搜索词时的排序；manual 为默认值，不落盘。命令页「🔥 常用」芯片不受影响。
    public var emptyQueryOrder: EmptyQueryOrder

    public init(defaultPage: PanelPage? = nil, emptyQueryOrder: EmptyQueryOrder = .manual) {
        self.defaultPage = defaultPage
        self.emptyQueryOrder = emptyQueryOrder
    }

    /// 传给 `Matcher.rank(preserveOrderWhenEmpty:)`。
    public var preservesOrderWhenEmpty: Bool { emptyQueryOrder == .manual }

    /// 打开面板时的实际落点：未配置或终端命令功能关闭时回落提示词库。
    public func resolvedDefaultPage(commandsEnabled: Bool) -> PanelPage {
        guard commandsEnabled, let page = defaultPage else { return .prompts }
        return page
    }
}

public struct Settings: Sendable, Equatable {
    public var hotkeys = HotkeySettings()
    public var paste = PasteSettings()
    public var llm = LLMSettings()
    /// 未配置 providers 时内置一个 Anthropic 官方服务。
    public var providers: [String: ProviderConfig] = [ProviderConfig.defaultAnthropic.name: .defaultAnthropic]
    public var network = NetworkSettings()
    /// 调用历史（spec 10）：记录成功动作的输入与输出到本地 SQLite。默认关闭（隐私）。
    public var keepHistory = false
    public var vocabulary = VocabularySettings()
    /// 自然语言日程（spec 9.9）。
    public var schedule = ScheduleSettings()
    public var commands = CommandScanSettings()
    public var clipArchive = ClipArchiveSettings()
    /// 面板行为（spec 16.3）：默认落页等。
    public var panel = PanelSettings()
    public init() {}
}

public struct PromptLibrary: Sendable, Equatable {
    public static let supportedVersion = 1

    public var version: Int
    public var settings: Settings
    public var prompts: [Prompt]

    public init(version: Int = PromptLibrary.supportedVersion, settings: Settings = Settings(), prompts: [Prompt] = []) {
        self.version = version
        self.settings = settings
        self.prompts = prompts
    }
}
