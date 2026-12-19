import Foundation

/// 从条目说明、注释与非敏感命令文本中预解析一键速拷胶囊（IP / IP:Port / 端口 / 域名 / 配对 SSH 命令）。
public enum QuickTokenExtractor {
    private static let ipPortRegex = try! NSRegularExpression(pattern: #"\b((?:\d{1,3}\.){3}\d{1,3}):(\d{2,5})\b"#)
    private static let ipRegex = try! NSRegularExpression(pattern: #"\b((?:\d{1,3}\.){3}\d{1,3})\b"#)
    private static let portCnRegex = try! NSRegularExpression(pattern: #"端口[：:\s]*(\d{2,5})\b"#)
    /// 仅识别以纯字母 TLD 结尾的合法域名（自动排除 elk7.17 等带数字版本号的目录名）。
    private static let domainRegex = try! NSRegularExpression(pattern: #"\b([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,12})\b"#)
    private static let backtickRegex = try! NSRegularExpression(pattern: #"`([^`\n]{3,48})`"#)

    private static let ignoredDomainSuffixes: [String] = [
        ".sh", ".py", ".json", ".yaml", ".yml", ".log", ".md", ".zip", ".plist", ".sqlite", ".swift"
    ]
    private static let ignoredExactDomains: Set<String> = ["ssh.config"]

    public static func extract(
        title: String,
        desc: String,
        comment: String,
        cmd: String,
        sensitive: Bool
    ) -> [QuickCopyToken] {
        let safeCmd = sensitive ? "" : TemplateVariables.stripBuiltInTokens(cmd)
        let blob = "\(title)\n\(desc)\n\(comment)\n\(safeCmd)"
        let ns = blob as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)

        var out: [QuickCopyToken] = []
        var seen: Set<String> = [trimmedCmd]

        func appendToken(_ label: String, _ val: String) {
            let v = val.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty, !seen.contains(v), out.count < 8 else { return }
            seen.insert(v)
            out.append(QuickCopyToken(label: label, value: v))
        }

        var foundIPs: [String] = []
        for m in ipPortRegex.matches(in: blob, range: fullRange) {
            let hostPort = ns.substring(with: m.range(at: 0))
            let ip = ns.substring(with: m.range(at: 1))
            let port = ns.substring(with: m.range(at: 2))
            appendToken(ip, ip)
            appendToken(hostPort, hostPort)
            appendToken("端口 \(port)", port)
            if !foundIPs.contains(ip) { foundIPs.append(ip) }
        }

        for m in ipRegex.matches(in: blob, range: fullRange) {
            let ip = ns.substring(with: m.range(at: 1))
            appendToken(ip, ip)
            if !foundIPs.contains(ip) { foundIPs.append(ip) }
        }

        for m in portCnRegex.matches(in: blob, range: fullRange) {
            let p = ns.substring(with: m.range(at: 1))
            appendToken("端口 \(p)", p)
        }

        if sensitive, let firstIP = foundIPs.first, title.lowercased().contains("root") {
            appendToken("ssh root@\(firstIP)", "ssh root@\(firstIP)")
        }

        for m in backtickRegex.matches(in: blob, range: fullRange) {
            let code = ns.substring(with: m.range(at: 1))
            if !code.contains("<") && !code.contains("{{") && !code.hasPrefix("~/") && !code.hasPrefix("--") {
                appendToken(code, code)
            }
        }

        for m in domainRegex.matches(in: blob, range: fullRange) {
            let dom = ns.substring(with: m.range(at: 1))
            let low = dom.lowercased()
            if ignoredExactDomains.contains(low) { continue }
            if ignoredDomainSuffixes.contains(where: { low.hasSuffix($0) }) { continue }
            appendToken(dom, dom)
        }

        return out
    }
}
