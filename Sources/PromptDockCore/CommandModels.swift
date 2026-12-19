import Foundation

public enum CommandSourceKind: String, Codable, Sendable, Equatable {
    case autoZshrc = "auto_zshrc"
    case autoScript = "auto_script"
    case pinboard = "pinboard"
    case custom = "custom"
    case aiArchived = "ai_archived"
    case aiCandidate = "ai_candidate"
}

public struct QuickCopyToken: Codable, Sendable, Equatable, Hashable {
    public var label: String
    public var value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct CommandParam: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { name }

    public var name: String
    public var defaultValue: String

    public init(name: String, defaultValue: String = "") {
        self.name = name
        self.defaultValue = defaultValue
    }
}

public struct CommandItem: Codable, Identifiable, Sendable, Equatable, Hashable {
    public var id: String
    public var sourceKind: CommandSourceKind
    public var sourceLabel: String
    public var title: String
    public var cmd: String
    public var category: String
    public var keywords: [String]
    public var desc: String
    public var comment: String
    public var explain: String?
    public var params: [CommandParam]
    public var sensitive: Bool
    public var hidden: Bool
    public var warn: Bool
    public var quickTokens: [QuickCopyToken]

    public init(
        id: String,
        sourceKind: CommandSourceKind,
        sourceLabel: String,
        title: String,
        cmd: String,
        category: String,
        keywords: [String] = [],
        desc: String = "",
        comment: String = "",
        explain: String? = nil,
        params: [CommandParam]? = nil,
        sensitive: Bool = false,
        hidden: Bool = false,
        warn: Bool = false,
        quickTokens: [QuickCopyToken]? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceLabel = sourceLabel
        self.title = title
        self.cmd = cmd
        self.category = category
        self.keywords = keywords
        self.desc = desc
        self.comment = comment
        self.explain = explain
        self.sensitive = sensitive
        self.hidden = hidden
        self.warn = warn
        self.params = params ?? (sensitive ? [] : CommandParameterParser.extract(from: cmd))
        self.quickTokens = quickTokens ?? QuickTokenExtractor.extract(
            title: title, desc: desc, comment: comment, cmd: cmd, sensitive: sensitive
        )
    }

    public var isAutoSource: Bool {
        sourceKind == .autoZshrc || sourceKind == .autoScript || sourceKind == .pinboard
    }

    /// 映射为虚拟 Prompt 以统一走 Matcher / Frecency / FavoritesStore。
    /// 敏感凭据正文强制置空，避免密码明文字符参与模糊检索泄露；同时将速拷胶囊（IP/端口/域名）与本地备注纳入关键词，支持按服务器 IP 或环境名秒搜。
    public func toVirtualPrompt() -> Prompt {
        let groupName = (category == PromptGroups.credentialsGroupName || sensitive)
            ? PromptGroups.credentialsGroupName
            : PromptGroups.commandsGroupName
        var allKeywords = keywords
        for tok in quickTokens where !tok.value.isEmpty {
            allKeywords.append(tok.value)
        }
        if !desc.isEmpty { allKeywords.append(desc) }
        if !comment.isEmpty { allKeywords.append(comment) }
        return Prompt(
            id: id,
            title: title,
            type: .snippet,
            keywords: allKeywords,
            tags: [category],
            group: groupName,
            category: category,
            content: sensitive ? "" : cmd
        )
    }
}

// MARK: - 文件读写（spec 16.5）

extension CommandItem {
    enum CodingKeys: String, CodingKey {
        case id, sourceKind, sourceLabel, title, cmd, category, keywords, desc, comment, explain
        case sensitive, hidden, warn
    }

    /// 宽松解码：只要求 id、title、cmd；其余字段取默认值。派生字段（参数、速拷胶囊）不读，按内容重建。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            sourceKind: try c.decodeIfPresent(CommandSourceKind.self, forKey: .sourceKind) ?? .custom,
            sourceLabel: try c.decodeIfPresent(String.self, forKey: .sourceLabel) ?? "自定义",
            title: try c.decode(String.self, forKey: .title),
            cmd: try c.decode(String.self, forKey: .cmd),
            category: try c.decodeIfPresent(String.self, forKey: .category) ?? ShellCommandScanner.uncategorizedName,
            keywords: try c.decodeIfPresent([String].self, forKey: .keywords) ?? [],
            desc: try c.decodeIfPresent(String.self, forKey: .desc) ?? "",
            comment: try c.decodeIfPresent(String.self, forKey: .comment) ?? "",
            explain: try c.decodeIfPresent(String.self, forKey: .explain),
            sensitive: try c.decodeIfPresent(Bool.self, forKey: .sensitive) ?? false,
            hidden: try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false,
            warn: try c.decodeIfPresent(Bool.self, forKey: .warn) ?? false
        )
    }

    /// 只写用户数据，默认值与派生字段不写。
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        if sourceKind != .custom { try c.encode(sourceKind, forKey: .sourceKind) }
        try c.encode(sourceLabel, forKey: .sourceLabel)
        try c.encode(title, forKey: .title)
        try c.encode(cmd, forKey: .cmd)
        try c.encode(category, forKey: .category)
        if !keywords.isEmpty { try c.encode(keywords, forKey: .keywords) }
        if !desc.isEmpty { try c.encode(desc, forKey: .desc) }
        if !comment.isEmpty { try c.encode(comment, forKey: .comment) }
        try c.encodeIfPresent(explain, forKey: .explain)
        if sensitive { try c.encode(true, forKey: .sensitive) }
        if hidden { try c.encode(true, forKey: .hidden) }
        if warn { try c.encode(true, forKey: .warn) }
    }
}

public struct CommandOverride: Codable, Sendable, Equatable {
    public var title: String?
    public var cmd: String?
    public var category: String?
    public var keywords: [String]?
    public var desc: String?
    public var comment: String?
    public var hidden: Bool?
    public var paramDefaults: [String: String]?
    /// 手工标记/解除敏感（读取器按标题与看板名自动判定之外的人工兜底，2026-12-12）。
    /// 标记后参数被剥离、外发拦截、副标题打码；Paste 内容本身不变。
    public var sensitive: Bool?

    public init(
        title: String? = nil,
        cmd: String? = nil,
        category: String? = nil,
        keywords: [String]? = nil,
        desc: String? = nil,
        comment: String? = nil,
        hidden: Bool? = nil,
        paramDefaults: [String: String]? = nil,
        sensitive: Bool? = nil
    ) {
        self.title = title
        self.cmd = cmd
        self.category = category
        self.keywords = keywords
        self.desc = desc
        self.comment = comment
        self.hidden = hidden
        self.paramDefaults = paramDefaults
        self.sensitive = sensitive
    }
}

extension CommandOverride {
    /// 设置页保存编辑时生成覆盖层（spec 16.5）：只写本次改动的字段，保留已有覆盖；
    /// Paste 条目不写命令原文。没有任何覆盖时返回 nil。
    /// - Parameters:
    ///   - shown: 编辑前显示的条目（已应用原覆盖层）。
    ///   - edited: 编辑后的条目。
    public static func updated(_ existing: CommandOverride?, from shown: CommandItem, to edited: CommandItem) -> CommandOverride? {
        var ov = existing ?? CommandOverride()
        if edited.title != shown.title { ov.title = edited.title }
        if edited.cmd != shown.cmd, shown.sourceKind != .pinboard { ov.cmd = edited.cmd }
        if shown.sourceKind == .pinboard { ov.cmd = nil }
        if edited.category != shown.category { ov.category = edited.category }
        if edited.keywords != shown.keywords { ov.keywords = edited.keywords }
        if edited.desc != shown.desc { ov.desc = edited.desc }
        if edited.comment != shown.comment { ov.comment = edited.comment }
        if edited.hidden != shown.hidden { ov.hidden = edited.hidden }
        if edited.sensitive != shown.sensitive { ov.sensitive = edited.sensitive }
        return ov == CommandOverride() ? nil : ov
    }
}

/// 双向兼容 `<param>` 与 `{{param}}` 参数占位符提取及渲染，同时支持内置变量（spec 8.6 / 16.3）。
public enum CommandParameterParser {
    private static let angleRegex = try! NSRegularExpression(pattern: #"<([A-Za-z0-9_.\-]+)>"#)
    private static let braceInnerRegex = try! NSRegularExpression(pattern: #"^\s*([A-Za-z0-9_.\-]+)(?::([^}]*))?\s*$"#)
    private static let anglePrefixRegex = try! NSRegularExpression(pattern: #"^<([A-Za-z0-9_.\-]+)>"#)

    public static func extract(from template: String, defaults: [String: String] = [:]) -> [CommandParam] {
        let ns = template as NSString
        let range = NSRange(location: 0, length: ns.length)
        var seen = Set<String>()
        var out: [CommandParam] = []

        for m in angleRegex.matches(in: template, range: range) {
            let name = ns.substring(with: m.range(at: 1))
            if seen.insert(name).inserted {
                out.append(CommandParam(name: name, defaultValue: defaults[name] ?? ""))
            }
        }

        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else { break }
            let inner = afterOpen[..<close.lowerBound]
            if inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                rest = afterOpen
                continue
            }
            if TemplateVariables.parse(inner: inner) != nil {
                rest = afterOpen[close.upperBound...]
                continue
            }
            let innerStr = String(inner)
            let innerNS = innerStr as NSString
            if let m = braceInnerRegex.firstMatch(in: innerStr, range: NSRange(location: 0, length: innerNS.length)) {
                let name = innerNS.substring(with: m.range(at: 1))
                let inlineDef = m.range(at: 2).location != NSNotFound ? innerNS.substring(with: m.range(at: 2)) : ""
                if seen.insert(name).inserted {
                    out.append(CommandParam(name: name, defaultValue: defaults[name] ?? inlineDef))
                }
            }
            rest = afterOpen[close.upperBound...]
        }
        return out
    }

    /// 单遍扫描同时替换内置变量（`{{now|格式}}` 等）与手工参数（`<param>` / `{{param}}` / `{{param:默认值}}`），
    /// 保证参数值与剪贴板内容不会被二次展开。
    /// 取值顺序：用户填写 → 参数默认值（含覆盖层改过的默认值）→ 保留为 `<name>`。
    public static func resolve(
        _ template: String,
        params: [CommandParam],
        values: [String: String],
        context: TemplateVariableContext = .live()
    ) -> String {
        let byName = Dictionary(params.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        func effective(_ name: String) -> String? {
            guard let p = byName[name] else { return nil }
            let userVal = values[name]?.trimmingCharacters(in: .whitespaces) ?? ""
            if !userVal.isEmpty { return userVal }
            return p.defaultValue.isEmpty ? "<\(name)>" : p.defaultValue
        }

        var out = ""
        out.reserveCapacity(template.count)
        var idx = template.startIndex
        while idx < template.endIndex {
            let ch = template[idx]
            if ch == "{", template[idx...].hasPrefix("{{") {
                let afterOpen = template.index(idx, offsetBy: 2)
                if let close = template[afterOpen...].range(of: "}}") {
                    let inner = template[afterOpen..<close.lowerBound]
                    if !inner.contains(where: { $0.isNewline || $0 == "{" || $0 == "}" }) {
                        if let spec = TemplateVariables.parse(inner: inner) {
                            let expanded = TemplateVariables.evaluate(spec, context: context)
                            out += expanded ?? String(template[idx..<close.upperBound])
                            idx = close.upperBound
                            continue
                        }
                        if !byName.isEmpty {
                            let innerStr = String(inner)
                            let innerNS = innerStr as NSString
                            if let m = braceInnerRegex.firstMatch(in: innerStr, range: NSRange(location: 0, length: innerNS.length)) {
                                let name = innerNS.substring(with: m.range(at: 1))
                                if let value = effective(name) {
                                    out += value
                                    idx = close.upperBound
                                    continue
                                }
                            }
                        }
                        out += template[idx..<close.upperBound]
                        idx = close.upperBound
                        continue
                    }
                }
                out += "{{"
                idx = afterOpen
                continue
            }
            if ch == "<", !byName.isEmpty {
                let tail = String(template[idx...])
                let tailNS = tail as NSString
                if let m = anglePrefixRegex.firstMatch(in: tail, range: NSRange(location: 0, length: tailNS.length)) {
                    let name = tailNS.substring(with: m.range(at: 1))
                    if let value = effective(name) {
                        out += value
                        let matched = tailNS.substring(with: m.range(at: 0))
                        idx = template.index(idx, offsetBy: matched.count)
                        continue
                    }
                }
            }
            out.append(ch)
            idx = template.index(after: idx)
        }
        return out
    }
}

/// 模型服务常用预设模板（覆盖 localhost 本地模型与 GLM/DeepSeek 第三方云端模型）。
public struct ProviderPreset: Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var suggestedName: String
    public var protocolType: LLMProtocol
    public var baseURL: String
    public var model: String
    public var extraBody: String
    public var requiresAPIKey: Bool

    public static let builtIn: [ProviderPreset] = [
        ProviderPreset(
            id: "glm-openai",
            label: "智谱 GLM (极速关思考)",
            suggestedName: "glm-air",
            protocolType: .openai,
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            model: "glm-4.5-air",
            extraBody: "{\n  \"thinking\": {\n    \"type\": \"disabled\"\n  }\n}",
            requiresAPIKey: true
        ),
        ProviderPreset(
            id: "glm-anthropic",
            label: "智谱 GLM (Anthropic协议)",
            suggestedName: "glm-coding",
            protocolType: .anthropic,
            baseURL: "https://open.bigmodel.cn/api/anthropic",
            model: "glm-4.6",
            extraBody: "",
            requiresAPIKey: true
        ),
        ProviderPreset(
            id: "deepseek",
            label: "DeepSeek 官方",
            suggestedName: "deepseek",
            protocolType: .openai,
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            extraBody: "",
            requiresAPIKey: true
        ),
        ProviderPreset(
            id: "local-ollama",
            label: "本机 Ollama (localhost)",
            suggestedName: "local-ollama",
            protocolType: .openai,
            baseURL: "http://localhost:11434/v1",
            model: "qwen2.5-coder:14b",
            extraBody: "",
            requiresAPIKey: false
        ),
        ProviderPreset(
            id: "local-litellm",
            label: "本机 LiteLLM (:4000)",
            suggestedName: "local-litellm",
            protocolType: .openai,
            baseURL: "http://127.0.0.1:4000/v1",
            model: "gpt-4o-mini",
            extraBody: "",
            requiresAPIKey: false
        ),
    ]
}
