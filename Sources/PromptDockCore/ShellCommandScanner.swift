import Foundation

/// 纯 Swift 扫描本机 Shell 配置（`.zshrc`）与脚本目录（`~/scripts`、`~/.local/bin`）。
/// 硬性安全红线：彻底跳过 `export` 与变量赋值语句，并对紧邻注释与命令目标执行凭据脱敏。
public enum ShellCommandScanner {
    private static let secretLineRegex = try! NSRegularExpression(
        pattern: #"(?i)(password|passwd|secret|private_token|api_key|auth_token|access_key|bearer\s+[a-z0-9._\-]+|glpat-[a-z0-9_\-]+|github_pat_[a-z0-9_]+|sk-[a-z0-9_\-]{12,})"#
    )
    private static let exportOrAssignRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*="#
    )
    private static let aliasRegex = try! NSRegularExpression(
        pattern: #"^\s*alias\s+([A-Za-z0-9_.\-]+)=(['"]?)(.*)\2\s*$"#
    )
    private static let funcRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:function\s+)?([A-Za-z0-9_.\-]+)\s*\(\)\s*\{?"#
    )
    private static let sectionRegex = try! NSRegularExpression(
        pattern: #"^\s*#\s*=+\s*(.+?)\s*=+\s*$"#
    )
    private static let caseBranchRegex = try! NSRegularExpression(
        pattern: #"^\s*([a-zA-Z0-9_\-]+)\)\s*(?:#\s*(.*))?$"#
    )
    private static let readmeItemRegex = try! NSRegularExpression(
        pattern: #"`([^`]+)`\s*-\s*(.+)$"#
    )
    private static let backtickAllRegex = try! NSRegularExpression(
        pattern: #"`([^`]+)`"#
    )

    public static func redactSecrets(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let safeLines = text.components(separatedBy: .newlines).filter { line in
            let ns = line as NSString
            let r = NSRange(location: 0, length: ns.length)
            if secretLineRegex.firstMatch(in: line, range: r) != nil { return false }
            if exportOrAssignRegex.firstMatch(in: line, range: r) != nil { return false }
            return true
        }
        return safeLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func scanZshrc(at url: URL, displayPrefix: String = "~/.zshrc") -> [CommandItem] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let lines = content.components(separatedBy: .newlines)
        var items: [CommandItem] = []
        var seenCmds = Set<String>()
        var usedTitles = Set<String>()
        var section = ""
        var pendingComments: [String] = []
        var sharedGroupComments: [String] = []

        var i = 0
        let total = lines.count
        while i < total {
            let raw = lines[i]
            let stripped = raw.trimmingCharacters(in: .whitespaces)

            if stripped.isEmpty {
                pendingComments.removeAll()
                sharedGroupComments.removeAll()
                i += 1
                continue
            }

            let nsRaw = raw as NSString
            let rawRange = NSRange(location: 0, length: nsRaw.length)
            let nsStripped = stripped as NSString
            let stripRange = NSRange(location: 0, length: nsStripped.length)

            if let secM = sectionRegex.firstMatch(in: stripped, range: stripRange) {
                section = nsStripped.substring(with: secM.range(at: 1)).trimmingCharacters(in: .whitespaces)
                pendingComments.removeAll()
                sharedGroupComments.removeAll()
                i += 1
                continue
            }

            if stripped.hasPrefix("#") {
                let uncommented = stripped.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                let codePrefixes = ["export ", "alias ", "source ", "[[ ", "autoload "]
                if !codePrefixes.contains(where: { uncommented.hasPrefix($0) }) {
                    pendingComments.append(stripped)
                    sharedGroupComments = pendingComments
                }
                i += 1
                continue
            }

            // 硬红线：彻底跳过 export 与环境变量赋值行
            if exportOrAssignRegex.firstMatch(in: raw, range: rawRange) != nil {
                pendingComments.removeAll()
                i += 1
                continue
            }

            let effectiveComments = pendingComments.isEmpty ? sharedGroupComments : pendingComments

            if let aliasM = aliasRegex.firstMatch(in: raw, range: rawRange) {
                let name = nsRaw.substring(with: aliasM.range(at: 1))
                let target = redactSecrets(nsRaw.substring(with: aliasM.range(at: 3)).trimmingCharacters(in: .whitespaces))
                let isInternal = name.hasPrefix("_")
                var (title, desc) = cleanCommentTitle(effectiveComments, fallbackName: name)
                if title == name && !section.isEmpty {
                    title = "\(name)（\(String(section.prefix(14)))）"
                } else if usedTitles.contains(title) && !title.contains(name) {
                    title = "\(title) (\(name))"
                }
                usedTitles.insert(title)

                let category = inferCategory(section: section, name: name, desc: desc)
                let cmtPreview = redactSecrets(effectiveComments.suffix(3).joined(separator: "\n"))
                if seenCmds.insert(name).inserted {
                    let finalDesc = (desc == "终端快捷命令 \(name)")
                        ? "\(section.isEmpty ? "别名" : section)：\(String(target.prefix(80)))"
                        : desc
                    items.append(CommandItem(
                        id: "auto:zshrc:\(name)",
                        sourceKind: .autoZshrc,
                        sourceLabel: "\(displayPrefix):\(i + 1)",
                        title: title,
                        cmd: name,
                        category: category,
                        keywords: tokenizeKeywords("\(name) \(section) \(desc)"),
                        desc: finalDesc,
                        comment: cmtPreview.isEmpty ? "alias \(name)='\(String(target.prefix(90)))'" : cmtPreview,
                        hidden: isInternal
                    ))
                }
                pendingComments.removeAll()
                i += 1
                continue
            }

            if let funcM = funcRegex.firstMatch(in: raw, range: rawRange) {
                let fname = nsRaw.substring(with: funcM.range(at: 1))
                let lineNo = i + 1
                let isInternal = fname.hasPrefix("_")
                var (title, desc) = cleanCommentTitle(effectiveComments, fallbackName: fname)
                if usedTitles.contains(title) && !title.contains(fname) {
                    title = "\(title) (\(fname))"
                }
                usedTitles.insert(title)
                let category = inferCategory(section: section, name: fname, desc: desc)
                let cmtPreview = redactSecrets(effectiveComments.suffix(4).joined(separator: "\n"))

                var bodyLines: [String] = []
                var depth = raw.filter({ $0 == "{" }).count - raw.filter({ $0 == "}" }).count
                var j = i + 1
                while j < total && j < i + 70 && depth > 0 {
                    let bline = lines[j]
                    depth += bline.filter({ $0 == "{" }).count - bline.filter({ $0 == "}" }).count
                    bodyLines.append(bline)
                    j += 1
                }

                var subAdded = false
                if !isInternal && bodyLines.prefix(8).contains(where: { $0.contains("case ") }) {
                    for bl in bodyLines {
                        let nsBl = bl as NSString
                        if let sm = caseBranchRegex.firstMatch(in: bl, range: NSRange(location: 0, length: nsBl.length)) {
                            let sub = nsBl.substring(with: sm.range(at: 1))
                            if ["*", "help", "-h", "--help"].contains(sub) { continue }
                            let subNote = sm.range(at: 2).location != NSNotFound
                                ? nsBl.substring(with: sm.range(at: 2)).trimmingCharacters(in: .whitespaces)
                                : ""
                            let fullCmd = "\(fname) \(sub)"
                            if seenCmds.insert(fullCmd).inserted {
                                subAdded = true
                                let subTitle = subNote.isEmpty ? "\(title) · \(sub)" : String(subNote.prefix(26))
                                items.append(CommandItem(
                                    id: "auto:zshrc:\(fname):\(sub)",
                                    sourceKind: .autoZshrc,
                                    sourceLabel: "\(displayPrefix):\(lineNo)",
                                    title: subTitle,
                                    cmd: fullCmd,
                                    category: category,
                                    keywords: tokenizeKeywords("\(fname) \(sub) \(section) \(desc) \(subNote)"),
                                    desc: subNote.isEmpty ? "\(desc)（子命令：\(sub)）" : subNote,
                                    comment: cmtPreview.isEmpty ? "# 函数定义于 \(displayPrefix):\(lineNo)" : cmtPreview,
                                    hidden: false
                                ))
                            }
                        }
                    }
                }

                if !subAdded && seenCmds.insert(fname).inserted {
                    items.append(CommandItem(
                        id: "auto:zshrc:\(fname)",
                        sourceKind: .autoZshrc,
                        sourceLabel: "\(displayPrefix):\(lineNo)",
                        title: title,
                        cmd: fname,
                        category: category,
                        keywords: tokenizeKeywords("\(fname) \(section) \(desc)"),
                        desc: desc,
                        comment: cmtPreview.isEmpty ? "# 函数定义于 \(displayPrefix):\(lineNo)" : cmtPreview,
                        hidden: isInternal
                    ))
                }

                pendingComments.removeAll()
                i = max(i + 1, j)
                continue
            }

            pendingComments.removeAll()
            i += 1
        }
        return items
    }

    public static func scanScriptsDirectory(at dir: URL, displayPrefix: String = "~/scripts") -> [CommandItem] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return [] }

        var readmeMap: [String: (section: String, desc: String)] = [:]
        let readmeURL = dir.appendingPathComponent("README.md")
        if let readme = try? String(contentsOf: readmeURL, encoding: .utf8) {
            var curSec = "个人脚本"
            for line in readme.components(separatedBy: .newlines) {
                if line.hasPrefix("## ") {
                    curSec = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let ns = trimmed as NSString
                let fullR = NSRange(location: 0, length: ns.length)
                if let m = readmeItemRegex.firstMatch(in: trimmed, range: fullR) {
                    let allCodes = backtickAllRegex.matches(in: trimmed, range: fullR).map { ns.substring(with: $0.range(at: 1)) }
                    let chosen = (allCodes.last ?? ns.substring(with: m.range(at: 1))).trimmingCharacters(in: .whitespaces)
                    let descText = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                    readmeMap[chosen] = (curSec, descText)
                }
            }
        }

        let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let skipExts: Set<String> = ["md", "json", "yaml", "yml", "log", "plist", "bak", "txt"]
        var items: [CommandItem] = []
        var seen = Set<String>()

        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = entry.pathExtension.lowercased()
            if skipExts.contains(ext) { continue }
            let executable = fm.isExecutableFile(atPath: entry.path) || ["sh", "py", "zsh"].contains(ext)
            guard executable else { continue }
            // 跳过二进制 Mach-O，仅提取文本脚本注释
            guard let headData = try? FileHandle(forReadingFrom: entry).read(upToCount: 4096),
                  let text = String(data: headData, encoding: .utf8) else { continue }

            var headerComments: [String] = []
            for (idx, ln) in text.components(separatedBy: .newlines).prefix(24).enumerated() {
                let s = ln.trimmingCharacters(in: .whitespaces)
                if idx == 0 && s.hasPrefix("#!") { continue }
                if s.hasPrefix("#") {
                    let c = s.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                    if c.isEmpty || c.allSatisfy({ "=-*".contains($0) }) { continue }
                    let nsC = c as NSString
                    if secretLineRegex.firstMatch(in: c, range: NSRange(location: 0, length: nsC.length)) != nil { continue }
                    headerComments.append(c)
                }
            }

            let name = entry.lastPathComponent
            let (sec, rDesc) = readmeMap[name] ?? ("个人脚本", "")
            let title: String
            let desc: String
            if !rDesc.isEmpty {
                title = String(rDesc.prefix(24))
                desc = rDesc
            } else if !headerComments.isEmpty {
                (title, desc) = cleanCommentTitle(headerComments.map { "# \($0)" }, fallbackName: name)
            } else {
                title = name
                desc = "本地脚本 \(displayPrefix)/\(name)"
            }
            let cat = inferCategory(section: sec, name: name, desc: desc)
            seen.insert(name)
            items.append(CommandItem(
                id: "auto:script:\(displayPrefix):\(name)",
                sourceKind: .autoScript,
                sourceLabel: "\(displayPrefix)/\(name)",
                title: title,
                cmd: name,
                category: cat,
                keywords: tokenizeKeywords("\(name) \(sec) \(desc)"),
                desc: desc,
                comment: headerComments.prefix(3).map { "# \($0)" }.joined(separator: "\n")
            ))
        }

        for (rCmd, meta) in readmeMap.sorted(by: { $0.key < $1.key }) {
            let base = rCmd.split(separator: " ").first.map(String.init) ?? rCmd
            if !seen.contains(rCmd) && !seen.contains(base) {
                items.append(CommandItem(
                    id: "auto:readme:\(rCmd.replacingOccurrences(of: " ", with: "_"))",
                    sourceKind: .autoScript,
                    sourceLabel: "\(displayPrefix)/README.md",
                    title: String(meta.desc.prefix(24)),
                    cmd: rCmd,
                    category: inferCategory(section: meta.section, name: rCmd, desc: meta.desc),
                    keywords: tokenizeKeywords("\(rCmd) \(meta.section) \(meta.desc)"),
                    desc: meta.desc,
                    comment: "# 来源：\(displayPrefix)/README.md（\(meta.section)）"
                ))
            }
        }
        return items
    }

    /// 按命令文本合并 `.zshrc` 与 `README.md` 的同命令条目，消除重复展示。
    public static func deduplicate(_ items: [CommandItem]) -> [CommandItem] {
        var byCmd: [String: CommandItem] = [:]
        var order: [String] = []
        for item in items {
            let key = item.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if var prev = byCmd[key] {
                let mergedKw = mergeUniqueTokens(prev.keywords + item.keywords)
                prev.keywords = mergedKw
                if item.id.hasPrefix("auto:readme:") && !item.desc.isEmpty {
                    prev.title = item.title
                    prev.desc = item.desc
                }
                byCmd[key] = prev
            } else {
                byCmd[key] = item
                order.append(key)
            }
        }
        return order.compactMap { byCmd[$0] }
    }

    public static func inferCategory(section: String, name: String, desc: String) -> String {
        let blob = "\(section) \(name) \(desc)".lowercased()
        if ["dualnet", "wifi", "proxy", "双网", "分流", "热点", "网络", "ipinfo"].contains(where: { blob.contains($0) }) {
            return "网络守护"
        }
        if ["gemini", "claude", "gcli", "ccg", "cco", "cct", "agt", "agy", "antigravity", "kiro", "kgw", "qoder", "hermes", "openclaw", "dsh", "litellm", "ai"].contains(where: { blob.contains($0) }) {
            return "AI终端"
        }
        if ["console-cli", "pipeline", "colab", "平台", "流水线"].contains(where: { blob.contains($0) }) {
            return "平台CLI"
        }
        if ["java", "mvn", "maven", "redis", "zk", "zookeeper", "dev-env", "pass", "docs", "ocr", "开发环境", "脚本"].contains(where: { blob.contains($0) }) {
            return "个人脚本"
        }
        return "排障备忘"
    }

    public static func tokenizeKeywords(_ text: String) -> [String] {
        let parts = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，;；|/")))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return mergeUniqueTokens(parts)
    }

    public static func mergeUniqueTokens(_ tokens: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for tok in tokens {
            let clean = tok.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            if seen.insert(clean.lowercased()).inserted {
                out.append(clean)
            }
        }
        return out
    }

    private static func cleanCommentTitle(_ comments: [String], fallbackName: String) -> (String, String) {
        var cleaned: [String] = []
        for c in comments {
            let s = c.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.allSatisfy({ "=-*".contains($0) }) { continue }
            let ns = s as NSString
            if secretLineRegex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil { continue }
            cleaned.append(s)
        }
        guard let first = cleaned.first else {
            return (fallbackName, "终端快捷命令 \(fallbackName)")
        }
        // 保留 Wi-Fi / UTF-8 等连字符，仅在全角冒号/括号或两侧带空格的 " - " 处截断短标题
        let splitters = ["：", ":", "—", "（", "(", " - "]
        var short = first
        for sp in splitters {
            if let r = short.range(of: sp) {
                short = String(short[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        if short.count < 2 || short.count > 28 {
            short = String(first.prefix(26))
        }
        let desc = cleaned.prefix(2).joined(separator: "；")
        return (short, desc)
    }
}
