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

    public static func buildSuggestPrompts(query: String, catalog: [CommandItem]) -> (system: String, user: String) {
        // 硬红线：严禁把 sensitive == true 的凭据项拼进发往大模型的上下文
        let safeCatalog = catalog.filter { !$0.sensitive && !$0.hidden }.prefix(140)
        let summaryLines = safeCatalog.map { "- `\($0.cmd)`：\($0.title)（\(String($0.desc.prefix(40)))）" }
            .joined(separator: "\n")

        let system = """
        你是 macOS (Apple Silicon, zsh) 命令行专家。用户希望通过自然语言描述找到或生成终端命令。
        如果用户的意图可以由下面【用户本机已有命令】直接解决，请优先排在第 1 条原样推荐它；否则生成简洁、安全、兼容 macOS BSD/zsh 的命令，可变参数用 `<param>` 占位。
        只输出严格合法的 JSON 数组（1~3 项），不要任何额外解释或代码块以外的文字，每项格式：
        [{"title":"中文短标题(≤16字)","cmd":"shell命令","desc":"一句话用途","explain":"逐参数简明解释","warn":false}]
        """
        let user = "【用户本机已有命令摘要】\n\(summaryLines)\n\n【用户自然语言意图】\n\(query)"
        return (system, user)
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
            let dangerFlag = (obj["warn"] as? Bool) ?? false
            let dangerWords = ["rm -rf", "kill -9", "reset --hard", "bootout", "mkfs"]
            let isWarn = dangerFlag || dangerWords.contains(where: { cmd.contains($0) })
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

    /// 若命中本地敏感凭据条目，直接返回本地保护提示（绝不发起外部 LLM 请求）；否则构造命令拆解 Prompt。
    public enum ExplainPlan: Sendable, Equatable {
        case blockedLocalSensitive(String)
        case llmRequest(system: String, user: String)
    }

    public static func planExplain(commandText: String, catalog: [CommandItem]) -> ExplainPlan {
        let c = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sens = catalog.first(where: { $0.sensitive && $0.cmd.trimmingCharacters(in: .whitespacesAndNewlines) == c }) {
            let localNote = "🔒 本地敏感凭据保护（已拦截外发大模型）：\n• 用途：\(sens.desc)\n\(sens.comment)".trimmingCharacters(in: .whitespacesAndNewlines)
            return .blockedLocalSensitive(localNote)
        }
        let matched = catalog.first { !$0.sensitive && ($0.cmd == c || $0.cmd.split(separator: " ").first == c.split(separator: " ").first) }
        let hint = matched.map { "\n（本机配置说明：\($0.title) — \($0.desc)，来源 \($0.sourceLabel)）" } ?? ""
        let system = """
        你是 macOS zsh 命令行拆解助手。请用简明清晰的中文要点拆解用户给出的命令：
        1. 一句话总作用；
        2. 逐个拆解关键子命令与 flag 参数含义；
        3. 最后一行标明安全等级（`✅ 只读安全` 或 `⚠️ 会修改状态/文件，请核对参数后执行`）。
        控制在 150 字以内，不要寒暄。
        """
        return .llmRequest(system: system, user: "请拆解命令：\n`\(c)`\(hint)")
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
