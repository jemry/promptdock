import Foundation
import Yams

/// 管理用户纯文本命令配置文件 `commands.yaml`（存于可配置的目录，包含自定义命令、AI自动沉淀命令及自动项覆盖层）。
public struct CommandStoreData: Codable, Sendable, Equatable {
    public var version: Int
    public var custom: [CommandItem]
    /// 键可为条目 `id`（如 `auto:zshrc:cct`）或命令文本（如 `cct`），无损覆盖标题/分类/搜索词/隐藏状态。
    public var overrides: [String: CommandOverride]
    /// 跨自定义、自动扫描与 Paste 看板的手动排序 `id` 列表；为空时使用默认来源顺序且不写出到 YAML。
    public var order: [String]

    public init(
        version: Int = 1,
        custom: [CommandItem] = [],
        overrides: [String: CommandOverride] = [:],
        order: [String] = []
    ) {
        self.version = version
        self.custom = custom
        self.overrides = overrides
        self.order = CommandStore.sanitizeOrder(order)
    }

    enum CodingKeys: String, CodingKey { case version, order, custom, overrides }

    /// 顶层各字段均可缺省（spec 16.5）。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        custom = try c.decodeIfPresent([CommandItem].self, forKey: .custom) ?? []
        overrides = try c.decodeIfPresent([String: CommandOverride].self, forKey: .overrides) ?? [:]
        order = CommandStore.sanitizeOrder(try c.decodeIfPresent([String].self, forKey: .order) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        if !order.isEmpty {
            try c.encode(order, forKey: .order)
        }
        try c.encode(custom, forKey: .custom)
        try c.encode(overrides, forKey: .overrides)
    }
}

public enum CommandStore {
    public static func sanitizeOrder(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        out.reserveCapacity(ids.count)
        for raw in ids {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                out.append(trimmed)
            }
        }
        return out
    }

    /// 合并自定义命令、`.zshrc`/`scripts` 自动项、Paste 看板与覆盖层，生成完整索引目录。
    public static func mergeCatalog(
        store: CommandStoreData,
        autoItems: [CommandItem],
        pinboardItems: [CommandItem],
        includeHidden: Bool = false
    ) -> [CommandItem] {
        var result: [CommandItem] = []
        var seenIDs = Set<String>()
        var seenNonSensitiveCmds = Set<String>()

        for var c in store.custom {
            let trimmed = c.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !c.id.isEmpty, !trimmed.isEmpty, seenIDs.insert(c.id).inserted else { continue }
            if let ov = store.overrides[c.id] ?? store.overrides[trimmed] {
                applyOverride(ov, to: &c)
            } else {
                rehydrate(&c, paramDefaults: [:])
            }
            if !c.sensitive { seenNonSensitiveCmds.insert(c.cmd) }
            if includeHidden || !c.hidden {
                result.append(c)
            }
        }

        for var a in autoItems {
            let trimmed = a.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !a.id.isEmpty, !trimmed.isEmpty else { continue }
            if seenIDs.contains(a.id) || seenNonSensitiveCmds.contains(trimmed) { continue }
            seenIDs.insert(a.id)
            seenNonSensitiveCmds.insert(trimmed)

            let ov = store.overrides[a.id] ?? store.overrides[trimmed]
            if let ov {
                applyOverride(ov, to: &a)
            } else {
                rehydrate(&a, paramDefaults: [:])
            }
            if includeHidden || !a.hidden {
                result.append(a)
            }
        }

        for var pb in pinboardItems {
            let trimmed = pb.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pb.id.isEmpty, !trimmed.isEmpty, seenIDs.insert(pb.id).inserted else { continue }
            if !pb.sensitive && seenNonSensitiveCmds.contains(trimmed) { continue }
            if let ov = store.overrides[pb.id] ?? (pb.sensitive ? nil : store.overrides[trimmed]) {
                applyOverride(ov, to: &pb)
            } else {
                rehydrate(&pb, paramDefaults: [:])
            }
            if includeHidden || !pb.hidden {
                result.append(pb)
            }
        }

        if !store.order.isEmpty {
            var byID = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
            var ordered: [CommandItem] = []
            ordered.reserveCapacity(result.count)
            for id in store.order {
                if let item = byID.removeValue(forKey: id) {
                    ordered.append(item)
                }
            }
            for item in result where byID[item.id] != nil {
                ordered.append(item)
            }
            result = ordered
        }

        prewarmSearchIndex(result)
        return result
    }

    /// 当用户对 AI 生成的候选命令按 ↩ 粘贴或 ⌘C 复制时，自动按命令去重入库或把自然语言问法习得进既有命令搜索词。
    @discardableResult
    public static func archiveUsedAICommand(
        candidate: CommandItem,
        naturalQuery: String,
        existingCatalog: [CommandItem],
        store: inout CommandStoreData
    ) -> (archivedID: String, deduped: Bool) {
        let normalizedCmd = candidate.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryTokens = ShellCommandScanner.tokenizeKeywords(naturalQuery)

        if let same = existingCatalog.first(where: { !$0.sensitive && $0.cmd.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedCmd }) {
            let mergedKw = ShellCommandScanner.mergeUniqueTokens(same.keywords + queryTokens)
            if same.sourceKind == .custom || same.sourceKind == .aiArchived,
               let idx = store.custom.firstIndex(where: { $0.id == same.id }) {
                store.custom[idx].keywords = mergedKw
                store.custom[idx].hidden = false
                rehydrate(&store.custom[idx], paramDefaults: [:])
            } else {
                var ov = store.overrides[same.id] ?? CommandOverride()
                ov.keywords = mergedKw
                ov.hidden = false
                store.overrides[same.id] = ov
            }
            return (same.id, true)
        }

        let newID = "cmd:ai-\(Int(Date().timeIntervalSince1970 * 1000))"
        let inferredCat = (candidate.category.isEmpty || candidate.category == "AI生成")
            ? ShellCommandScanner.inferCategory(section: "", name: normalizedCmd, desc: "\(candidate.title) \(naturalQuery)")
            : candidate.category
        let entry = CommandItem(
            id: newID,
            sourceKind: .aiArchived,
            sourceLabel: "AI自动沉淀",
            title: candidate.title,
            cmd: normalizedCmd,
            category: inferredCat,
            keywords: ShellCommandScanner.mergeUniqueTokens(queryTokens + candidate.keywords + [candidate.title]),
            desc: candidate.desc.isEmpty ? candidate.title : candidate.desc,
            comment: candidate.explain ?? candidate.comment,
            explain: candidate.explain,
            sensitive: false,
            hidden: false,
            warn: candidate.warn
        )
        store.custom.insert(entry, at: 0)
        if !store.order.isEmpty {
            store.order = sanitizeOrder([newID] + store.order)
        }
        return (newID, false)
    }

    public static func applyOverride(_ ov: CommandOverride, to item: inout CommandItem) {
        if let t = ov.title, !t.isEmpty { item.title = t }
        // Paste 条目的内容以 Paste 为准，覆盖层不能替换（spec 16.5）
        if let c = ov.cmd, !c.isEmpty, item.sourceKind != .pinboard { item.cmd = c }
        if let cat = ov.category, !cat.isEmpty { item.category = cat }
        // 替换语义：允许删除关键词（spec 16.5）
        if let kws = ov.keywords { item.keywords = ShellCommandScanner.mergeUniqueTokens(kws) }
        if let d = ov.desc, !d.isEmpty { item.desc = d }
        if let cmt = ov.comment, !cmt.isEmpty { item.comment = cmt }
        if let h = ov.hidden { item.hidden = h }
        // 人工敏感标记在重新水化之前写入：标记后参数剥离、速拷令牌按敏感重算
        if let s = ov.sensitive { item.sensitive = s }
        rehydrate(&item, paramDefaults: ov.paramDefaults ?? [:])
    }

    private static func rehydrate(_ item: inout CommandItem, paramDefaults: [String: String]) {
        item.params = item.sensitive ? [] : CommandParameterParser.extract(from: item.cmd, defaults: paramDefaults)
        item.quickTokens = QuickTokenExtractor.extract(
            title: item.title, desc: item.desc, comment: item.comment, cmd: item.cmd, sensitive: item.sensitive
        )
    }

    /// 预热中文标题与高频关键词的拼音索引（hydrate 阶段一次性完成，消除输入时首帧 ICU 转换延迟）。
    public static func prewarmSearchIndex(_ items: [CommandItem]) {
        for item in items {
            _ = Pinyin.index(for: item.title)
            for kw in item.keywords.prefix(12) {
                _ = Pinyin.index(for: kw)
            }
        }
    }

    /// 通用 macOS / Shell 排障精选内置备忘（零个人敏感信息）。
    public static func defaultCheatsheet() -> [CommandItem] {
        [
            CommandItem(
                id: "cmd:port-listen",
                sourceKind: .custom,
                sourceLabel: "内置备忘",
                title: "查看端口被哪个进程监听占用",
                cmd: "lsof -nP -iTCP:<port> -sTCP:LISTEN",
                category: "排障备忘",
                keywords: ["端口", "占用", "监听", "进程", "PID", "listen", "lsof"],
                desc: "精准定位指定 TCP 端口的监听进程名与 PID（填入端口号按回车上屏）。",
                comment: "# 拿到 PID 后可执行 ps -p <PID> -o lstart,command 查看完整启动参数",
                params: [CommandParam(name: "port", defaultValue: "8080")]
            ),
            CommandItem(
                id: "cmd:kill-port",
                sourceKind: .custom,
                sourceLabel: "内置备忘",
                title: "释放被占用的本地端口进程",
                cmd: "lsof -tiTCP:<port> -sTCP:LISTEN | xargs kill -15",
                category: "排障备忘",
                keywords: ["杀端口", "释放端口", "结束进程", "kill", "port"],
                desc: "查找监听指定 TCP 端口的 PID 并发送优雅退出信号 SIGTERM。",
                comment: "# 若进程无响应可将 -15 调整为 -9",
                params: [CommandParam(name: "port", defaultValue: "8080")],
                warn: true
            ),
            CommandItem(
                id: "cmd:disk-top",
                sourceKind: .custom,
                sourceLabel: "内置备忘",
                title: "当前目录体积占用排行 Top N",
                cmd: "du -sh * 2>/dev/null | sort -hr | head -n <topN>",
                category: "排障备忘",
                keywords: ["磁盘", "空间", "体积", "目录", "大小", "排行", "du"],
                desc: "按占用体积从大到小排列当前目录各子项。",
                comment: "# macOS 原生支持 sort -hr 人类可读逆序",
                params: [CommandParam(name: "topN", defaultValue: "15")]
            ),
            CommandItem(
                id: "cmd:find-large",
                sourceKind: .custom,
                sourceLabel: "内置备忘",
                title: "查找近期大于指定体积的大文件",
                cmd: "find . -type f -size +<sizeMB>M -mtime -<days> -exec ls -lh {} +",
                category: "排障备忘",
                keywords: ["大文件", "日志", "体积", "查找", "find"],
                desc: "递归扫描当前目录最近 N 天修改且超过指定 MB 的文件。",
                comment: "# 只读列出，不执行删除",
                params: [CommandParam(name: "sizeMB", defaultValue: "50"), CommandParam(name: "days", defaultValue: "7")]
            ),
            CommandItem(
                id: "cmd:git-pickaxe",
                sourceKind: .custom,
                sourceLabel: "内置备忘",
                title: "按代码关键字检索 Git 历史提交",
                cmd: "git log -S \"<keyword>\" -p -- <path>",
                category: "排障备忘",
                keywords: ["git", "历史", "谁改的", "搜索", "commit", "pickaxe"],
                desc: "查找某段函数名或配置是在哪笔提交中被新增或删改的。",
                comment: "# Git Pickaxe 代码溯源",
                params: [CommandParam(name: "keyword", defaultValue: "main"), CommandParam(name: "path", defaultValue: ".")]
            ),
        ]
    }
}
