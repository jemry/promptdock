import Foundation

/// 复用 `LLMRequestBuilder` + `LLMClient` 提供自然语言生成命令、单条命令参数拆解解释（严格拦截敏感凭据）及模型连通性测速。
public enum CommandAIService {
    public static func resolveCommandTarget(settings: Settings) throws(LLMError) -> LLMTarget {
        let name = settings.llm.commandProvider ?? settings.llm.provider
        guard let provider = settings.providers[name] else {
            throw LLMError("服务「\(name)」未在 settings.providers 中定义")
        }
        return LLMTarget(provider: provider, model: provider.model)
    }

    /// ⌘K（spec 16.6）：只发送搜索框中的文字，不附带任何本机命令。
    public static func buildSuggestPrompts(query: String) -> (system: String, user: String) {
        let system = """
        你是 macOS (Apple Silicon, zsh) 命令行专家。根据用户的自然语言描述，生成简洁、安全、兼容 macOS BSD/zsh 的命令，可变参数用 `<param>` 占位。
        只输出严格合法的 JSON 数组（1~3 项），不要任何额外解释或代码块以外的文字，每项格式：
        [{"title":"中文短标题(≤16字)","cmd":"shell命令","desc":"一句话用途","explain":"逐参数简明解释","warn":false}]
        会删除、覆盖、强制终止或提权的命令，warn 必须为 true。
        """
        return (system, query)
    }

    public static func parseSuggestedCandidates(rawOutput: String, query: String) throws -> [CommandItem] {
        var text = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fenceStart = text.range(of: "["), let fenceEnd = text.range(of: "]", options: .backwards), fenceEnd.lowerBound > fenceStart.lowerBound {
            text = String(text[fenceStart.lowerBound...fenceEnd.lowerBound])
        }
        guard let data = text.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw LLMError("AI 未返回合法的命令 JSON 数组")
        }
        let ts = Int(Date().timeIntervalSince1970)
        var out: [CommandItem] = []
        for (idx, obj) in arr.prefix(3).enumerated() {
            guard let cmd = (obj["cmd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty else { continue }
            let title = ((obj["title"] as? String) ?? String(cmd.prefix(20))).trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = ((obj["desc"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let explain = ((obj["explain"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // 模型的 warn 与本地规则取并集（spec 16.6）
            let isWarn = ((obj["warn"] as? Bool) ?? false) || CommandDanger.isDangerous(cmd)
            out.append(CommandItem(
                id: "ai:\(ts):\(idx)",
                sourceKind: .aiCandidate,
                sourceLabel: "AI 实时生成",
                title: title,
                cmd: cmd,
                category: "AI生成",
                keywords: ShellCommandScanner.tokenizeKeywords(query),
                desc: desc,
                comment: explain,
                explain: explain,
                sensitive: false,
                hidden: false,
                warn: isWarn
            ))
        }
        guard !out.isEmpty else {
            throw LLMError("AI 未返回有效命令候选")
        }
        return out
    }

    /// ⌘E 的处理方式（spec 16.6）。
    public enum ExplainPlan: Sendable, Equatable {
        /// 不发请求，在本地显示这段说明。
        case local(String)
        case request(system: String, user: String)
    }

    /// 按条目来源决定是否外发，不按命令文本匹配（填参后的文本与目录不一致也不会绕过）。
    /// - Parameter resolvedText: 填好参数后的命令文本；只有普通命令会被发送，且只发送这段文本。
    public static func planExplain(item: CommandItem, resolvedText: String) -> ExplainPlan {
        if item.sensitive || item.sourceKind == .pinboard {
            let lines = ["🔒 Paste 看板与凭据条目只在本机显示，不发送给模型", item.desc, item.comment]
            return .local(lines.filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        if item.sourceKind == .autoZshrc {
            // 模型不认识本机的别名和函数，发了也没有意义
            let lines = ["📄 本机定义（未发送给模型）", item.title, item.desc, item.comment]
            return .local(lines.filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        let system = """
        你是 macOS zsh 命令行拆解助手。请用简明清晰的中文要点拆解用户给出的命令：
        1. 一句话总作用；
        2. 逐个拆解关键子命令与 flag 参数含义；
        3. 最后一行标明安全等级（`✅ 只读安全` 或 `⚠️ 会修改状态/文件，请核对参数后执行`）。
        控制在 150 字以内，不要寒暄。
        """
        let text = resolvedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .request(system: system, user: "请拆解命令：\n`\(text)`")
    }

    /// 测速与连通性验证（供「设置 -> 模型服务 -> ⚡ 测试连通性」调用）。
    public static func pingProvider(
        provider: ProviderConfig,
        apiKey: String?,
        proxy: ProxySetting?
    ) async throws -> (latencyMs: Int, sample: String) {
        let start = Date()
        var firstLatencyMs: Int?
        var collected = ""
        var pingProvider = provider
        pingProvider.maxTokens = 24
        let rendered = RenderedAction(system: "Reply with OK only.", userMessage: "ping", output: .show)
        let target = LLMTarget(provider: pingProvider, model: provider.model)
        let urlReq = try LLMRequestBuilder.build(rendered, target: target, apiKey: apiKey, defaultEffort: "low")
        let stream = LLMClient.stream(urlReq, protocol: provider.protocolType) {
            LLMClient.sessionConfiguration(proxy: proxy)
        }
        for try await event in stream {
            if case .text(let chunk) = event {
                if firstLatencyMs == nil {
                    firstLatencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
                }
                collected += chunk
                if collected.count >= 24 { break }
            }
        }
        let ms = firstLatencyMs ?? max(1, Int(Date().timeIntervalSince(start) * 1000))
        return (ms, collected.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// 危险命令识别（spec 16.6）：按命令分段（`|` `;` `&&` `||` 换行）逐段检查首个命令词。
public enum CommandDanger {
    private static let pipeToShell = try! NSRegularExpression(
        pattern: #"\b(curl|wget)\b[^|;&\n]*\|\s*(sudo\s+)?(sh|bash|zsh)\b"#)
    private static let redirectToDevice = try! NSRegularExpression(pattern: #">\s*/dev/(?!null\b)"#)

    public static func isDangerous(_ command: String) -> Bool {
        let range = NSRange(command.startIndex..., in: command)
        if pipeToShell.firstMatch(in: command, range: range) != nil { return true }
        if redirectToDevice.firstMatch(in: command, range: range) != nil { return true }
        return segments(command).contains(where: isDangerousSegment)
    }

    private static func segments(_ command: String) -> [[String]] {
        var parts = [command]
        for separator in ["&&", "||", "|", ";", "\n"] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return parts.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }.filter { !$0.isEmpty }
    }

    private static func isDangerousSegment(_ tokens: [String]) -> Bool {
        guard let first = tokens.first else { return false }
        let args = Array(tokens.dropFirst())
        let shortFlags = Set(args.filter { $0.hasPrefix("-") && !$0.hasPrefix("--") }.flatMap { $0.dropFirst() })
        switch first {
        case "sudo", "dd", "killall":
            return true
        case "rm":
            let recursive = shortFlags.contains("r") || shortFlags.contains("R") || args.contains("--recursive")
            let force = shortFlags.contains("f") || args.contains("--force")
            return recursive && force
        case "kill":
            return args.contains { ["-9", "-KILL", "-SIGKILL"].contains($0) }
        case "diskutil":
            return args.first?.lowercased().hasPrefix("erase") == true
        case "launchctl":
            return ["bootout", "unload", "remove"].contains(args.first ?? "")
        case "chmod", "chown":
            return shortFlags.contains("R")
        case "git":
            guard let sub = args.first else { return false }
            if sub == "reset" { return args.contains("--hard") }
            if sub == "push" { return args.contains { $0 == "-f" || $0.hasPrefix("--force") } }
            if sub == "clean" { return shortFlags.contains("f") }
            return false
        default:
            return first.hasPrefix("mkfs")
        }
    }
}
