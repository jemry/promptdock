import Foundation

/// 智能导入解析失败原因（spec 9.11）。
public enum PromptImportError: Error, Equatable, LocalizedError {
    case emptyInput
    case invalidResponse
    case noPromptsFound

    public var errorDescription: String? {
        switch self {
        case .emptyInput: return "请先粘贴包含提示词的文本，或选择文件"
        case .invalidResponse: return "模型返回格式无法解析为提示词列表，请重试或换一个模型服务"
        case .noPromptsFound: return "未在输入文本中识别到可导入的提示词"
        }
    }
}

/// 超长文本的本地预分块（spec 9.11）：短文一次处理；长文按标题/分割线/编号段落切分，避免截断单条提示词。
public enum PromptImportChunker {
    public static let defaultMaxChars = 3600

    public static func chunk(_ raw: String, maxChars: Int = defaultMaxChars) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        let limit = max(200, maxChars)
        guard normalized.count > limit else { return [normalized] }

        let blocks = splitIntoLogicalBlocks(normalized)
        var chunks: [String] = []
        var current = ""

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current = ""
        }

        for block in blocks {
            if block.count > limit {
                flush()
                chunks.append(contentsOf: splitOversizedBlock(block, limit: limit))
                continue
            }
            if current.isEmpty {
                current = block
            } else if current.count + 2 + block.count <= limit {
                current += "\n\n" + block
            } else {
                flush()
                current = block
            }
        }
        flush()
        return chunks
    }

    /// 按 Markdown 标题、分割线、编号项（`1. ` / `1、`）或空行切分为逻辑段落。
    private static func splitIntoLogicalBlocks(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [String] = []
        var buffer: [String] = []

        func commit() {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(joined) }
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                commit()
                continue
            }
            if isSeparatorLine(trimmed) {
                commit()
                continue
            }
            if !buffer.isEmpty, isSectionStarter(trimmed) {
                commit()
            }
            buffer.append(line)
        }
        commit()
        return blocks
    }

    private static func isSeparatorLine(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let chars = Set(trimmed)
        return chars.count == 1 && (chars.contains("-") || chars.contains("*") || chars.contains("="))
    }

    /// 轻量本地启发式判断：文本是否疑似包含多条提示词（仅用于界面柔和提示，不自动调模型）。
    public static func looksLikeMultiplePrompts(_ raw: String) -> Bool {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count >= 20 else { return false }

        let lines = normalized.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let separatorCount = lines.filter { isSeparatorLine($0) }.count
        if separatorCount >= 1 { return true }

        let headingCount = lines.filter { $0.hasPrefix("#") }.count
        if headingCount >= 2 { return true }

        // 连续编号且伴随引号或较长文本（如 1. 标题\n«...»\n2. 标题）
        let numberedCount = lines.filter { isSectionStarter($0) && !$0.hasPrefix("#") }.count
        if numberedCount >= 2 {
            let hasQuotes = normalized.contains("«") || normalized.contains("“") || normalized.contains("```")
            if hasQuotes || normalized.count >= 160 { return true }
        }
        return false
    }

    private static func isSectionStarter(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("#") { return true }
        // 形如 "1. 标题"、"10. 战略顾问"、"1、标题"、"1) 标题"
        var idx = trimmed.startIndex
        var digits = 0
        while idx < trimmed.endIndex, trimmed[idx].isASCII, trimmed[idx].isNumber {
            digits += 1
            idx = trimmed.index(after: idx)
        }
        if digits > 0, idx < trimmed.endIndex {
            let sep = trimmed[idx]
            if sep == "." || sep == "、" || sep == ")" || sep == "）" {
                return true
            }
        }
        return false
    }

    private static func splitOversizedBlock(_ block: String, limit: Int) -> [String] {
        var result: [String] = []
        var current = ""
        for line in block.components(separatedBy: "\n") {
            if line.count > limit {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                var start = line.startIndex
                while start < line.endIndex {
                    let end = line.index(start, offsetBy: limit, limitedBy: line.endIndex) ?? line.endIndex
                    result.append(String(line[start..<end]))
                    start = end
                }
            } else if current.isEmpty {
                current = line
            } else if current.count + 1 + line.count <= limit {
                current += "\n" + line
            } else {
                result.append(current)
                current = line
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// 本地诚实 Diff 与变动分级（spec 9.11）：基于 Swift 标准库 `CollectionDifference`，不信任模型自报。
public enum PromptImportDiff {
    public enum ChangeLevel: String, Sendable, Equatable {
        /// 正文一字未改（仅剥离外层引号/代码块/编号）。
        case exact
        /// 仅做了占位符格式转换（如 `[x]` → `{{x}}`）和/或末尾追加 `{selection}`。
        case placeholderOnly
        /// 正文文字有改动，需人工留意 Diff。
        case modified

        public var label: String {
            switch self {
            case .exact: return "原样提取"
            case .placeholderOnly: return "仅换占位符"
            case .modified: return "有文字改动"
            }
        }
    }

    public struct Segment: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable { case equal, delete, insert }
        public let id: Int
        public let kind: Kind
        public let text: String

        public init(id: Int, kind: Kind, text: String) {
            self.id = id
            self.kind = kind
            self.text = text
        }
    }

    public struct Analysis: Sendable, Equatable {
        public let level: ChangeLevel
        public let segments: [Segment]
        /// `sourceExcerpt` 是否实际锚定在输入原文中（防止模型编造原始片段）。
        public let sourceAnchored: Bool

        public init(level: ChangeLevel, segments: [Segment], sourceAnchored: Bool) {
            self.level = level
            self.segments = segments
            self.sourceAnchored = sourceAnchored
        }
    }

    /// 剥离首尾空白、外层 Markdown 代码块围栏及成对引号（`«»`、`“”`、`「」`、`『』`、`""`、`''`）。
    public static func stripOuterDecorations(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 剥离外层 Markdown 代码块
        if s.hasPrefix("```"), s.hasSuffix("```"), s.count >= 6 {
            let afterOpen = s.index(s.startIndex, offsetBy: 3)
            let bodyStart = s[afterOpen...].firstIndex(of: "\n").map { s.index(after: $0) } ?? afterOpen
            let bodyEnd = s.index(s.endIndex, offsetBy: -3)
            if bodyStart <= bodyEnd {
                s = String(s[bodyStart..<bodyEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let pairs: [(Character, Character)] = [
            ("«", "»"), ("“", "”"), ("「", "」"), ("『", "』"), ("\"", "\""), ("'", "'"),
        ]
        var changed = true
        while changed, s.count >= 2 {
            changed = false
            for (open, close) in pairs where s.first == open && s.last == close {
                let inner = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                // 避免把两段并列引号误剥（例如 “A” 和 “B”）
                if open == close || !inner.contains(close) || isBalanced(inner, open: open, close: close) {
                    s = inner
                    changed = true
                    break
                }
            }
        }
        return s
    }

    private static func isBalanced(_ text: String, open: Character, close: Character) -> Bool {
        var depth = 0
        for ch in text {
            if ch == open { depth += 1 }
            else if ch == close {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }

    public static func analyze(original: String, cleaned: String, sourceText: String? = nil) -> Analysis {
        let normOriginal = stripOuterDecorations(original)
        let normCleaned = cleaned
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let anchored: Bool
        if let sourceText {
            anchored = isAnchored(excerpt: normOriginal, in: sourceText)
        } else {
            anchored = !normOriginal.isEmpty
        }

        if normOriginal.isEmpty {
            let segs = normCleaned.isEmpty ? [] : [Segment(id: 0, kind: .insert, text: normCleaned)]
            return Analysis(level: .modified, segments: segs, sourceAnchored: false)
        }

        let segments = computeSegments(from: normOriginal, to: normCleaned)
        let level: ChangeLevel
        if normOriginal == normCleaned {
            level = .exact
        } else if isPlaceholderOnlyChange(original: normOriginal, cleaned: normCleaned) {
            level = .placeholderOnly
        } else {
            level = .modified
        }
        return Analysis(level: level, segments: segments, sourceAnchored: anchored)
    }

    /// 校验原始摘录是否确实来自输入文章（忽略空白和引号）。
    private static func isAnchored(excerpt: String, in sourceText: String) -> Bool {
        let needle = anchorNormalize(excerpt)
        guard !needle.isEmpty else { return false }
        let haystack = anchorNormalize(sourceText)
        if haystack.contains(needle) { return true }
        // 长文本时允许中间少量排版符号差异：首尾各 20 字命中即认为锚定
        if needle.count > 48 {
            let head = String(needle.prefix(20))
            let tail = String(needle.suffix(20))
            return haystack.contains(head) && haystack.contains(tail)
        }
        return false
    }

    private static func anchorNormalize(_ text: String) -> String {
        let ignored = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "«»“”\"'「」『』`"))
        return String(text.unicodeScalars.filter { !ignored.contains($0) })
    }

    private static func isPlaceholderOnlyChange(original: String, cleaned: String) -> Bool {
        let strippedSelection = stripTrailingSelection(cleaned)
        return canonicalizePlaceholders(original) == canonicalizePlaceholders(strippedSelection)
    }

    private static func stripTrailingSelection(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("{selection}") {
            s = String(s.dropLast("{selection}".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    private static let placeholderRegex = try! NSRegularExpression(
        pattern: #"\{\{([^\n{}]+)\}\}|\[([^\n\[\]]+)\]|【([^\n【】]+)】|<([^\n<>]+)>|\{([^\n{}]+)\}"#
    )

    private static func canonicalizePlaceholders(_ text: String) -> String {
        let ns = text as NSString
        let matches = placeholderRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            }
            var inner = ""
            for g in 1...5 {
                let r = m.range(at: g)
                if r.location != NSNotFound {
                    inner = ns.substring(with: r).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            out += "⟨\(inner)⟩"
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            out += ns.substring(from: cursor)
        }
        return out
    }

    /// 词/占位符粒度分词，使 `[技能]` → `{{技能}}` 和英文单词呈现清晰整块 diff。
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            // 识别成对占位符整体作为一个 token
            if let (token, next) = matchBracketToken(chars, at: i) {
                tokens.append(token)
                i = next
                continue
            }
            let c = chars[i]
            if c == "\n" {
                tokens.append("\n")
                i += 1
            } else if c.isWhitespace {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace, chars[j] != "\n" { j += 1 }
                tokens.append(String(chars[i..<j]))
                i = j
            } else if c.isASCII, c.isLetter || c.isNumber || c == "_" {
                var j = i + 1
                while j < chars.count, chars[j].isASCII, (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                tokens.append(String(chars[i..<j]))
                i = j
            } else {
                tokens.append(String(c))
                i += 1
            }
        }
        return tokens
    }

    private static func matchBracketToken(_ chars: [Character], at i: Int) -> (String, Int)? {
        let count = chars.count
        // {{...}}
        if i + 3 < count, chars[i] == "{", chars[i + 1] == "{" {
            var j = i + 2
            while j + 1 < count, chars[j] != "\n" {
                if chars[j] == "}", chars[j + 1] == "}" {
                    return (String(chars[i...(j + 1)]), j + 2)
                }
                if chars[j] == "{" || chars[j] == "}" { break }
                j += 1
            }
        }
        let pairs: [(Character, Character)] = [("[", "]"), ("【", "】"), ("<", ">"), ("{", "}")]
        for (open, close) in pairs where chars[i] == open {
            var j = i + 1
            while j < count, chars[j] != "\n", j - i <= 40 {
                if chars[j] == close, j > i + 1 {
                    return (String(chars[i...j]), j + 1)
                }
                if chars[j] == open { break }
                j += 1
            }
        }
        return nil
    }

    private static func computeSegments(from original: String, to cleaned: String) -> [Segment] {
        let oldTokens = tokenize(original)
        let newTokens = tokenize(cleaned)
        let diff = newTokens.difference(from: oldTokens)

        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var raw: [(Segment.Kind, String)] = []
        var i = 0
        var j = 0
        while i < oldTokens.count || j < newTokens.count {
            while i < oldTokens.count, removed.contains(i) {
                raw.append((.delete, oldTokens[i]))
                i += 1
            }
            while j < newTokens.count, inserted.contains(j) {
                raw.append((.insert, newTokens[j]))
                j += 1
            }
            if i < oldTokens.count, j < newTokens.count {
                raw.append((.equal, oldTokens[i]))
                i += 1
                j += 1
            }
        }

        var merged: [Segment] = []
        for (kind, text) in raw {
            if let last = merged.last, last.kind == kind {
                merged[merged.count - 1] = Segment(id: last.id, kind: kind, text: last.text + text)
            } else {
                merged.append(Segment(id: merged.count, kind: kind, text: text))
            }
        }
        return merged
    }
}

/// 纯本地重复检测（spec 9.11）：不外发已有提示词正文。
public enum PromptDuplicateDetector {
    public struct Match: Sendable, Equatable {
        public let id: String
        public let title: String
        public let score: Double

        public init(id: String, title: String, score: Double) {
            self.id = id
            self.title = title
            self.score = score
        }
    }

    public static func findSimilar(
        title: String,
        content: String,
        in existing: [Prompt],
        threshold: Double = 0.65
    ) -> Match? {
        let normTitle = normalize(title)
        let normContent = normalize(content)
        let contentBigrams = bigrams(normContent)

        var best: Match?
        for prompt in existing {
            let pTitle = normalize(prompt.title)
            if !normTitle.isEmpty, normTitle == pTitle {
                return Match(id: prompt.id, title: prompt.title, score: 1.0)
            }
            let pContent = normalize(prompt.content)
            if !normContent.isEmpty, normContent == pContent {
                return Match(id: prompt.id, title: prompt.title, score: 1.0)
            }
            guard !contentBigrams.isEmpty else { continue }
            let pBigrams = bigrams(pContent)
            guard !pBigrams.isEmpty else { continue }
            let inter = contentBigrams.intersection(pBigrams).count
            let union = contentBigrams.union(pBigrams).count
            let score = Double(inter) / Double(union)
            if score >= threshold, best == nil || score > best!.score {
                best = Match(id: prompt.id, title: prompt.title, score: score)
            }
        }
        return best
    }

    private static func normalize(_ text: String) -> String {
        let strip = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        return String(text.lowercased().unicodeScalars.filter { !strip.contains($0) })
    }

    private static func bigrams(_ text: String) -> Set<String> {
        let chars = Array(text)
        guard chars.count >= 2 else { return chars.isEmpty ? [] : [text] }
        var set = Set<String>()
        set.reserveCapacity(chars.count - 1)
        for i in 0..<(chars.count - 1) {
            set.insert(String([chars[i], chars[i + 1]]))
        }
        return set
    }
}

/// 审核工作台中的单条待导入草稿（spec 9.11）。
public struct PromptImportDraft: Identifiable, Sendable, Equatable {
    public var id: UUID
    public var selected: Bool
    public var title: String
    public var type: PromptType
    /// AI 最初是否建议做成划词动作（便于界面展示推荐理由与提示）。
    public var aiSuggestedAction: Bool
    public var actionReason: String
    /// 动作的输出方式（仅 `type == .action` 生效；nil 表示默认 replace）。
    public var output: OutputMode?
    /// 逗号分隔关键词。
    public var keywords: String
    /// 分组名；空或「常用」表示默认组。
    public var group: String
    /// 分类名；默认组时忽略。
    public var category: String
    public var content: String
    /// 从原文章中截取的原始提示词片段（只读基准，用于本地算 Diff 与一键还原）。
    public var sourceExcerpt: String
    public var diff: PromptImportDiff.Analysis
    public var duplicateMatch: PromptDuplicateDetector.Match?

    public init(
        id: UUID = UUID(),
        selected: Bool = true,
        title: String,
        type: PromptType = .snippet,
        aiSuggestedAction: Bool = false,
        actionReason: String = "",
        output: OutputMode? = nil,
        keywords: String = "",
        group: String = "",
        category: String = "",
        content: String,
        sourceExcerpt: String,
        diff: PromptImportDiff.Analysis,
        duplicateMatch: PromptDuplicateDetector.Match? = nil
    ) {
        self.id = id
        self.selected = selected
        self.title = title
        self.type = type
        self.aiSuggestedAction = aiSuggestedAction
        self.actionReason = actionReason
        self.output = output
        self.keywords = keywords
        self.group = group
        self.category = category
        self.content = content
        self.sourceExcerpt = sourceExcerpt
        self.diff = diff
        self.duplicateMatch = duplicateMatch
    }

    public mutating func refreshDiff(sourceText: String? = nil) {
        diff = PromptImportDiff.analyze(original: sourceExcerpt, cleaned: content, sourceText: sourceText)
    }

    /// 还原为文章里的原始摘录（仅去掉外层引号/代码块）。
    public mutating func restoreOriginal(sourceText: String? = nil) {
        let restored = PromptImportDiff.stripOuterDecorations(sourceExcerpt)
        guard !restored.isEmpty else { return }
        content = restored
        refreshDiff(sourceText: sourceText)
    }

    /// 在「提示词」与「划词动作」之间切换，自动处理末尾 `{selection}` 与默认 `output`。
    public mutating func switchType(to newType: PromptType, sourceText: String? = nil) {
        guard newType != type, newType == .snippet || newType == .action else { return }
        type = newType
        if newType == .snippet {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasSuffix("{selection}") {
                content = String(trimmed.dropLast("{selection}".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            output = nil
        } else {
            if output == nil { output = .show }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains("{selection}") {
                content = trimmed + "\n\n{selection}"
            }
        }
        refreshDiff(sourceText: sourceText)
    }

    /// 转为可落盘的 `Prompt`，自动生成不与 `existingIDs` 冲突的稳定 id，并写入创建/修改时间戳。
    public func toPrompt(existingIDs: Set<String>, now: Date = PromptTimestamp.now()) throws -> Prompt {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            throw SettingsWriterError("待导入条目的标题不能为空")
        }
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else {
            throw SettingsWriterError("提示词「\(cleanTitle)」的内容不能为空")
        }
        let cleanGroup = group.trimmingCharacters(in: .whitespaces)
        guard cleanGroup != PromptGroups.favoritesName else {
            throw SettingsWriterError("提示词「\(cleanTitle)」的分组不能叫「\(PromptGroups.favoritesName)」（保留名）")
        }
        let resolvedGroup: String? = (cleanGroup.isEmpty || cleanGroup == PromptGroups.defaultName) ? nil : cleanGroup
        let cleanCat = category.trimmingCharacters(in: .whitespaces)
        let resolvedCat: String? = (resolvedGroup == nil || cleanCat.isEmpty) ? nil : cleanCat

        let resolvedType: PromptType = (type == .action) ? .action : .snippet
        let resolvedOutput: OutputMode? = resolvedType == .action ? output : nil
        let promptID = Prompt.uniqueID(title: cleanTitle, existing: existingIDs)
        let stamp = PromptTimestamp.truncateToSecond(now)

        return Prompt(
            id: promptID,
            title: cleanTitle,
            type: resolvedType,
            keywords: PromptForm.splitList(keywords),
            tags: [],
            group: resolvedGroup,
            category: resolvedCat,
            content: cleanContent,
            output: resolvedOutput,
            createdAt: stamp,
            updatedAt: stamp
        )
    }
}

/// 智能导入的 Prompt 构造与结果解析（spec 9.11）。
public enum PromptImportService {

    /// 解析用于整理导入的模型目标；`providerName` 为空时跟随全局默认服务。
    public static func resolveTarget(providerName: String?, settings: Settings) throws(LLMError) -> LLMTarget {
        let trimmed = providerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = (trimmed?.isEmpty == false) ? trimmed : nil
        return try LLMTargetResolver.resolve(
            prompt: Prompt(id: "_import", title: "_import", content: "", provider: resolved),
            settings: settings
        )
    }

    /// 构造发给模型的 system / user 提示词：只附带现有分组/分类名称树，绝不发已有提示词正文。
    public static func buildPrompts(
        text: String,
        existingGroups: [String],
        existingCategories: [String: [String]]
    ) -> (system: String, user: String) {
        let taxonomyDesc: String
        if existingGroups.isEmpty {
            taxonomyDesc = "（当前还没有自定义分组，你可以按内容主题推荐简短清晰的中文分组与二级分类，也可以留空归入默认「常用」组）"
        } else {
            let lines = existingGroups.map { group -> String in
                let cats = existingCategories[group] ?? []
                if cats.isEmpty { return "- \(group)" }
                return "- \(group)：\(cats.joined(separator: "、"))"
            }
            taxonomyDesc = lines.joined(separator: "\n")
        }

        let system = """
        你是 PromptDock（macOS 提示词管理器）的提示词整理助手。用户会给你一段从文章、网页或合集复制的文本，请从中提取每一条独立提示词，整理为 JSON 数组。

        核心要求：
        1. 【绝不丢弃短指令，严格保持原文】用户明确希望把这段内容保存为提示词。哪怕输入只有几个字或一句简短指令/短语（例如「更新源端代码」「精简一下」「按要点输出」），也必须完整保留并作为 1 条提示词输出，绝对不要因为内容简短或不像长模板就忽略或返回空数组 []！同时绝对不要改写、润色、扩写、总结或删减原提示词的措辞与句子结构。
           允许且仅允许做以下轻量处理：
           - 剥离文章导语、说明段落、条目序号（如 "1."）以及最外层包裹引号（如 «»、“”、""、Markdown ``` 代码块）。
           - 将用户填空占位符（如 [具体结果]、<领域>、【背景】）转换为 PromptDock 占位符语法 {{具体结果}}。
           - 仅在判断为划词动作（action）时：在末尾追加 "\\n\\n{selection}"，或在极必要时把明确指代输入材料的占位符改成指向下方选区的极短词（如 "以下内容"）。
        2. 【积极识别划词动作（action）】
           - 凡是适合对一段已选中的文本直接执行的（例如：批评/审查一个想法、提取文章知识要点、总结、翻译、润色、改写、纠错、解释、生成标题等），积极推荐 type 为 "action"，给出合理的 output（"show" 适合分析/批评/提炼/解释，"replace" 适合直接润色/翻译/改写，"copy" 适合生成后复制），并用一句简短中文在 action_reason 里说明推荐理由。
           - 独立短口令、工作指令（如「更新源端代码」）、需要用户填空多个参数（如 [选项A] 和 [选项B]）或适合在对话开头粘贴引导多轮对话的，归为 type: "snippet"。
        3. 【宽松分组与分类】
           参考下方用户现有的「分组 → 分类」清单。语义贴合时优先复用已有名称；确实没有合适的分组或分类时，可以自然推荐简短的中文新名称（不要使用保留名「常用」或「收藏」；放默认组时 group 与 category 均输出 ""）。
           现有分组与分类：
           \(taxonomyDesc)
        4. 【原样摘录用于 Diff 核对】
           每条必须返回 source_excerpt：直接从输入文本截取该条提示词的原始正文（去掉编号和最外层引号，但**保留原始占位符和原始措辞，一字不改**），供本地程序计算精确 Diff。
        5. 【输出格式】
           只输出一个 JSON 数组，不要输出任何额外解释文字。每个元素字段如下：
           {
             "title": "简短标题（6-14字）",
             "type": "snippet 或 action",
             "output": "仅 action 时填 show / replace / copy，snippet 填 null",
             "action_reason": "仅 action 时用一句话说明为何适合划词动作，snippet 填 \"\"",
             "keywords": ["3到5个用于搜索的中文短词或英文缩写"],
             "group": "分组名或空串",
             "category": "二级分类名或空串（group 为空时必须为空串）",
             "source_excerpt": "原始正文摘录（未改措辞与占位符）",
             "content": "整理后的正文"
           }
        """

        let user = """
        请将下面内容整理为 1 条或多条提示词（简短指令或短语也必须完整保留为 1 条，不要返回空数组）：

        \(text.trimmingCharacters(in: .whitespacesAndNewlines))
        """
        return (system, user)
    }

    /// 解析模型输出，做字段清洗、本地 Diff 与本地查重。
    public static func parse(
        _ raw: String,
        sourceText: String,
        existingPrompts: [Prompt],
        existingGroups: [String] = [],
        existingCategories: [String: [String]] = [:]
    ) throws -> [PromptImportDraft] {
        let objects: [[String: Any]]
        if let arr = LLMJSON.firstArrayOfObjects(in: raw) {
            objects = arr
        } else if let obj = LLMJSON.firstObject(in: raw) {
            if let wrapped = obj["prompts"] as? [[String: Any]] ?? obj["items"] as? [[String: Any]] {
                objects = wrapped
            } else if obj["content"] != nil || obj["title"] != nil {
                objects = [obj]
            } else if (obj["prompts"] as? [Any])?.isEmpty == true || (obj["items"] as? [Any])?.isEmpty == true {
                throw PromptImportError.noPromptsFound
            } else {
                throw PromptImportError.invalidResponse
            }
        } else {
            let trimmed = stripThinkBlock(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "[]" || trimmed.contains("[]") {
                throw PromptImportError.noPromptsFound
            }
            throw PromptImportError.invalidResponse
        }

        guard !objects.isEmpty else { throw PromptImportError.noPromptsFound }

        var drafts: [PromptImportDraft] = []
        for item in objects {
            let rawContent = stringValue(item["content"])
            let rawExcerpt = stringValue(item["source_excerpt"])
            let cleanedContent = PromptImportDiff.stripOuterDecorations(rawContent.isEmpty ? rawExcerpt : rawContent)
            guard !cleanedContent.isEmpty else { continue }

            let excerpt = PromptImportDiff.stripOuterDecorations(rawExcerpt.isEmpty ? cleanedContent : rawExcerpt)
            let rawTitle = stringValue(item["title"])
            let title = rawTitle.isEmpty ? fallbackTitle(from: cleanedContent) : rawTitle

            let typeRaw = stringValue(item["type"]).lowercased()
            let type: PromptType = (typeRaw == "action") ? .action : .snippet

            let outputRaw = stringValue(item["output"]).lowercased()
            let output: OutputMode?
            if type == .action {
                switch outputRaw {
                case "replace": output = .replace
                case "copy": output = .copy
                case "show": output = .show
                default: output = .show
                }
            } else {
                output = nil
            }

            let actionReason = type == .action ? stringValue(item["action_reason"]) : ""
            let keywords = parseKeywords(item["keywords"])
            let (group, category) = normalizeTaxonomy(
                group: stringValue(item["group"]),
                category: stringValue(item["category"])
            )

            let diff = PromptImportDiff.analyze(original: excerpt, cleaned: cleanedContent, sourceText: sourceText)
            let duplicate = PromptDuplicateDetector.findSimilar(
                title: title, content: cleanedContent, in: existingPrompts
            )

            drafts.append(PromptImportDraft(
                selected: duplicate == nil,
                title: title,
                type: type,
                aiSuggestedAction: type == .action,
                actionReason: actionReason,
                output: output,
                keywords: keywords.joined(separator: ", "),
                group: group,
                category: category,
                content: cleanedContent,
                sourceExcerpt: excerpt,
                diff: diff,
                duplicateMatch: duplicate
            ))
        }

        guard !drafts.isEmpty else { throw PromptImportError.noPromptsFound }
        return drafts
    }

    /// 将整段输入直接包装为 1 条原样草稿（不依赖模型；供「直接按单条存」或模型返回空数组时兜底，spec 9.11）。
    public static func makeDirectDraft(
        from rawText: String,
        existingPrompts: [Prompt]
    ) -> PromptImportDraft? {
        let cleaned = PromptImportDiff.stripOuterDecorations(rawText)
        guard !cleaned.isEmpty else { return nil }
        let title = fallbackTitle(from: cleaned)
        let diff = PromptImportDiff.analyze(original: cleaned, cleaned: cleaned, sourceText: rawText)
        let duplicate = PromptDuplicateDetector.findSimilar(title: title, content: cleaned, in: existingPrompts)
        return PromptImportDraft(
            selected: true,
            title: title,
            type: .snippet,
            aiSuggestedAction: false,
            actionReason: "",
            output: nil,
            keywords: "",
            group: "",
            category: "",
            content: cleaned,
            sourceExcerpt: cleaned,
            diff: diff,
            duplicateMatch: duplicate
        )
    }

    /// 批量将已选草稿转为可落盘的 `Prompt` 列表，同批内与存量 `existingIDs` 一并避重。
    public static func buildPromptsToImport(
        from drafts: [PromptImportDraft],
        existingIDs: Set<String>,
        now: Date = PromptTimestamp.now()
    ) throws -> [Prompt] {
        var usedIDs = existingIDs
        var result: [Prompt] = []
        let stamp = PromptTimestamp.truncateToSecond(now)
        for draft in drafts where draft.selected {
            let prompt = try draft.toPrompt(existingIDs: usedIDs, now: stamp)
            usedIDs.insert(prompt.id)
            result.append(prompt)
        }
        return result
    }

    public static func isNewGroup(_ group: String, existingGroups: [String]) -> Bool {
        let trimmed = group.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != PromptGroups.defaultName, trimmed != PromptGroups.favoritesName else {
            return false
        }
        return !existingGroups.contains(trimmed)
    }

    public static func isNewCategory(_ category: String, in group: String, existingCategories: [String: [String]]) -> Bool {
        let cleanGroup = group.trimmingCharacters(in: .whitespaces)
        let cleanCat = category.trimmingCharacters(in: .whitespaces)
        guard !cleanGroup.isEmpty, cleanGroup != PromptGroups.defaultName, !cleanCat.isEmpty else { return false }
        return !(existingCategories[cleanGroup] ?? []).contains(cleanCat)
    }

    // MARK: - Helpers

    private static func stripThinkBlock(_ raw: String) -> String {
        if let end = raw.range(of: "</think>", options: .backwards) {
            return String(raw[end.upperBound...])
        }
        return raw
    }

    private static func stringValue(_ value: Any?) -> String {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func fallbackTitle(from content: String) -> String {
        let firstLine = content.components(separatedBy: .newlines).first ?? content
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(14))
    }

    private static func parseKeywords(_ value: Any?) -> [String] {
        let rawList: [String]
        if let arr = value as? [String] {
            rawList = arr
        } else if let str = value as? String {
            rawList = str.split(whereSeparator: { ",，、;；\n\t ".contains($0) }).map(String.init)
        } else {
            rawList = []
        }
        var seen = Set<String>()
        var out: [String] = []
        for word in rawList {
            let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean.lowercased()).inserted {
                out.append(clean)
            }
            if out.count >= 6 { break }
        }
        return out
    }

    private static func normalizeTaxonomy(group: String, category: String) -> (String, String) {
        let cleanGroup = group.trimmingCharacters(in: .whitespaces)
        if cleanGroup.isEmpty || cleanGroup == PromptGroups.defaultName || cleanGroup == PromptGroups.favoritesName {
            return ("", "")
        }
        let cleanCat = category.trimmingCharacters(in: .whitespaces)
        return (cleanGroup, cleanCat)
    }
}

extension PromptLibrary {
    /// 示例配置中的默认「存为提示词」动作（`Resources/prompts.example.yaml` 的 `save-as-prompt`，有测试保证两处一致）。
    public static func defaultSavePromptAction(id: String) -> Prompt {
        Prompt(
            id: id,
            title: "存为提示词",
            type: .action,
            keywords: ["保存", "存为提示词", "导入", "收藏提示词", "save", "prompt", "import"],
            content: "将选中的内容整理并保存为提示词（多条时自动拆分为多条）：\n",
            output: .savePrompt
        )
    }

    /// 没有任何 `save_prompt` 动作时追加「存为提示词」，返回新配置与条目 id；已有则返回 nil（spec 9.11）。
    public func addingDefaultSavePromptAction() -> (library: PromptLibrary, id: String)? {
        guard !prompts.contains(where: { $0.type == .action && $0.output == .savePrompt }) else { return nil }
        let existing = Set(prompts.map(\.id))
        var id = "save-as-prompt"
        var suffix = 2
        while existing.contains(id) {
            id = "save-as-prompt-\(suffix)"
            suffix += 1
        }
        var updated = self
        updated.prompts.append(Self.defaultSavePromptAction(id: id))
        return (updated, id)
    }
}
